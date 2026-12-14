/* fsbb_ctrl.c -- Vref-driven mode selection and voltage loop (portable) */
#include "fsbb_ctrl.h"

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

void fsbb_ctrl_init(fsbb_ctrl_t *c, double vin_nom)
{
    c->Vin = vin_nom;
    c->H = 3.0;
    c->Kp = 0.0005;
    c->Ki = 8.0;
    c->KiB = 6.0;
    c->Kdamp = 0.10;
    c->fc_i = 40000.0;
    c->Ts = 1e-6;
    c->Tsw = 1.0 / 150e3;
    c->dead = 200e-9;
    c->dmin = 0.02;
    c->dmax = 0.98;
    c->slew = 20e6;
    c->ilim = 8.0;
    c->alpha_i = 1.0 - exp(-2.0 * M_PI * c->fc_i * c->Ts);

    c->ilf = 0.0;
    c->integ = 0.0;
    c->vr = 0.0;
    c->d = 0.0;
    c->tnext = 0.0;
    c->mode = FSBB_MODE_STOP;
}

const char *fsbb_mode_name(int mode)
{
    switch (mode) {
    case FSBB_MODE_BUCK:  return "BUCK";
    case FSBB_MODE_BOOST: return "BOOST";
    case FSBB_MODE_MIX:   return "MIX";
    default:              return "STOP";
    }
}

void fsbb_ctrl_stop(fsbb_ctrl_t *c)
{
    c->mode = FSBB_MODE_STOP;
    c->integ = 0.0;
    c->vr = 0.0;
    c->ilf = 0.0;
    c->d = 0.0;
}

static int select_mode(const fsbb_ctrl_t *c, double vref, double vout)
{
    int m;
    if (vref > c->Vin + c->H) {
        m = FSBB_MODE_BOOST;
    } else if (vref < c->Vin - c->H) {
        m = FSBB_MODE_BUCK;
    } else {
        m = FSBB_MODE_MIX;
    }
    /* hysteresis: stay on the current leg inside the band */
    if (c->mode == FSBB_MODE_BUCK && vref < c->Vin + c->H - 0.5) {
        m = FSBB_MODE_BUCK;
    } else if (c->mode == FSBB_MODE_BOOST && vref > c->Vin - c->H + 0.5) {
        m = FSBB_MODE_BOOST;
    }
    /* do not let the boost leg tie the source across the LC while the
     * bus is still being established: run up in buck first */
    if (m == FSBB_MODE_BOOST && vout < c->Vin - 4.0) {
        m = FSBB_MODE_BUCK;
    }
    return m;
}

double fsbb_ctrl_step(fsbb_ctrl_t *c, double vout, double vref,
                      double il, double t)
{
    double dff, e, dtry;

    if (vref <= 1.0) {
        fsbb_ctrl_stop(c);
        c->tnext = ceil(t / c->Ts) * c->Ts;
        return 0.0;
    }

    c->mode = select_mode(c, vref, vout);

    if (t < c->tnext) {
        return c->d;
    }
    c->tnext += c->Ts;
    if (c->tnext < t + 5.0 * c->Ts) {
        c->tnext = ceil(t / c->Ts) * c->Ts + c->Ts;
    }

    /* soft-start: ramp up at slew, drop immediately */
    if (vref > c->vr) {
        double up = c->vr + c->slew * c->Ts;
        c->vr = (vref < up) ? vref : up;
    } else {
        c->vr = vref;
    }
    if (c->mode == FSBB_MODE_BOOST && c->vr < c->Vin) {
        c->vr = c->Vin;              /* boost needs Vout above Vin */
    }

    if (c->mode == FSBB_MODE_BUCK) {
        dff = c->vr / c->Vin;
    } else if (c->mode == FSBB_MODE_BOOST) {
        dff = 1.0 - c->Vin / (c->vr > 5.0 ? c->vr : 5.0);
    } else {
        dff = 0.5;
    }

    e = c->vr - vout;
    c->ilf += c->alpha_i * (il - c->ilf);        /* iL low-pass for damping */
    dtry = dff + c->Kp * e + c->integ - c->Kdamp * c->ilf;

    /* conditional integration: do not wind up against the duty clamp */
    if ((e > 0.0 && dtry < c->dmax) || (e < 0.0 && dtry > c->dmin)) {
        double ki = (c->mode == FSBB_MODE_BOOST) ? c->KiB : c->Ki;
        c->integ = clampd(c->integ + ki * c->Ts * e, -0.45, 0.45);
    }

    c->d = dff + c->Kp * e + c->integ - c->Kdamp * c->ilf;

    /* peak-current limit: bleed duty off while the inductor runs hot */
    if (il > c->ilim) {
        c->d -= 0.05 * (il - c->ilim);
        c->integ = clampd(c->integ - 0.01 * (il - c->ilim), -0.25, 0.25);
    }

    c->d = clampd(c->d, c->dmin, c->dmax);
    return c->d;
}

void fsbb_gates(double ph, double d, int mode, int gates[4])
{
    double dd = 200e-9 / (1.0 / 150e3);
    int hi = 0, lo = 0, bh = 0, bl = 0;

    if (d < 0.0) d = 0.0;
    if (d > 0.95) d = 0.95;

    if (mode == FSBB_MODE_BUCK) {
        hi = (ph < d);
        lo = (ph > d + dd && ph < 1.0 - dd);
        bh = 1;
        bl = 0;
    } else if (mode == FSBB_MODE_BOOST) {
        double dh = 1.0 - d - 2.0 * dd;
        hi = 1;
        lo = 0;
        bh = (ph < dh);
        bl = (ph > dh + dd && ph < 1.0 - dd);
    } else if (mode == FSBB_MODE_MIX) {
        double dh = 1.0 - d - 2.0 * dd;
        hi = (ph < d);
        lo = (ph > d + dd && ph < 1.0 - dd);
        bh = (ph < dh);
        bl = (ph > dh + dd && ph < 1.0 - dd);
        if (bh && hi) { /* never both high sides: gate A leads */
            if (dh < d) bh = 0; else hi = 0;
        }
    }

    gates[0] = hi;   /* S1, leg A high */
    gates[1] = lo;   /* S2, leg A low  */
    gates[2] = bh;   /* S3, leg B high */
    gates[3] = bl;   /* S4, leg B low  */
}
