/* board_pins.h -- STM32F334 (F3348-Discovery / custom) pin map
 *
 * Adjust to your board.  Defaults follow the STM32F3348-Discovery HRTIM
 * buck-boost example, which is the board the reference firmware uses.
 */
#ifndef BOARD_PINS_H
#define BOARD_PINS_H

/* HRTIM outputs: TA1/TA2 drive leg A (S1 high / S2 low),
 *                TB1/TB2 drive leg B (S3 high / S4 low). */
#define PWM_LEG_A_HS  GPIO_PIN_8   /* PA8  HRTIM1_CHA1 */
#define PWM_LEG_A_LS  GPIO_PIN_9   /* PA9  HRTIM1_CHA2 */
#define PWM_LEG_B_HS  GPIO_PIN_10  /* PA10 HRTIM1_CHB1 */
#define PWM_LEG_B_LS  GPIO_PIN_11  /* PA11 HRTIM1_CHB2 */
#define PWM_GPIO_PORT GPIOA
#define PWM_GPIO_AF   GPIO_AF13_HRTIM1

/* ADC channels (regular scan, DMA circular). */
#define ADC_CH_VIN    ADC_CHANNEL_1   /* PA0 */
#define ADC_CH_VOUT   ADC_CHANNEL_2   /* PA1 */
#define ADC_CH_IL     ADC_CHANNEL_3   /* PA2 */

/* Sensor scaling: volts (or amps) per ADC LSB, 12 bit, 3.3 V ref.
 * 48 V bus: 100k/6.8k divider -> 0.0657 V/LSB
 * 60 V out: 110k/6.8k divider -> 0.0711 V/LSB
 * current: 1 mOhm shunt x 50 gain -> 0.00161 A/LSB
 * Replace with your calibration. */
#define ADC_V_PER_LSB_VIN   0.0657
#define ADC_V_PER_LSB_VOUT  0.0711
#define ADC_A_PER_LSB_IL    0.00161

/* CAN: PA11/PA12 are HRTIM here, so use PB8/PB9 (F334 CAN pins). */
#define CAN_RX_PIN   GPIO_PIN_8
#define CAN_TX_PIN   GPIO_PIN_9
#define CAN_GPIO_PORT GPIOB
#define CAN_GPIO_AF  GPIO_AF9_CAN

/* UART debug: PA2/PA3 conflict with ADC, use PB3/PB4 (USART2 remap) if wired. */
#define DBG_UART     USART2

/* Status LED. */
#define LED_PIN      GPIO_PIN_5
#define LED_PORT     GPIOB

#endif /* BOARD_PINS_H */
