/* app.h -- application layer: CAN command -> control core -> PWM duty
 *
 * Board-independent.  The port layer supplies measurements, the PWM
 * peripheral and CAN; this file owns the state machine and the fail-safe
 * watchdog (500 ms without an alive-counter change).
 */
#ifndef APP_H
#define APP_H

#include "can_protocol.h"
#include "fsbb_ctrl.h"

#ifdef __cplusplus
extern "C" {
#endif

#define APP_HB_TIMEOUT_MS 500u

typedef struct {
    fsbb_ctrl_t ctrl;

    can_cmd_t cmd;              /* last accepted command              */
    uint8_t   last_alive;
    int       have_alive;
    uint32_t  last_alive_ms;

    int       fault;            /* heartbeat lost                     */
    uint8_t   state;            /* DC_STATE_*                         */
    uint8_t   alive_tx;         /* status-frame alive counter         */

    double    vref;             /* effective Vref [V]                 */
    double    vbus;             /* last measured bus voltage [V]      */
    double    ibus;             /* estimated bus current [A]          */
    double    duty;
    int       bench;            /* 1 = self-test Vref sequence        */
    double    bench_t;
} app_t;

void app_init(app_t *a, double vin_nom);

/* Set the rate at which app_step() will be called (default 1 us, matching
 * the Simulink model).  A board running the loop at 20 kHz passes 50 us;
 * the iL filter and the integrator are re-derived from it. */
void app_set_control_period(app_t *a, double ts);

/* Feed one received DC_CMD (already passed through can_cmd_decode). */
void app_on_cmd(app_t *a, const can_cmd_t *cmd, uint32_t now_ms);

/* Enable the on-board benchmark: cycle 60->24->12->42->60 V every 30 ms,
 * no CAN required.  Used to demo the board standalone. */
void app_enable_bench(app_t *a, int on);

/* Periodic 1 kHz housekeeping (watchdog). Call from the main loop. */
void app_tick(app_t *a, uint32_t now_ms);

/* Per-PWM-step update: returns duty and sets a->ctrl.mode.
 * vin/vout/il are SI units, t in seconds. */
double app_step(app_t *a, double vin, double vout, double il, double t,
                uint32_t now_ms);

void app_status(const app_t *a, can_sts_t *sts);

#ifdef __cplusplus
}
#endif
#endif /* APP_H */
