/* fsbb_ctrl.c -- portable C controller, twin of Supervisor.m / GateGenFSBB.m */
#include "fsbb_ctrl.h"

#include <math.h>

static double clampd(double x, double lo, double hi)
{
    if (x < lo) return lo;
    if (x > hi) return hi;
    return x;
}

void fsbb_ctrl_init(fsbb_ctrl_t *c)
{
    c->Vin = 48.0;
    c->H = 3.0;
    c->Kp = 0.001;
    c->Ki = 8.0;
    c->KiB = 6.0;
    c->Kdamp = 0.10;
    c->fc_i = 40000.0;
    c->alpha_i = 1.0 - exp(-2.0 * 3.14159265358979323846 * c->fc_i * c->Ts);
    c->ilf = 0.0;
    c->Ts = 1e-6;
    c->Tsw = 1.0 / 150e3;
    c->dead = 200e-9;
    c->dmin = 0.02;
    c->dmax = 0.98;
    c->integ = 0.0;
    c->vr = 0.0;
    c->slew = 20e6;
    c->ilim = 8.0;
    c->dhold = 0.0;
    c->d = 0.0;
    c->tnext = 0.0;
    c->mode = 0;
}

const char *fsbb_ctrl_mode_name(int mode)
{
    switch (mode) {
    case 1: return "BUCK";
    case 2: return "BOOST";
    case 3: return "MIX";
    default: return "STOP";
    }
}

static int select_mode(const fsbb_ctrl_t *c, double vref)
{
    int m;
    if (vref > c->Vin + c->H) {
        m = 2;
    } else if (vref < c->Vin - c->H) {
        m = 1;
    } else {
        m = 3;
    }
    /* hysteresis: keep the previous leg while inside the band */
    if (c->mode == 1 && vref < c->Vin + c->H - 0.5) m = 1;
    if (c->mode == 2 && vref > c->Vin - c->H + 0.5) m = 2;
    return m;
}

void fsbb_ctrl_step(fsbb_ctrl_t *c, double vout, double vref, double t,
                    double iL, double gates[4])
{
    double dff, e, ph, dd;
    double hi = 0, lo = 0, bh = 0, bl = 0;
    int gated;

    if (vref <= 1.0) {
        c->mode = 0;
        c->integ = 0.0;
    c->vr = 0.0;
    c->slew = 20e6;
    c->ilim = 8.0;
    c->dhold = 0.0;
        c->d = 0.0;
        c->tnext = ceil(t / c->Ts) * c->Ts;
        gates[0] = gates[1] = gates[2] = gates[3] = 0.0;
        return;
    }

    c->mode = select_mode(c, vref);

    /* PI update on a 1 us grid, duty held in between */
    gated = 0;
    if (t >= c->tnext) {
        c->tnext += c->Ts;
        if (c->tnext < t + 5 * c->Ts) c->tnext = ceil(t / c->Ts) * c->Ts + c->Ts;
        if (vref > c->vr) {
            double up = c->vr + c->slew * c->Ts;
            c->vr = (vref < up) ? vref : up;
        } else {
            c->vr = vref;
        }
        if (c->mode == 1) {
            dff = c->vr / c->Vin;
        } else if (c->mode == 2) {
            double v = (c->vr > 5.0) ? c->vr : 5.0;
            dff = 1.0 - c->Vin / v;
        } else {
            dff = 0.5;
        }
        e = c->vr - vout;
        c->ilf += c->alpha_i * (iL - c->ilf);
        {
            double dtry = dff + c->Kp * e + c->integ - c->Kdamp * c->ilf;
            if ((e > 0.0 && dtry < c->dmax) || (e < 0.0 && dtry > c->dmin)) {
                c->integ += ((c->mode == 2) ? c->KiB : c->Ki) * c->Ts * e;
                c->integ = clampd(c->integ, -0.45, 0.45);
            }
        }
        c->d = dff + c->Kp * e + c->integ - c->Kdamp * c->ilf;
        if (iL > c->ilim) {
            c->d -= 0.05 * (iL - c->ilim);
            c->integ = clampd(c->integ - 0.01 * (iL - c->ilim), -0.25, 0.25);
        }
        c->d = clampd(c->d, c->dmin, c->dmax);
        c->dhold = c->d;
        gated = 1;
    }
    (void)gated;

    dd = c->dead / c->Tsw;
    ph = fmod(t, c->Tsw) / c->Tsw;
    if (ph < 0.0) ph += 1.0;

    if (c->mode == 1) {
        hi = (ph < c->d) ? 1.0 : 0.0;
        lo = (ph > c->d + dd && ph < 1.0 - dd) ? 1.0 : 0.0;
        bh = 1.0;
        bl = 0.0;
    } else if (c->mode == 2) {
        double dh = 1.0 - c->d - 2.0 * dd;
        hi = 1.0;
        lo = 0.0;
        bh = (ph < dh) ? 1.0 : 0.0;
        bl = (ph > dh + dd && ph < 1.0 - dd) ? 1.0 : 0.0;
    } else if (c->mode == 3) {
        double dh = 1.0 - c->d - 2.0 * dd;
        hi = (ph < c->d) ? 1.0 : 0.0;
        lo = (ph > c->d + dd && ph < 1.0 - dd) ? 1.0 : 0.0;
        bh = (ph < dh) ? 1.0 : 0.0;
        bl = (ph > dh + dd && ph < 1.0 - dd) ? 1.0 : 0.0;
    }

    gates[0] = hi;
    gates[1] = lo;
    gates[2] = bh;
    gates[3] = bl;
}