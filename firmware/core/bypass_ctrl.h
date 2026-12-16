/* bypass_ctrl.h -- output relay between stage-1 bus and the load node
 *
 * C twin of simulink/fcn/BypassGate.m.  The relay is closed when the load
 * is fed directly from V1.  It opens immediately when the second stage is
 * active or the request is above 12.5 V, and waits for V1 to fall to the
 * target before closing again (no load dump on high -> low steps).
 */
#ifndef BYPASS_CTRL_H
#define BYPASS_CTRL_H

#ifdef __cplusplus
extern "C" {
#endif

typedef struct {
    int closed;             /* 1 = relay closed (load on V1) */
} bypass_ctrl_t;

void bypass_ctrl_init(bypass_ctrl_t *b);
void bypass_ctrl_reset(bypass_ctrl_t *b);

/* Returns 1 to close the relay, 0 to open it. */
int bypass_ctrl_step(bypass_ctrl_t *b, double vref, int en2, double v1);

#ifdef __cplusplus
}
#endif
#endif /* BYPASS_CTRL_H */
