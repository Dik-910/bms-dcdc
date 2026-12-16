/* buck_ctrl.c -- second-stage synchronous buck regulator (C twin of BuckCtrl.m) */
#include "buck_ctrl.h"

#include <math.h>

#ifndef M_PI
#define M_PI 3.14159265358979323846
#endif

static double clampd(double x, double lo, double hi)
{
    if (x < lo) return lo;
    if (x > hi) return hi;
    return x;
}

void buck_ctrl_init(buck_ctrl_t *c)
{
    c->Ts = 1e-6;
    c->Kp = 0.10;
    c->Ki = 600.0;
    c->Rd = 1.0;
    c->Rsum = 0.15;
    c->fc_i = 20000.0;
    c->alpha_i = 1.0 - exp(-2.0 * M_PI * c->fc_i * c->Ts);
    c->Iff = 1.5;
    c->dmin = 0.02;
    c->dmax = 0.95;
    c->ilim_hi = 3.0;
    c->ilim_lo = 2.0;

    c->tnext = 0.0;
    c->integ = 0.0;
    c->d = 0.0;
    c->ioutf = 0.0;
    c->over = 0;
    c->mode = BUCK_MODE_OFF;
}

void buck_ctrl_set_period(buck_ctrl_t *c, double ts)
{
    double fc;

    if (ts <= 0.0) return;
    c->Ts = ts;
    fc = c->fc_i;
    if (fc > 0.1 / ts) fc = 0.1 / ts;    /* keep 1-exp(-2*pi*fc*Ts) well below 1 */
    c->alpha_i = 1.0 - exp(-2.0 * M_PI * fc * ts);
}

void buck_ctrl_stop(buck_ctrl_t *c)
{
    c->integ = 0.0;
    c->d = 0.0;
    c->ioutf = 0.0;
    c->over = 0;
    c->mode = BUCK_MODE_OFF;
}

const char *buck_mode_name(int mode)
{
    switch (mode) {
    case BUCK_MODE_RUN: return "RUN";
    case BUCK_MODE_OCP: return "OCP";
    default:            return "OFF";
    }
}

double buck_ctrl_step(buck_ctrl_t *c, double v1, double v2, double v2r,
                      double en, double t, double il2, double iout)
{
    double v1s, ffw, dff, err, damp, d;

    if (en < 0.5) {
        /* same as BuckCtrl.m: leave the OCP latch alone, it clears as soon
         * as current is below ilim_lo on a later active tick (or on stop) */
        c->integ = 0.0;
        c->d = 0.0;
        c->ioutf = 0.0;
        c->mode = BUCK_MODE_OFF;
        c->tnext = t;
        return 0.0;
    }

    /* 1 us regulator grid, tolerant of solver restarts */
    if (t < c->tnext - 1.5 * c->Ts) c->tnext = t;
    if (t < c->tnext) {
        c->mode = BUCK_MODE_RUN;
        return c->d;
    }
    c->tnext += c->Ts;
    if (c->tnext < t - 2.0 * c->Ts) c->tnext = t + c->Ts;

    /* hysteretic peak over-current protection (3.0 A trip / 2.0 A reset) */
    if (il2 > c->ilim_hi) c->over = 1;
    if (c->over && il2 < c->ilim_lo) c->over = 0;
    if (c->over) {
        c->integ *= 0.95;
        c->d = 0.0;
        c->mode = BUCK_MODE_OCP;
        return 0.0;
    }

    v1s = (v1 > 0.5) ? v1 : 0.5;
    c->ioutf += c->alpha_i * (iout - c->ioutf);       /* 20 kHz sensor filter */

    /* high-current soft limit: fade feed-forward out near the OCP trip */
    ffw = 1.0 / (1.0 + (c->ioutf > 0.0 ? c->ioutf : 0.0) / c->Iff);
    dff = clampd((v2r + c->ioutf * c->Rsum * ffw) / v1s,
                 c->dmin, c->dmax);

    err = v2r - v2;
    c->integ += c->Ki * err * c->Ts;
    c->integ = clampd(c->integ, -0.45, 0.45);

    damp = c->Rd * (il2 - c->ioutf) / v1s;            /* virtual resistance */
    d = dff + c->integ - damp;
    c->d = clampd(d, c->dmin, c->dmax);
    c->mode = BUCK_MODE_RUN;
    return c->d;
}

void buck_gates(double ph, double d, int en, int gates[2])
{
    const double dd = 200e-9 / 6.7e-6;

    if (d < 0.0) d = 0.0;
    if (d > 0.95) d = 0.95;

    if (en < 1) {
        gates[0] = 0;
        gates[1] = 0;
        return;
    }
    gates[0] = (ph < d);                              /* Q5 high side */
    gates[1] = (ph > d + dd && ph < 1.0 - dd);        /* Q6 low side  */
}
