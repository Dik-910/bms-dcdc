/* main.c -- STM32F334 application main loop
 *
 * Control loop: 20 kHz (TIM6 interrupt) -> app_step_all -> HRTIM duty
 * (stage 1 + stage 2) and bypass relay.
 * Housekeeping: 1 kHz CAN receive + watchdog + status frame every 100 ms.
 * Bench mode: if no valid BMS command arrives within 1 s, the board runs
 * the same Vref sequence as the Simulink test, so it can be demonstrated
 * standalone; the first real DC_CMD takes over again.
 */
#include "board.h"
#include "app.h"
#include "can_protocol.h"
#include "stm32f3xx_hal.h"

void board_control_isr(void);

static app_t app;
static volatile double now_s;
static uint8_t sts_alive;

void board_control_isr(void)
{
    board_meas_t m;
    app_input_t in;
    app_output_t out;

    now_s += 50e-6;                       /* 20 kHz */
    board_measure_all(&m);
    in.vin = m.vin; in.v1 = m.v1; in.v2 = m.v2;
    in.il1 = m.il1; in.il2 = m.il2; in.iout = m.iout;
    app_step_all(&app, &in, now_s, board_now_ms(), &out);
    board_pwm_apply(out.mode1, out.duty1);
    board_pwm_apply2(out.mode2, out.duty2);
    board_bypass_set(out.bypass);

    HAL_GPIO_TogglePin(GPIOB, GPIO_PIN_5);
}

int main(void)
{
    uint32_t last_ms = 0, last_sts = 0;

    board_init();
    app_init(&app, 48.0);
    app_set_control_period(&app, 50e-6);
    now_s = 0.0;

    for (;;) {
        uint32_t ms = board_now_ms();

        if (ms != last_ms) {
            can_frame_t f;
            last_ms = ms;

            while (board_can_recv(&f)) {
                can_cmd_t c;
                if (can_cmd_decode(f.data, &c)) {
                    app_on_cmd(&app, &c, ms);
                    if (app.bench) app_enable_bench(&app, 0);
                }
            }
            app_tick(&app, ms);

            if (!app.have_alive && ms > 1000u) {
                app_enable_bench(&app, 1);   /* standalone demo */
            }
            if (ms - last_sts >= 100u) {
                uint8_t b[CAN_DLC];
                can_sts_t s;
                last_sts = ms;
                app_status(&app, &s);
                s.alive = (uint8_t)(sts_alive++ & 0x0Fu);
                can_sts_encode(&s, b);
                board_can_send(CAN_ID_DC_STS, b, CAN_DLC);
            }
        }
    }
}
