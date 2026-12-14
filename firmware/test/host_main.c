/* host_main.c -- offline validation of the firmware core
 *
 * 1. CRC-8/SAE-J1850 check value and the protocol self-test vector.
 * 2. Closed loop on a switching-level plant (100 ns steps): Vref steps
 *    60 -> 24 -> 12 -> 42 -> 60 V with a virtual BMS sending DC_CMD every
 *    30 ms, then the BMS goes silent and the 500 ms fail-safe must trip.
 *
 * Build:  make host      Run: ./build/fsbb_host [out.csv]
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <math.h>

#include "app.h"
#include "can_protocol.h"
#include "../port/board.h"
#include "../port/host/host_board.h"

#define DT 1e-7
#define SEG_S 0.030

static uint8_t tx_alive;

static void bms_send(double vref)
{
    can_cmd_t c;
    c.mode = (uint8_t)((vref > 51.0) ? 2u : (vref < 45.0 ? 1u : 3u));
    c.alive = (uint8_t)(tx_alive & 0x0Fu);
    c.ilim_chg = 1000;   /* 100.0 A */
    c.ilim_dsg = 2000;   /* 200.0 A */
    c.vref = can_vref_raw(vref);
    c.prot = 0;
    tx_alive++;
    hb_inject_cmd(&c);
}

static double schedule_vref(double t)
{
    if (t < 0.030) return 60.0;
    if (t < 0.060) return 24.0;
    if (t < 0.090) return 12.0;
    if (t < 0.120) return 42.0;
    return 60.0;
}

static int crc_selftest(void)
{
    static const uint8_t vec[8] = { 0x25, 0x03, 0xE8, 0x07, 0xD0, 0x78, 0x02, 0x96 };
    can_cmd_t c, d;
    uint8_t out[CAN_DLC];
    int ok = 1;

    if (can_crc8((const uint8_t *)"123456789", 9) != 0x4B) {
        printf("FAIL crc check value\n");
        ok = 0;
    }
    c.mode = 2; c.alive = 5; c.ilim_chg = 1000; c.ilim_dsg = 2000;
    c.vref = 120; c.prot = 0x02;
    can_cmd_encode(&c, out);
    if (memcmp(out, vec, 8) != 0) {
        printf("FAIL frame vector:");
        for (int i = 0; i < 8; ++i) printf(" %02X", out[i]);
        printf("\n");
        ok = 0;
    }
    if (!can_cmd_decode(vec, &d) || d.vref != 120 || d.ilim_dsg != 2000) {
        printf("FAIL decode\n");
        ok = 0;
    }
    if (ok) printf("CAN codec: CRC check 0x4B, frame vector 25 03 E8 07 D0 78 02 96 OK\n");
    return ok;
}

typedef struct {
    double sum, min, max;
    long n;
} seg_t;

static void run_closed_loop(FILE *csv)
{
    static app_t a;
    static seg_t seg[6];
    static const double want[5] = { 60.0, 24.0, 12.0, 42.0, 60.0 };
    double t = 0.0, next_ctrl = 0.0, next_bms = 0.0, fault_t = -1.0;
    uint32_t last_ms = 0;
    long n = 0;
    int i;

    memset(seg, 0, sizeof(seg));
    app_init(&a, 48.0);
    hb_reset(48.0);
    tx_alive = 0;

    while (t < 0.800) {
        uint32_t ms = (uint32_t)(t * 1000.0);

        if (t >= next_bms && t < 0.121) {
            bms_send(schedule_vref(t));
            next_bms += 0.030;
        }
        if (ms != last_ms) {
            can_frame_t f;
            last_ms = ms;
            while (board_can_recv(&f)) {
                can_cmd_t c;
                if (can_cmd_decode(f.data, &c)) {
                    app_on_cmd(&a, &c, ms);
                }
            }
            app_tick(&a, ms);
        }

        hb_step(DT);

        if (t >= next_ctrl) {
            double vin, vout, il, duty;
            next_ctrl += 1e-6;

            board_measure(&vin, &vout, &il);
            duty = app_step(&a, vin, vout, il, t, ms);
            board_pwm_apply(a.ctrl.mode, duty);

            i = (int)(t / SEG_S);
            if (i < 5 && t >= i * SEG_S + 0.020) {
                seg[i].sum += vout;
                if (seg[i].n == 0 || vout < seg[i].min) seg[i].min = vout;
                if (seg[i].n == 0 || vout > seg[i].max) seg[i].max = vout;
                seg[i].n++;
            }
            if (csv && n % 500 == 0) {
                fprintf(csv, "%.6f,%.4f,%.4f,%.2f,%.4f,%d,%d\n",
                        t, vout, il, a.vref, a.duty, a.ctrl.mode, a.state);
            }
        }
        if (a.state == DC_STATE_FAULT && fault_t < 0.0) {
            fault_t = t;
        }

        t += DT;
        n++;
    }

    printf("\nclosed loop, virtual BMS -> switching plant\n");
    printf(" seg  Vref  mean     err%%   ripple   mode\n");
    for (i = 0; i < 5; ++i) {
        double mean = seg[i].n ? seg[i].sum / (double)seg[i].n : 0.0;
        printf("  %d   %4.0f  %7.3f  %6.2f  %0.4f\n", i + 1, want[i], mean,
               (mean / want[i] - 1.0) * 100.0,
               seg[i].n ? seg[i].max - seg[i].min : 0.0);
    }
    printf("\nfail-safe: last command at t=120 ms, state -> %s at t=%.0f ms\n",
           a.state == DC_STATE_FAULT ? "FAULT" : "RUN",
           fault_t < 0.0 ? -1.0 : fault_t * 1000.0);
    printf("final Vout %.2f V, duty %.3f (gates %s)\n", hb_vout(), a.duty,
           a.duty == 0.0 ? "OFF" : "ON");
}

int main(int argc, char **argv)
{
    FILE *csv = NULL;
    if (argc > 1) {
        csv = fopen(argv[1], "w");
        if (!csv) { perror(argv[1]); return 1; }
        fprintf(csv, "t,Vout,IL,Vref,duty,mode,state\n");
    }
    printf("=== fsbb firmware host test ===\n");
    if (!crc_selftest()) return 1;
    run_closed_loop(csv);
    if (csv) { fclose(csv); printf("\nCSV written: %s\n", argv[1]); }
    return 0;
}
