/* fsbb_ctrl.h -- portable C twin of simulink/fcn/Supervisor.m + GateGenFSBB.m
 *
 *   Vref-driven mode selection and PI voltage regulation for the four-switch
 *   buck-boost (FSBB.slx plant): Vin = 48 V, 150 kHz, 200 ns dead time.
 *
 *   mode 1 = BUCK  : high/low side of leg A PWM at d, leg B high side on
 *   mode 2 = BOOST : leg A high side on, leg B PWM at d
 *   mode 3 = MIX   : both legs PWM (d and 1-d)
 *   mode 0 = STOP  : all gates off (Vref <= 1 V)
 *
 *   Gate order in gates[]: S1 (A high), S2 (A low), S3 (B high), S4 (B low).
 */
#ifndef FSBB_CTRL_H
#define FSBB_CTRL_H

#ifdef __cplusplus
extern "C" {
#endif

typedef struct {
    double Vin;      /* input bus voltage [V]                    */
    double H;        /* mode hysteresis around Vin [V]           */
    double Kp;       /* PI proportional gain [1/V]               */
    double Ki;
    double KiB;       /* PI integral gain [1/(V*s)]               */
    double Kdamp;     /* inductor-current damping gain [1/A]      */
    double fc_i;      /* iL filter corner [Hz]                    */
    double alpha_i;   /* iL filter coefficient                    */
    double ilf;       /* filtered inductor current [A]            */
    double Ts;       /* regulator grid [s]                       */
    double Tsw;      /* switching period [s]                     */
    double dead;     /* dead time [s]                            */
    double dmin;     /* duty clamp                               */
    double dmax;
    double slew;     /* soft-start ramp [V/s]                    */
    double ilim;     /* peak inductor current limit [A]          */
    double drate;    /* duty slew limit [1/s]                    */
    double dhold;    /* last applied duty                        */
    double integ;    /* PI integrator state                      */
    double vr;       /* soft-start (ramped) set-point [V]        */
    double d;        /* last duty                                */
    double tnext;    /* next regulator tick [s]                  */
    int    mode;     /* current mode (0..3)                      */
} fsbb_ctrl_t;

void fsbb_ctrl_init(fsbb_ctrl_t *c);

/* Advance one step.  vout/vref/t in SI units; gates[4] receives S1..S4. */
void fsbb_ctrl_step(fsbb_ctrl_t *c, double vout, double vref, double t,
                    double iL, double gates[4]);

const char *fsbb_ctrl_mode_name(int mode);

#ifdef __cplusplus
}
#endif
#endif /* FSBB_CTRL_H */