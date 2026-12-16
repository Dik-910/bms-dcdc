/* host_board.c -- switching-level plant + virtual CAN, same topology as FSBB.slx
 *
 * Vin --S1--+--S2-- GND          SWA -- L(220uH) -- SWB
 *           |                                    |
 *          SWA                          S3 -- Vout -- S4 -- GND
 *
 * Integrates at 100 ns, the same step as the Simulink model; the control
 * core runs on its own 1 us grid.  The gate pattern uses the same
 * T = 6.7 us / 200 ns dead time as GateGenFSBB.m so ripple numbers are
 * comparable with the MATLAB run.
 */
#include "host_board.h"
#include "board.h"
#include "fsbb_ctrl.h"

#include <math.h>

#define VIN_NOM    48.0
#define L_HENRY    220e-6
#define L_R        1e-3
#define C_FARAD    100e-6
#define R_LOAD     60.0
#define R_ON       0.1
#define T_SW       6.7e-6
#define DEAD       200e-9
#define DT_MAX     1e-7

static double t_s;
static double iL, vout, vin_dut;
static int    mode_now;
static double duty_now;
static uint32_t t_ms;
static int    rx_count;
static can_cmd_t rx_buf[16];

static double gate_phase(void)
{
    double ph = fmod(t_s, T_SW) / T_SW;
    return (ph < 0.0) ? ph + 1.0 : ph;
}

void hb_reset(double vin)
{
    t_s = 0.0;
    iL = 0.0;
    vout = 0.0;
    vin_dut = vin;
    mode_now = 0;
    duty_now = 0.0;
    t_ms = 0;
    rx_count = 0;
}

void hb_step(double dt)
{
    int g[4];
    double ph = gate_phase();
    double vswa, vswb, ic, di, dv;

    fsbb_gates(ph, duty_now, mode_now, g);

    /* switch nodes with body-diode freewheeling during dead time */
    if (mode_now == 0) {
        vswa = 0.0; vswb = 0.0;
    } else {
        if (g[0])      vswa = vin_dut;
        else if (g[1]) vswa = 0.0;
        else           vswa = (iL >= 0.0) ? 0.0 : vin_dut;

        if (g[2])      vswb = vout;
        else if (g[3]) vswb = 0.0;
        else           vswb = (iL >= 0.0) ? vout : 0.0;
    }

    di = (vswa - vswb - L_R * iL) / L_HENRY;
    iL += di * dt;

    /* capacitor sees iL only while the B high side (or its diode) conducts */
    ic = 0.0;
    if (mode_now != 0) {
        int conducting = g[2] || (!g[3] && iL >= 0.0);
        if (conducting) ic += iL;
    }
    ic -= vout / R_LOAD;
    dv = ic / C_FARAD;
    vout += dv * dt;
    if (vout < 0.0) vout = 0.0;

    t_s += dt;
    t_ms = (uint32_t)(t_s * 1000.0);
}

double hb_time(void) { return t_s; }
double hb_vout(void) { return vout; }
double hb_il(void)   { return iL; }

void hb_inject_cmd(const can_cmd_t *cmd)
{
    if (rx_count < (int)(sizeof(rx_buf) / sizeof(rx_buf[0]))) {
        rx_buf[rx_count++] = *cmd;
    }
}

int hb_rx_pending(void) { return rx_count; }

/* ---- board API for the host port ------------------------------------- */

void board_init(void) { hb_reset(VIN_NOM); }

uint32_t board_now_ms(void) { return t_ms; }

void board_measure(double *vin, double *v, double *il)
{
    *vin = vin_dut;
    *v = vout;
    *il = iL;
}

/* Single-stage host plant: mirror V1 onto V2 and leave the buck idle. */
void board_measure_all(board_meas_t *m)
{
    m->vin = vin_dut;
    m->v1 = vout;
    m->v2 = vout;
    m->il1 = iL;
    m->il2 = 0.0;
    m->iout = vout / R_LOAD;
}

void board_pwm_apply2(int mode, double duty)
{
    (void)mode;
    (void)duty;
}

void board_bypass_set(int closed)
{
    (void)closed;
}

void board_pwm_apply(int mode, double duty)
{
    mode_now = mode;
    duty_now = duty;
    if (mode == 0) duty_now = 0.0;
}

void board_can_send(uint32_t id, const uint8_t *data, uint8_t dlc)
{
    (void)id; (void)data; (void)dlc;   /* host test prints via test main */
}

void board_log(const char *line) { (void)line; }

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
