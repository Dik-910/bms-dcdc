/* host_cascade.c -- switching-level two-stage plant + virtual CAN
 *
 * Same component values as simulink/fsbb_cascade_sw.slx:
 *   stage 1: Vin -- S1/S2 -- L1(220uH, 1m) -- S3/S4 -- V1 (C1 330uF)
 *   stage 2: V1 -- Q5/Q6 -- L2(22uH, 1m) -- V2 (C2 330uF) -- Rload 3.3
 *            output shunt Rshunt = 10 mOhm; relay Rbypass = 1 mOhm
 * Integrates at 100 ns with the same T = 6.7 us / 200 ns dead time as the
 * Simulink gate generators, so duty, voltage and ripple are comparable.
 */
#include "host_cascade.h"
#include "board.h"
#include "fsbb_ctrl.h"
#include "buck_ctrl.h"

#include <math.h>

#define VIN_NOM   48.0
#define L1_H      220e-6
#define R_L1      1e-3
#define L2_H      22e-6
#define R_L2      1e-3
#define C1_F      330e-6
#define C2_F      330e-6
#define R_LOAD    3.3
#define R_SHUNT   10e-3
#define R_BYPASS  1e-3
#define T_SW      6.7e-6

static double t_s;
static double v1, v2, iL1, iL2, vin_dut;
static int    fs_mode_now, buck_mode_now, bypass_closed;
static double d1_now, d2_now;
static uint32_t t_ms;
static int    rx_count;
static can_cmd_t rx_buf[16];

void hc_reset(double vin)
{
    t_s = 0.0;
    v1 = 0.0;
    v2 = 0.0;
    iL1 = 0.0;
    iL2 = 0.0;
    vin_dut = vin;
    fs_mode_now = 0;
    buck_mode_now = 0;
    bypass_closed = 0;
    d1_now = 0.0;
    d2_now = 0.0;
    t_ms = 0;
    rx_count = 0;
}

void hc_set_vin(double vin) { vin_dut = vin; }

void hc_step(double dt)
{
    int g1[4], g2[2];
    double ph = fmod(t_s, T_SW) / T_SW;
    double vswa, vswb, node_c, di1, di2, is1, draw, iby, dv1, dv2;
    int cond_b, b_run;

    if (ph < 0.0) ph += 1.0;
    if (fs_mode_now != 0) fsbb_gates(ph, d1_now, fs_mode_now, g1);
    else { g1[0] = g1[1] = g1[2] = g1[3] = 0; }
    b_run = (buck_mode_now == 1);
    buck_gates(ph, d2_now, b_run, g2);

    /* ---- stage-1 switch nodes (A leg = input, B leg = output bus) ---- */
    if (fs_mode_now == 0) {
        vswa = 0.0;
        vswb = 0.0;
    } else {
        if (g1[0])      vswa = vin_dut;
        else if (g1[1]) vswa = 0.0;
        else            vswa = (iL1 >= 0.0) ? 0.0 : vin_dut;

        if (g1[2])      vswb = v1;
        else if (g1[3]) vswb = 0.0;
        else            vswb = (iL1 >= 0.0) ? v1 : 0.0;
    }

    di1 = (vswa - vswb - R_L1 * iL1) / L1_H;
    iL1 += di1 * dt;

    /* current delivered to the V1 node while B high side / diode conducts */
    cond_b = (fs_mode_now != 0) && (g1[2] || (!g1[3] && iL1 >= 0.0));
    is1 = cond_b ? iL1 : 0.0;

    /* ---- stage-2 buck: Q5 high side connects V1 to node C, Q6 to GND ---- */
    if (b_run && g2[0]) {
        node_c = v1;
        draw = iL2;
    } else if (b_run && g2[1]) {
        node_c = 0.0;
        draw = 0.0;
    } else if (iL2 < 0.0) {
        /* both off (or dead time), negative current freewheels through Q5 body diode */
        node_c = v1;
        draw = iL2;
    } else {
        /* positive current freewheels through Q6 body diode */
        node_c = 0.0;
        draw = 0.0;
    }

    di2 = (node_c - v2 - R_L2 * iL2) / L2_H;
    iL2 += di2 * dt;

    /* recompute diode conduction state with the new inductor current */
    if (!((b_run && g2[0]) || (b_run && g2[1]))) {
        if (iL2 < 0.0) { node_c = v1; draw = iL2; }
        else           { node_c = 0.0; draw = 0.0; }
    }

    iby = bypass_closed ? (v1 - v2) / R_BYPASS : 0.0;

    dv1 = (is1 - draw - iby) / C1_F;
    v1 += dv1 * dt;
    if (v1 < 0.0) v1 = 0.0;

    dv2 = (iL2 + iby - v2 / (R_LOAD + R_SHUNT)) / C2_F;
    v2 += dv2 * dt;
    if (v2 < 0.0) v2 = 0.0;

    t_s += dt;
    t_ms = (uint32_t)(t_s * 1000.0);
}

double hc_time(void) { return t_s; }
double hc_v1(void)   { return v1; }
double hc_v2(void)   { return v2; }
double hc_il1(void)  { return iL1; }
double hc_il2(void)  { return iL2; }
double hc_iout(void) { return v2 / (R_LOAD + R_SHUNT); }

void hc_inject_cmd(const can_cmd_t *cmd)
{
    if (rx_count < (int)(sizeof(rx_buf) / sizeof(rx_buf[0]))) {
        rx_buf[rx_count++] = *cmd;
    }
}

int hc_rx_pending(void) { return rx_count; }

/* ---- board API for the two-stage host port ---------------------------- */

void board_init(void) { hc_reset(VIN_NOM); }

uint32_t board_now_ms(void) { return t_ms; }

void board_measure(double *vin, double *vout, double *il)
{
    *vin = vin_dut;
    *vout = v1;
    *il = iL1;
}

void board_measure_all(board_meas_t *m)
{
    m->vin = vin_dut;
    m->v1 = v1;
    m->v2 = v2;
    m->il1 = iL1;
    m->il2 = iL2;
    m->iout = v2 / (R_LOAD + R_SHUNT);
}

void board_pwm_apply(int mode, double duty)
{
    fs_mode_now = mode;
    d1_now = (mode == 0) ? 0.0 : duty;
}

void board_pwm_apply2(int mode, double duty)
{
    buck_mode_now = mode;
    d2_now = (mode == 1) ? duty : 0.0;
}

void board_bypass_set(int closed) { bypass_closed = closed ? 1 : 0; }

void board_log(const char *line) { (void)line; }

void board_can_send(uint32_t id, const uint8_t *data, uint8_t dlc)
{
    (void)id; (void)data; (void)dlc;
}

int board_can_recv(can_frame_t *f)
{
    can_cmd_t c;
    int i;
    if (rx_count <= 0) return 0;
    c = rx_buf[0];
    for (i = 1; i < rx_count; ++i) rx_buf[i - 1] = rx_buf[i];
    rx_count--;
    can_cmd_encode(&c, f->data);
    f->id = CAN_ID_DC_CMD;
    f->dlc = CAN_DLC;
    return 1;
}
