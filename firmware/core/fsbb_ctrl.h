/* fsbb_ctrl.h -- portable control core for the four-switch buck-boost
 *
 * This is the C twin of simulink/fcn/Supervisor.m: same mode selection,
 * same feed-forward / PI / soft-start / active-damping / current-limit
 * structure, so the firmware can be checked against the Simulink model
 * before it ever touches a board.
 *
 * It is target independent: no HAL, no floating-point library beyond
 * exp() in init (called once).  Call fsbb_ctrl_step() at any fixed rate
 * <= 1 us; the regulator itself only re-computes on a 1 us grid.
 */
#ifndef FSBB_CTRL_H
#define FSBB_CTRL_H

#ifdef __cplusplus
extern "C" {
#endif

typedef enum {
    FSBB_MODE_STOP  = 0,
    FSBB_MODE_BUCK  = 1,
    FSBB_MODE_BOOST = 2,
    FSBB_MODE_MIX   = 3
} fsbb_mode_t;

typedef struct {
    /* configuration */
    double Vin;      /* measured input voltage [V]              */
    double H;        /* mode hysteresis around Vin [V]          */
    double Kp;       /* proportional gain [1/V]                 */
    double Ki;       /* buck integral gain [1/(V*s)]            */
    double KiB;      /* boost integral gain (RHP zero)          */
    double Kdamp;    /* active damping [1/A]                    */
    double fc_i;     /* iL low-pass corner [Hz]                 */
    double alpha_i;  /* iL filter coefficient                   */
    double Ts;       /* regulator grid [s] (1 us)               */
    double Tsw;      /* switching period [s]                    */
    double dead;     /* dead time [s]                           */
    double dmin, dmax;
    double slew;     /* soft-start ramp [V/s]                   */
    double ilim;     /* peak inductor current limit [A]         */
    /* state */
    double ilf;      /* filtered iL [A]                         */
    double integ;    /* PI integrator                           */
    double vr;       /* soft-started set-point [V]              */
    double d;        /* last duty                               */
    double tnext;    /* next regulator tick [s]                 */
    int    mode;     /* fsbb_mode_t                             */
} fsbb_ctrl_t;

void fsbb_ctrl_init(fsbb_ctrl_t *c, double vin_nom);

/* vout / vref / il / t in SI units.  Returns the duty for this instant,
 * updates c->mode.  Call as often as the PWM ISR runs. */
double fsbb_ctrl_step(fsbb_ctrl_t *c, double vout, double vref,
                      double il, double t);

/* Force outputs off and reset the regulator (used on STO P / FAULT). */
void fsbb_ctrl_stop(fsbb_ctrl_t *c);

/* Gate pattern helper, kept out of the hot path in firmware (the HRTIM
 * generates gates in hardware).  Used by host simulations and self-test.
 * ph = (t mod Tsw)/Tsw; returns S1..S4 in gates[0..3]. */
void fsbb_gates(double ph, double d, int mode, int gates[4]);

const char *fsbb_mode_name(int mode);

#ifdef __cplusplus
}
#endif
#endif /* FSBB_CTRL_H */
