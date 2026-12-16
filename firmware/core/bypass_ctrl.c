/* bypass_ctrl.c -- C twin of simulink/fcn/BypassGate.m */
#include "bypass_ctrl.h"

void bypass_ctrl_init(bypass_ctrl_t *b)
{
    b->closed = 0;
}

void bypass_ctrl_reset(bypass_ctrl_t *b)
{
    b->closed = 0;
}

int bypass_ctrl_step(bypass_ctrl_t *b, double vref, int en2, double v1)
{
    if (en2 || vref > 12.5) {
        b->closed = 0;
    } else if (!b->closed) {
        if (v1 <= vref + 0.5) {
            b->closed = 1;
        }
    }
    return b->closed;
}
