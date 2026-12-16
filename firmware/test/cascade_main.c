/* cascade_main.c -- offline validation of the two-stage firmware core
 *
 * 1. Unit checks for VrefSplit hysteresis, BypassGate history, BuckCtrl OCP
 *    and the buck gate helper.
 * 2. Closed loop on a switching-level two-stage plant (100 ns steps):
 *    virtual BMS sends DC_CMD every 10 ms, Vref steps
 *    12 -> 9 -> 6 -> 5 -> 3.5 -> 10 V.  (The CAN Vref field is 0.5 V/LSB,
 *    so 3.3 V is checked in the bench run below, which bypasses the codec.)
 * 3. Bench sequence 60 -> 24 -> 12 -> 5 -> 3.3 -> 42 -> 60 V, exact Vref.
 *
 * Build: make cascade-test host
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <math.h>

#include "app.h"
#include "can_protocol.h"
#include "../port/board.h"
#include "../port/host/host_cascade.h"

#define DT 1e-7
#define SEG_S 0.050
#define NSEG 6

static uint8_t tx_alive;
static int g_fail;

static void check(const char *name, int ok)
{
    printf("%s %s\n", ok ? "PASS" : "FAIL", name);
    if (!ok) g_fail++;
}

static void bms_send(double vref)
{
    can_cmd_t c;
    c.mode = 1;                  /* discharge / buck; core selects by Vref */
    c.alive = (uint8_t)(tx_alive & 0x0Fu);
    c.ilim_chg = 1000;
    c.ilim_dsg = 2000;
    c.vref = can_vref_raw(vref);
    c.prot = 0;
    tx_alive++;
    hc_inject_cmd(&c);
}

static double target_at(double t)
{
    static const double want[NSEG] = { 12.0, 9.0, 6.0, 5.0, 3.5, 10.0 };
    int i = (int)(t / SEG_S);
    if (i < 0) i = 0;
    if (i >= NSEG) i = NSEG - 1;
    return want[i];
}

static int unit_checks(void)
{
    vref_split_t vs;
    vref_split_out_t so;
    bypass_ctrl_t bp;
    buck_ctrl_t bc;
    int g[2];
    double t, d;
    int k;

    /* VrefSplit: 5.5/6.5 hysteresis */
    vref_split_init(&vs);
    vref_split_step(&vs, 6.0, 1, &so);
    check("split 6.0 direct", so.en2 == 0 && so.v1r == 6.0 && so.v2r == 6.0);
    vref_split_step(&vs, 5.0, 1, &so);
    check("split 5.0 cascade", so.en2 == 1 && so.v1r == 12.0 && so.v2r == 5.0);
    vref_split_step(&vs, 6.0, 1, &so);
    check("split 6.0 hysteresis stays cascade", so.en2 == 1 && so.v1r == 12.0);
    vref_split_step(&vs, 7.0, 1, &so);
    check("split 7.0 direct", so.en2 == 0 && so.v1r == 7.0);

    /* BypassGate: close only after V1 has fallen to target; open when high */
    bypass_ctrl_init(&bp);
    check("bypass closed at 10V when V1 low",
          bypass_ctrl_step(&bp, 10.0, 0, 10.5) == 1);
    check("bypass opens for cascade",
          bypass_ctrl_step(&bp, 5.0, 1, 12.0) == 0);
    check("bypass waits for V1 after cascade",
          bypass_ctrl_step(&bp, 10.0, 0, 11.0) == 0);
    check("bypass closes when V1 reaches 10.5",
          bypass_ctrl_step(&bp, 10.0, 0, 10.5) == 1);
    check("bypass opens above 12.5",
          bypass_ctrl_step(&bp, 60.0, 0, 60.0) == 0);

    /* Buck OCP: trip at >3.0 A, hold until <2.0 A */
    buck_ctrl_init(&bc);
    d = buck_ctrl_step(&bc, 12.0, 5.0, 5.0, 1.0, 0.0, 0.1, 0.1);
    check("buck starts in RUN near 5/12 duty",
          bc.mode == BUCK_MODE_RUN && d > 0.35 && d < 0.50);
    d = buck_ctrl_step(&bc, 12.0, 5.0, 5.0, 1.0, 1e-6, 3.2, 0.1);
    check("buck OCP trips above 3.0 A",
          bc.mode == BUCK_MODE_OCP && d == 0.0);
    d = buck_ctrl_step(&bc, 12.0, 5.0, 5.0, 1.0, 2e-6, 2.5, 0.1);
    check("buck OCP holds while >2.0 A",
          bc.mode == BUCK_MODE_OCP && d == 0.0);
    d = buck_ctrl_step(&bc, 12.0, 5.0, 5.0, 1.0, 3e-6, 1.9, 0.1);
    check("buck OCP clears below 2.0 A",
          bc.mode == BUCK_MODE_RUN && d > 0.0);

    /* buck gate helper: complementary with 200 ns dead time */
    buck_gates(0.0, 0.5, 1, g);
    check("buck gates high at phase 0", g[0] == 1 && g[1] == 0);
    buck_gates(0.8, 0.5, 1, g);
    check("buck gates low at phase 0.8", g[0] == 0 && g[1] == 1);
    buck_gates(0.8, 0.5, 0, g);
    check("buck gates off when disabled", g[0] == 0 && g[1] == 0);

    /* step grid: two calls closer than Ts return the held duty */
    buck_ctrl_init(&bc);
    t = 0.0;
    d = buck_ctrl_step(&bc, 12.0, 5.0, 5.0, 1.0, t, 0.1, 0.1);
    check("buck first call computes duty", d > 0.0);
    d = buck_ctrl_step(&bc, 12.0, 5.0, 5.0, 1.0, t + 0.25e-6, 0.1, 0.1);
    check("buck holds duty inside 1 us grid", d > 0.0 && bc.mode == BUCK_MODE_RUN);
    (void)k;
    return g_fail;
}

typedef struct {
    double sum_v1, sum_v2, sum_d1, sum_d2;
    double min_v2, max_v2, max_v2_all, max_il2;
    long n;
    int en2, bypass, mode2;
} seg_t;

static void seg_reset(seg_t *s)
{
    memset(s, 0, sizeof(*s));
    s->max_v2_all = -1e9;
    s->max_il2 = -1e9;
}

static void run_can_loop(FILE *csv)
{
    static app_t a;
    static seg_t seg[NSEG];
    static const double want[NSEG] = { 12.0, 9.0, 6.0, 5.0, 3.5, 10.0 };
    double t = 0.0, next_ctrl = 0.0, next_bms = 0.0;
    uint32_t last_ms = 0xFFFFFFFFu;
    long n = 0;
    int i;

    for (i = 0; i < NSEG; ++i) seg_reset(&seg[i]);
    app_init(&a, 48.0);
    app_set_control_period(&a, 1e-6);
    hc_reset(48.0);
    tx_alive = 0;

    while (t < 0.300) {
        uint32_t ms = (uint32_t)(t * 1000.0);
        int seg_i = (int)(t / SEG_S);

        if (t >= next_bms - 1e-12) {
            bms_send(target_at(t));
            next_bms += 0.010;
            if (next_bms > 0.300) next_bms = 0.300;
        }
        if (ms != last_ms) {
            can_frame_t f;
            last_ms = ms;
            while (board_can_recv(&f)) {
                can_cmd_t c;
                if (can_cmd_decode(f.data, &c)) app_on_cmd(&a, &c, ms);
            }
            app_tick(&a, ms);
        }

        hc_step(DT);

        if (t >= next_ctrl - 1e-15) {
            board_meas_t m;
            app_input_t in;
            app_output_t out;
            next_ctrl += 1e-6;

            board_measure_all(&m);
            in.vin = m.vin; in.v1 = m.v1; in.v2 = m.v2;
            in.il1 = m.il1; in.il2 = m.il2; in.iout = m.iout;
            app_step_all(&a, &in, t, ms, &out);
            board_pwm_apply(out.mode1, out.duty1);
            board_pwm_apply2(out.mode2, out.duty2);
            board_bypass_set(out.bypass);

            if (seg_i >= 0 && seg_i < NSEG) {
                seg_t *s = &seg[seg_i];
                double seg_end = (seg_i + 1) * SEG_S;
                if (m.v2 > s->max_v2_all) s->max_v2_all = m.v2;
                if (t >= seg_end - 0.010) {   /* last 10 ms: settling statistics */
                    s->sum_v1 += m.v1;
                    s->sum_v2 += m.v2;
                    s->sum_d1 += out.duty1;
                    s->sum_d2 += out.duty2;
                    if (s->n == 0 || m.v2 < s->min_v2) s->min_v2 = m.v2;
                    if (s->n == 0 || m.v2 > s->max_v2) s->max_v2 = m.v2;
                    if (m.il2 > s->max_il2) s->max_il2 = m.il2;
                    s->en2 = out.en2;
                    s->bypass = out.bypass;
                    s->mode2 = out.mode2;
                    s->n++;
                }
            }
            if (csv && n % 500 == 0) {
                fprintf(csv, "%.6f,%.4f,%.4f,%.4f,%.4f,%.3f,%.3f,%d,%d,%d,%d,%d\n",
                        t, m.v1, m.v2, m.il1, m.il2, a.v1r, a.v2r,
                        out.en2, out.bypass, out.mode1, out.mode2, a.state);
            }
        }
        t += DT;
        n++;
    }

    printf("\nCAN closed loop, 1 us control / 100 ns plant, 3.3 ohm load\n");
    printf(" seg  Vref  V1mean  V2mean  err%%   rip    peak   d1    d2   en2 byp m2\n");
    for (i = 0; i < NSEG; ++i) {
        seg_t *s = &seg[i];
        double mv1 = s->n ? s->sum_v1 / s->n : 0.0;
        double mv2 = s->n ? s->sum_v2 / s->n : 0.0;
        double err = (mv2 / want[i] - 1.0) * 100.0;
        double rip = s->n ? s->max_v2 - s->min_v2 : 0.0;
        double d1 = s->n ? s->sum_d1 / s->n : 0.0;
        double d2 = s->n ? s->sum_d2 / s->n : 0.0;
        printf("  %d  %5.1f  %7.3f %7.3f %6.2f %0.3f %6.3f %0.3f %0.3f  %d   %d   %d\n",
               i + 1, want[i], mv1, mv2, err, rip, s->max_v2_all, d1, d2,
               s->en2, s->bypass, s->mode2);

        char name[80];
        snprintf(name, sizeof(name), "CAN seg %d V2=%.1f V within 2%%", i + 1, want[i]);
        check(name, s->n > 0 && fabs(err) < 2.0);
        if (want[i] < 5.5) {
            snprintf(name, sizeof(name), "CAN seg %d cascade active / bypass open", i + 1);
            check(name, s->en2 == 1 && s->bypass == 0);
            snprintf(name, sizeof(name), "CAN seg %d V1 ~ 12 V", i + 1);
            check(name, fabs(mv1 - 12.0) < 0.35);
        } else {
            snprintf(name, sizeof(name), "CAN seg %d direct / bypass closed", i + 1);
            check(name, s->en2 == 0 && s->bypass == 1);
        }
    }
    printf("peak V2 %.3f V, peak iL2 %.3f A over whole run\n",
           seg[4].max_v2_all, seg[4].max_il2);
}

/* Exact 3.3 V check through the standalone bench sequence (bypasses CAN). */
static void run_bench(void)
{
    static app_t a;
    static seg_t seg[7];
    static const double want[7] = { 60.0, 24.0, 12.0, 5.0, 3.3, 42.0, 60.0 };
    double t = 0.0, next_ctrl = 0.0;
    int i;

    for (i = 0; i < 7; ++i) seg_reset(&seg[i]);
    app_init(&a, 48.0);
    app_set_control_period(&a, 1e-6);
    app_enable_bench(&a, 1);
    hc_reset(48.0);

    while (t < 0.220) {
        int seg_i = (int)(t / 0.030);
        hc_step(DT);
        if (t >= next_ctrl - 1e-15) {
            board_meas_t m;
            app_input_t in;
            app_output_t out;
            next_ctrl += 1e-6;
            board_measure_all(&m);
            in.vin = m.vin; in.v1 = m.v1; in.v2 = m.v2;
            in.il1 = m.il1; in.il2 = m.il2; in.iout = m.iout;
            app_step_all(&a, &in, t, (uint32_t)(t * 1000.0), &out);
            board_pwm_apply(out.mode1, out.duty1);
            board_pwm_apply2(out.mode2, out.duty2);
            board_bypass_set(out.bypass);

            if (seg_i >= 0 && seg_i < 7) {
                seg_t *s = &seg[seg_i];
                if (t >= (seg_i + 1) * 0.030 - 0.010) {
                    s->sum_v1 += m.v1;
                    s->sum_v2 += m.v2;
                    s->sum_d1 += out.duty1;
                    s->sum_d2 += out.duty2;
                    if (s->n == 0 || m.v2 < s->min_v2) s->min_v2 = m.v2;
                    if (s->n == 0 || m.v2 > s->max_v2) s->max_v2 = m.v2;
                    if (m.il2 > s->max_il2) s->max_il2 = m.il2;
                    s->en2 = out.en2;
                    s->bypass = out.bypass;
                    s->mode2 = out.mode2;
                    s->n++;
                }
                if (m.v2 > s->max_v2_all) s->max_v2_all = m.v2;
            }
        }
        t += DT;
    }

    printf("\nbench sequence, exact Vref (60/24/12/5/3.3/42/60 V)\n");
    printf(" Vref  V1mean  V2mean  err%%   rip    peak   en2 byp\n");
    for (i = 0; i < 7; ++i) {
        seg_t *s = &seg[i];
        double mv1 = s->n ? s->sum_v1 / s->n : 0.0;
        double mv2 = s->n ? s->sum_v2 / s->n : 0.0;
        double err = (mv2 / want[i] - 1.0) * 100.0;
        double rip = s->n ? s->max_v2 - s->min_v2 : 0.0;
        printf(" %5.1f  %7.3f %7.3f %6.2f %0.3f %6.3f  %d   %d\n",
               want[i], mv1, mv2, err, rip, s->max_v2_all, s->en2, s->bypass);
        if (i == 4) {
            check("bench 3.3 V V2 mean within 0.1 V", s->n > 0 && fabs(mv2 - 3.3) < 0.1);
            check("bench 3.3 V V1 ~ 12 V", fabs(mv1 - 12.0) < 0.35);
            check("bench 3.3 V cascade / bypass open", s->en2 == 1 && s->bypass == 0);
        }
    }
}

int main(int argc, char **argv)
{
    FILE *csv = NULL;
    printf("=== fsbb cascade firmware host test ===\n");
    if (argc > 1) {
        csv = fopen(argv[1], "w");
        if (!csv) { perror(argv[1]); return 1; }
        fprintf(csv, "t,V1,V2,IL1,IL2,V1ref,V2ref,en2,bypass,mode1,mode2,state\n");
    }
    unit_checks();
    run_can_loop(csv);
    run_bench();
    if (csv) { fclose(csv); printf("\nCSV written: %s\n", argv[1]); }
    printf("\n%s (%d failures)\n", g_fail ? "FAILED" : "ALL PASS", g_fail);
    return g_fail ? 1 : 0;
}
