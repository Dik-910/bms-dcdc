/* app.c -- application layer (see app.h) */
#include "app.h"

#include <math.h>
#include <string.h>

static const double bench_seq[] = { 60.0, 24.0, 12.0, 42.0, 60.0 };
#define BENCH_STEPS (sizeof(bench_seq) / sizeof(bench_seq[0]))
#define BENCH_STEP_S 0.030

void app_init(app_t *a, double vin_nom)
{
    memset(a, 0, sizeof(*a));
    fsbb_ctrl_init(&a->ctrl, vin_nom);
    a->state = DC_STATE_INIT;
    a->last_alive_ms = 0xFFFFFFFFu;
}

void app_set_control_period(app_t *a, double ts)
{
    a->ctrl.Ts = ts;
    a->ctrl.alpha_i = 1.0 - exp(-2.0 * 3.14159265358979323846 * a->ctrl.fc_i * ts);
}

void app_on_cmd(app_t *a, const can_cmd_t *cmd, uint32_t now_ms)
{
    if (cmd->alive != a->last_alive || !a->have_alive) {
        a->last_alive_ms = now_ms;
    }
    a->last_alive = cmd->alive;
    a->have_alive = 1;
    a->cmd = *cmd;
    a->fault = 0;                    /* a fresh command clears HB_LOST */
}

void app_enable_bench(app_t *a, int on)
{
    a->bench = on;
}

void app_tick(app_t *a, uint32_t now_ms)
{
    if (a->bench) {
        return;
    }
    if (a->have_alive) {
        if ((uint32_t)(now_ms - a->last_alive_ms) > APP_HB_TIMEOUT_MS) {
            a->fault = 1;
        }
    } else if (now_ms > 1000u) {
        a->fault = 1;                /* no BMS at all */
    }
}

static int command_allows_run(const app_t *a)
{
    if (a->bench) {
        return 1;
    }
    if (!a->have_alive) {
        return 0;
    }
    if (a->fault || a->cmd.mode == 0) {
        return 0;
    }
    if (a->cmd.vref == 0 || a->cmd.ilim_chg == 0 || a->cmd.ilim_dsg == 0) {
        return 0;
    }
    return 1;
}

double app_step(app_t *a, double vin, double vout, double il, double t,
                uint32_t now_ms)
{
    double vref;

    a->ctrl.Vin = (vin > 5.0) ? vin : a->ctrl.Vin;
    a->vbus = vout;

    if (a->bench) {
        double bt = fmod(t, BENCH_STEP_S * (double)BENCH_STEPS);
        vref = bench_seq[(unsigned)(bt / BENCH_STEP_S)];
    } else {
        vref = (double)a->cmd.vref * 0.5;   /* 0.5 V/LSB */
    }
    a->vref = vref;

    if (!command_allows_run(a)) {
        fsbb_ctrl_stop(&a->ctrl);
        a->duty = 0.0;
        a->state = a->fault ? DC_STATE_FAULT : DC_STATE_READY;
        return 0.0;
    }

    a->duty = fsbb_ctrl_step(&a->ctrl, vout, vref, il, t);
    a->state = (a->ctrl.mode == FSBB_MODE_STOP) ? DC_STATE_READY : DC_STATE_RUN;

    if (a->ctrl.mode == FSBB_MODE_BOOST) {
        a->ibus = il * (1.0 - a->duty);
    } else {
        a->ibus = il;
    }
    return a->duty;
}

void app_status(const app_t *a, can_sts_t *sts)
{
    double d = a->duty;
    double v = a->vbus;
    double i = a->ibus;

    sts->state = a->state;
    sts->alive = a->alive_tx;
    sts->vbus  = (uint16_t)(v * 10.0 + 0.5);
    sts->ibus  = (int16_t)(i * 10.0 + (i >= 0 ? 0.5 : -0.5));
    sts->duty  = (uint8_t)((d * 100.0) / 0.4 + 0.5);
    sts->fault = a->fault ? DC_FAULT_HB_LOST : 0u;
}
