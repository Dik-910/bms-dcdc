/* app.c -- application layer (see app.h) */
#include "app.h"

#include <math.h>
#include <string.h>

static const double bench_seq[] = { 60.0, 24.0, 12.0, 5.0, 3.3, 42.0, 60.0 };
#define BENCH_STEPS (sizeof(bench_seq) / sizeof(bench_seq[0]))
#define BENCH_STEP_S 0.030

void app_init(app_t *a, double vin_nom)
{
    memset(a, 0, sizeof(*a));
    fsbb_ctrl_init(&a->ctrl, vin_nom);
    buck_ctrl_init(&a->buck);
    vref_split_init(&a->split);
    bypass_ctrl_init(&a->bypass_state);
    a->state = DC_STATE_INIT;
    a->last_alive_ms = 0xFFFFFFFFu;
    a->mode1 = FSBB_MODE_STOP;
    a->mode2 = BUCK_MODE_OFF;
}

void app_set_control_period(app_t *a, double ts)
{
    double fc;

    if (ts <= 0.0) return;
    a->ctrl.Ts = ts;
    fc = a->ctrl.fc_i;
    if (fc > 0.1 / ts) fc = 0.1 / ts;     /* stable Euler filter at 20 kHz */
    a->ctrl.alpha_i = 1.0 - exp(-2.0 * 3.14159265358979323846 * fc * ts);
    buck_ctrl_set_period(&a->buck, ts);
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

static double app_vref(const app_t *a, double t)
{
    if (a->bench) {
        double bt = fmod(t, BENCH_STEP_S * (double)BENCH_STEPS);
        return bench_seq[(unsigned)(bt / BENCH_STEP_S)];
    }
    return (double)a->cmd.vref * 0.5;     /* 0.5 V/LSB */
}

void app_step_all(app_t *a, const app_input_t *in, double t,
                  uint32_t now_ms, app_output_t *out)
{
    double vref;
    vref_split_out_t sp;

    (void)now_ms;
    a->ctrl.Vin = (in->vin > 5.0) ? in->vin : a->ctrl.Vin;
    a->v1 = in->v1;
    a->v2 = in->v2;
    a->il1 = in->il1;
    a->il2 = in->il2;
    a->iout = in->iout;
    vref = app_vref(a, t);
    a->vref = vref;

    if (!command_allows_run(a)) {
        fsbb_ctrl_stop(&a->ctrl);
        buck_ctrl_stop(&a->buck);
        vref_split_reset(&a->split);
        bypass_ctrl_reset(&a->bypass_state);
        a->duty = 0.0;
        a->duty2 = 0.0;
        a->mode1 = FSBB_MODE_STOP;
        a->mode2 = BUCK_MODE_OFF;
        a->en2 = 0;
        a->bypass_on = 0;
        a->v1r = 0.0;
        a->v2r = vref;
        a->vbus = in->v1;
        a->ibus = 0.0;
        a->state = a->fault ? DC_STATE_FAULT : DC_STATE_READY;
        out->duty1 = 0.0;
        out->duty2 = 0.0;
        out->mode1 = FSBB_MODE_STOP;
        out->mode2 = BUCK_MODE_OFF;
        out->en2 = 0;
        out->bypass = 0;
        return;
    }

    vref_split_step(&a->split, vref, (int)a->cmd.mode, &sp);
    a->v1r = sp.v1r;
    a->v2r = sp.v2r;
    a->en2 = sp.en2;

    a->duty = fsbb_ctrl_step(&a->ctrl, in->v1, sp.v1r, in->il1, t);
    a->mode1 = a->ctrl.mode;

    a->duty2 = buck_ctrl_step(&a->buck, in->v1, in->v2, sp.v2r,
                              sp.en2 ? 1.0 : 0.0, t, in->il2, in->iout);
    a->mode2 = a->buck.mode;

    a->bypass_on = bypass_ctrl_step(&a->bypass_state, vref, sp.en2, in->v1);

    /* Status reports the node the load actually sees. */
    if (sp.en2) {
        a->vbus = in->v2;
        a->ibus = in->iout;
    } else {
        a->vbus = in->v1;
        a->ibus = (a->ctrl.mode == FSBB_MODE_BOOST)
                  ? in->il1 * (1.0 - a->duty) : in->il1;
    }
    a->state = (a->ctrl.mode == FSBB_MODE_STOP) ? DC_STATE_READY : DC_STATE_RUN;

    out->duty1 = a->duty;
    out->duty2 = a->duty2;
    out->mode1 = a->mode1;
    out->mode2 = a->mode2;
    out->en2 = sp.en2;
    out->bypass = a->bypass_on;
}

double app_step(app_t *a, double vin, double vout, double il, double t,
                uint32_t now_ms)
{
    app_input_t in;
    app_output_t out;

    in.vin = vin;
    in.v1 = vout;
    in.v2 = vout;
    in.il1 = il;
    in.il2 = 0.0;
    in.iout = 0.0;
    app_step_all(a, &in, t, now_ms, &out);
    return out.duty1;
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
