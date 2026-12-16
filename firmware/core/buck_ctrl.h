/* buck_ctrl.h -- second-stage synchronous buck regulator (portable)
 *
 * C twin of simulink/fcn/BuckCtrl.m.  The second stage is only enabled by
 * VrefSplit when the requested output is below 5.5 V; the first stage then
 * regulates the intermediate bus at 12 V.  Same structure as the Simulink
 * block: feed-forward, PI trim, virtual-resistance damping on the inductor
 * current, load-current feed-forward (filtered shunt/INA240 current), soft
 * high-current limit and a hysteretic peak over-current trip (3.0 A / 2.0 A).
 *
 * Target independent: no HAL, only one exp() in init / set_period.
 */
#ifndef BUCK_CTRL_H
#define BUCK_CTRL_H

#ifdef __cplusplus
extern "C" {
#endif

typedef enum {
    BUCK_MODE_OFF = 0,     /* en = 0, both gates off                 */
    BUCK_MODE_RUN = 1,     /* closed-loop regulation                 */
    BUCK_MODE_OCP = 2      /* over-current trip, duty forced to 0    */
} buck_mode_t;

typedef struct {
    /* configuration */
    double Ts;        /* regulator grid [s] (default 1 us)      */
    double Kp;        /* PI proportional gain                   */
    double Ki;        /* PI integral gain [1/(V*s)]             */
    double Rd;        /* virtual resistance for LC damping [ohm]*/
    double Rsum;      /* load-path conduction drop [ohm]        */
    double fc_i;      /* load-current filter corner [Hz]        */
    double alpha_i;   /* iout filter coefficient                */
    double Iff;       /* current where feed-forward fades [A]   */
    double dmin, dmax;
    double ilim_hi;   /* OCP trip [A]                           */
    double ilim_lo;   /* OCP release [A]                        */
    /* state */
    double tnext;     /* next regulator tick [s]                */
    double integ;     /* PI integrator (duty units)             */
    double d;         /* last duty (dhold)                      */
    double ioutf;     /* filtered load current [A]              */
    int    over;      /* OCP latch                              */
    int    mode;      /* buck_mode_t                            */
} buck_ctrl_t;

void buck_ctrl_init(buck_ctrl_t *c);

/* Set the rate at which buck_ctrl_step() is called (default 1 us).  The
 * filter corner is capped at 0.1/Ts so the discrete filter stays stable
 * when the board runs at 20 kHz (50 us).  The regulator grid Ts also
 * matches the call rate; the Simulink model uses 1 us. */
void buck_ctrl_set_period(buck_ctrl_t *c, double ts);

/* One PWM/control tick.  v1 = buck input (stage-1 bus), v2 = output,
 * v2r = requested output, en = 1 when the cascade is active.  Returns the
 * duty for this instant and updates c->mode. */
double buck_ctrl_step(buck_ctrl_t *c, double v1, double v2, double v2r,
                      double en, double t, double il2, double iout);

/* Force the stage off and clear the regulator state (STOP / FAULT). */
void buck_ctrl_stop(buck_ctrl_t *c);

/* Gate pattern helper for host simulation / self-test.  ph = (t mod
 * 6.7 us)/6.7 us; en = 0 disables both gates; outputs Q5 high / Q6 low. */
void buck_gates(double ph, double d, int en, int gates[2]);

const char *buck_mode_name(int mode);

#ifdef __cplusplus
}
#endif
#endif /* BUCK_CTRL_H */
