/* board.h -- port interface between the application and a target board
 *
 * A port implements these functions; the control/application code never
 * includes a vendor header.  Two ports ship with this repo:
 *   port/host       -- switching-level plant model, virtual CAN, 100 ns steps
 *   port/stm32f334  -- HRTIM PWM + ADC + bxCAN on an STM32F334 (CubeF3 HAL)
 */
#ifndef BOARD_H
#define BOARD_H

#include <stdint.h>
#include "can_protocol.h"

#ifdef __cplusplus
extern "C" {
#endif

typedef struct {
    uint32_t id;                  /* 29-bit extended id                  */
    uint8_t  dlc;
    uint8_t  data[CAN_DLC];
} can_frame_t;

void board_init(void);

/* Milliseconds since boot (wraps at 2^32). */
uint32_t board_now_ms(void);

/* Latest measurements, SI units. */
void board_measure(double *vin, double *vout, double *il);

/* Apply duty/mode to the PWM peripheral.  mode 0 must disable all gates. */
void board_pwm_apply(int mode, double duty);

/* Non-blocking CAN receive: 1 = frame copied, 0 = queue empty. */
int  board_can_recv(can_frame_t *f);

/* Encode + queue a status frame (non-blocking). */
void board_can_send(uint32_t id, const uint8_t *data, uint8_t dlc);

/* Optional: UART line for bench logging; may be a no-op. */
void board_log(const char *line);

#ifdef __cplusplus
}
#endif
#endif /* BOARD_H */
