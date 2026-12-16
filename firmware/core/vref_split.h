/* vref_split.h -- Vref -> (stage-1 Vref, stage-2 enable) with hysteresis
 *
 * C twin of simulink/fcn/VrefSplit.m:
 *   vref >  6.5 V : stage 1 tracks vref, second stage off
 *   vref <  5.5 V : stage 1 regulates 12 V, second stage tracks vref
 */
#ifndef VREF_SPLIT_H
#define VREF_SPLIT_H

#ifdef __cplusplus
extern "C" {
#endif

typedef struct {
    int en;             /* 1 = cascade (second-stage buck active) */
} vref_split_t;

typedef struct {
    double v1r;         /* stage-1 (FSBB) output request [V]      */
    double v2r;         /* stage-2 (buck) output request [V]      */
    int    en2;         /* 1 = second stage active                */
    int    mode1;       /* stage-1 mode (1 = BUCK when cascade)   */
} vref_split_out_t;

void vref_split_init(vref_split_t *s);
void vref_split_reset(vref_split_t *s);

/* mode_can is the mode field of the received DC_CMD. */
void vref_split_step(vref_split_t *s, double vref, int mode_can,
                     vref_split_out_t *out);

#ifdef __cplusplus
}
#endif
#endif /* VREF_SPLIT_H */
