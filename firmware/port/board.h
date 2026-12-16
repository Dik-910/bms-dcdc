/* board.h -- port interface between the application and a target board
 *
 * A port implements these functions; the control/application code never
 * includes a vendor header.  Two ports ship with this repo:
 *   port/host       -- switching-level plant model, virtual CAN, 100 ns steps
 *   port/stm32f334  -- HRTIM PWM + ADC + bxCAN on an STM32F334 (CubeF3 HAL)
 *
 * The two-stage extension is optional for legacy single-stage ports: the
 * full app_step_all() path uses board_measure_all(), board_pwm_apply2() and
 * board_bypass_set().  A port that only implements the legacy functions
 * still drives stage 1 (board_measure + board_pwm_apply).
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

typedef struct {
    double vin;                   /* pack / input voltage [V]             */
    double v1;                    /* stage-1 bus voltage [V]              */
    double v2;                    /* stage-2 / load-node voltage [V]      */
    double il1;                   /* FSBB inductor current [A]            */
    double il2;                   /* buck inductor current [A]            */
    double iout;                  /* load current (shunt) [A]             */
} board_meas_t;

void board_init(void);

/* Milliseconds since boot (wraps at 2^32). */
uint32_t board_now_ms(void);

/* Latest measurements, SI units. */
void board_measure(double *vin, double *vout, double *il);

/* Full two-stage measurements.  Legacy ports may provide only the first
 * three channels; implement this in every real port. */
void board_measure_all(board_meas_t *m);

/* Apply duty/mode to the PWM peripheral.  mode 0 must disable all gates
 * (FSBB, stage 1). */
void board_pwm_apply(int mode, double duty);

/* Apply duty/mode to the second-stage synchronous buck.  mode is
 * buck_mode_t: 0 = off (both gates low), 1 = run, 2 = OCP (both gates off).
 * A legacy port without a second stage can leave this as a no-op. */
void board_pwm_apply2(int mode, double duty);

/* Drive the output bypass relay (1 = closed: load directly on V1). */
void board_bypass_set(int closed);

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
