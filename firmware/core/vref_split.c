/* vref_split.c -- C twin of simulink/fcn/VrefSplit.m */
#include "vref_split.h"

void vref_split_init(vref_split_t *s)
{
    s->en = 0;
}

void vref_split_reset(vref_split_t *s)
{
    s->en = 0;
}

void vref_split_step(vref_split_t *s, double vref, int mode_can,
                     vref_split_out_t *out)
{
    if (vref > 6.5) {
        s->en = 0;
    } else if (vref < 5.5) {
        s->en = 1;
    }

    out->v2r = vref;
    out->v1r = vref;
    out->mode1 = mode_can;
    if (s->en) {
        out->v1r = 12.0;
        out->mode1 = 1;          /* 12 V below the pack -> plain buck mode */
    }
    out->en2 = s->en;
}
