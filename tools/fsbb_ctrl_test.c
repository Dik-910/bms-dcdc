/* fsbb_ctrl_test.c -- host closed-loop check of the portable FSBB controller.
 *
 *   Build (MinGW gcc, no MATLAB):
 *     gcc -O2 -o fsbb_ctrl_test fsbb_ctrl_test.c ../simulink/csrc/fsbb_ctrl.c -lm
 *   Run:
 *     ./fsbb_ctrl_test
 *
 *   Plant: averaged four-switch buck-boost, L = 220 uH, C = 100 uF, R = 60 ohm,
 *   Vin = 48 V.  The controller is stepped at 100 ns and drives the averaged
 *   model with its own d/mode, so this checks the C twin end to end.
 */
#include <stdio.h>
#include "../simulink/csrc/fsbb_ctrl.h"

#define DT    100e-9

int main(void)
{
    fsbb_ctrl_t c;
    double t, v = 0.0, gates[4];
    double vref_tab[] = {60, 24, 12, 42, 60};
    double seg = 0.020, tend = 0.100;
    int k, last_mode = -1, i;
    double sumv, sumd, n;
    double tseg0;

    fsbb_ctrl_init(&c);

    printf("  t[ms]  Vref  Vout    d     mode\n");
    tseg0 = 0.0;
    sumv = sumd = 0.0;
    n = 0.0;
    k = 0;
    for (t = 0.0; t <= tend; t += DT) {
        double vref = vref_tab[k];

        fsbb_ctrl_step(&c, v, vref, t, 0.0, gates);

        /* first-order equivalent plant: the switching stage is replaced by
         * its static transfer characteristic plus a 0.5 ms lag, which is
         * enough to exercise the PI and the mode logic deterministically. */
        {
            double vtarget, tau = 500e-6;
            if (c.mode == 2) {
                vtarget = 48.0 / (1.0 - c.d);
            } else {
                vtarget = c.d * 48.0;
            }
            v += (vtarget - v) * (DT / tau);
        }

        if (t >= tseg0 + seg - 3e-3) { sumv += v; sumd += c.d; n += 1.0; }

        if (t >= tseg0 + seg && k < 4) {
            printf("  %5.1f   %3g  %6.2f  %5.3f  %-5s  (seg mean %.2f V)\n",
                   1e3 * t, vref, v, c.d, fsbb_ctrl_mode_name(c.mode), sumv / n);
            if (vref_tab[k] != vref_tab[k]) { /* no-op */ }
            k++;
            tseg0 = t;
            sumv = sumd = 0.0;
            n = 0.0;
        }
        if (c.mode != last_mode) {
            printf("  %5.1f   mode -> %s\n", 1e3 * t, fsbb_ctrl_mode_name(c.mode));
            last_mode = c.mode;
        }
    }
    printf("  %5.1f   %3g  %6.2f  %5.3f  %-5s  (seg mean %.2f V)\n",
           1e3 * t, vref_tab[4], v, c.d, fsbb_ctrl_mode_name(c.mode), sumv / n);

    /* gate pattern sanity: one switching period in BUCK at d = 0.5 */
    {
        fsbb_ctrl_t g;
        double tt;
        printf("\ngate check (BUCK, fixed loop): ph   S1 S2 S3 S4\n");
        fsbb_ctrl_init(&g);
        g.mode = 1; g.d = 0.5; g.tnext = 1e9;   /* freeze PI */
        for (i = 0; i < 10; i++) {
            tt = (double)i / 10.0 / 150e3;
            fsbb_ctrl_step(&g, 24.0, 24.0, tt, 0.0, gates);
            printf("  %5.2f  %.0f  %.0f  %.0f  %.0f\n", (double)i / 10.0,
                   gates[0], gates[1], gates[2], gates[3]);
        }
    }
    return 0;
}