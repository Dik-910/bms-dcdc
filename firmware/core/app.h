/* app.h -- application layer: CAN command -> control cores -> PWM duty
 *
 * Board-independent.  The port layer supplies measurements, the PWM
 * peripherals and CAN; this file owns the state machine and the fail-safe
 * watchdog (500 ms without an alive-counter change).
 *
 * Two power stages are controlled:
 *   stage 1 : FSBB (fsbb_ctrl.c, 6..60 V, C twin of Supervisor.m)
 *   stage 2 : synchronous buck (buck_ctrl.c, 12 V -> 5/3.3 V, BuckCtrl.m)
 * The split / output relay logic follows VrefSplit.m and BypassGate.m.
 */
#ifndef APP_H
#define APP_H

#include "can_protocol.h"
#include "fsbb_ctrl.h"
#include "buck_ctrl.h"
#include "vref_split.h"
#include "bypass_ctrl.h"

#ifdef __cplusplus
extern "C" {
#endif

#define APP_HB_TIMEOUT_MS 500u

typedef struct {
    double vin;      /* pack / input voltage [V]                  */
    double v1;       /* stage-1 output / buck input bus [V]       */
    double v2;       /* stage-2 output / load-node voltage [V]    */
    double il1;      /* FSBB inductor current [A]                 */
    double il2;      /* buck inductor current [A]                 */
    double iout;     /* load current (shunt) [A]                  */
} app_input_t;

typedef struct {
    double duty1;    /* FSBB duty                                 */
    double duty2;    /* buck duty                                 */
    int    mode1;    /* fsbb_mode_t                               */
    int    mode2;    /* buck_mode_t (OFF / RUN / OCP)             */
    int    en2;      /* 1 = cascade active                        */
    int    bypass;   /* 1 = output relay closed (load on V1)      */
} app_output_t;

typedef struct {
    fsbb_ctrl_t    ctrl;
    buck_ctrl_t    buck;
    vref_split_t   split;
    bypass_ctrl_t  bypass_state;

    can_cmd_t cmd;              /* last accepted command              */
    uint8_t   last_alive;
    int       have_alive;
    uint32_t  last_alive_ms;

    int       fault;            /* heartbeat lost                     */
    uint8_t   state;            /* DC_STATE_*                         */
    uint8_t   alive_tx;         /* status-frame alive counter         */

    double    vref;             /* effective Vref [V]                 */
    double    vbus;             /* last reported bus voltage [V]      */
    double    ibus;             /* estimated output current [A]       */
    double    duty;             /* stage-1 duty (legacy status)       */
    double    duty2;            /* stage-2 duty                       */
    double    v1, v2;           /* last measured stage voltages [V]   */
    double    il1, il2;         /* last measured inductor currents [A]*/
    double    iout;             /* last measured load current [A]     */
    double    v1r, v2r;         /* split set-points [V]               */
    int       mode1;            /* last stage-1 mode                  */
    int       mode2;            /* last stage-2 mode                  */
    int       en2;              /* last second-stage enable           */
    int       bypass_on;        /* last relay command                 */
    int       bench;            /* 1 = self-test Vref sequence        */
    double    bench_t;
} app_t;

void app_init(app_t *a, double vin_nom);

/* Set the rate at which the control steps are called (default 1 us,
 * matching the Simulink model).  A board running the loop at 20 kHz
 * passes 50 us; both controllers re-derive their filters from it. */
void app_set_control_period(app_t *a, double ts);

/* Feed one received DC_CMD (already passed through can_cmd_decode). */
void app_on_cmd(app_t *a, const can_cmd_t *cmd, uint32_t now_ms);

/* Enable the on-board benchmark: cycle 60 -> 24 -> 12 -> 5 -> 3.3 -> 42
 * -> 60 V every 30 ms, no CAN required.  Used to demo the board standalone. */
void app_enable_bench(app_t *a, int on);

/* Periodic 1 kHz housekeeping (watchdog). Call from the main loop. */
void app_tick(app_t *a, uint32_t now_ms);

/* Full two-stage step (preferred for new ports):
 * fills out with both duties/modes, the relay state and the active stage. */
void app_step_all(app_t *a, const app_input_t *in, double t,
                  uint32_t now_ms, app_output_t *out);

/* Legacy single-stage step (host test, first-stage only): returns FSBB duty
 * and sets a->ctrl.mode.  vin/vout/il are SI units, t in seconds. */
double app_step(app_t *a, double vin, double vout, double il, double t,
                uint32_t now_ms);

void app_status(const app_t *a, can_sts_t *sts);

#ifdef __cplusplus
}
#endif
#endif /* APP_H */
