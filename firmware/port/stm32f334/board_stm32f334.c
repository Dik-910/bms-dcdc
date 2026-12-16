/* board_stm32f334.c -- STM32F334 port: HRTIM PWM, ADC, bxCAN, 20 kHz tick
 *
 * Target: STM32F334C8/K8 (Cortex-M4F, 64 MHz, HRTIM 4.6 GHz DLL).
 * Uses STM32CubeF3 HAL; see port/stm32f334/README.md for the clock tree and
 * the HRTIM configuration this file assumes.
 *
 * NOTE: this port is provided as a reference implementation.  It is not
 * compiled by CI (no arm-none-eabi toolchain in the repo); the portable
 * core it drives is validated by `make host`.  Check pin map and ADC
 * scaling on your board before connecting a power stage.
 */
#include "board.h"
#include "board_pins.h"

#include "stm32f3xx_hal.h"

void board_control_isr(void);       /* implemented in main.c */
void Error_Handler(void);

/* ---- clock: HSI/2 * 16 = 64 MHz ---------------------------------------- */
#define SYSCLK_HZ 64000000u
/* HRTIM high-resolution clock: PLL x 32 through the DLL.  If your board
 * differs, recompute PWM_PERIOD and DT_COUNTS below. */
#define HRTIM_CK_HZ (SYSCLK_HZ * 32u)

#define PWM_HZ      150000u
#define PWM_PERIOD  (HRTIM_CK_HZ / PWM_HZ - 1u)
#define DEAD_NS     200u
#define DT_COUNTS   ((HRTIM_CK_HZ / 1000000000u) * DEAD_NS / 1000u)

static HRTIM_HandleTypeDef hhrtim;
static ADC_HandleTypeDef   hadc1;
static CAN_HandleTypeDef   hcan;
static TIM_HandleTypeDef   htim6;
static DMA_HandleTypeDef   hdma_adc1;

static volatile uint16_t adc_raw[6];        /* VIN, VOUT, IL, V2, IL2, IOUT */
static volatile int      pwm_mode;
static volatile int      pwm_mode2;
static volatile uint32_t pwm_cmp_a, pwm_cmp_b, pwm_cmp_c;

static can_frame_t rxq[16];
static volatile uint8_t rx_head, rx_tail;

/* ---- clock / GPIO ------------------------------------------------------- */
static void clock_init(void)
{
    RCC_OscInitTypeDef osc = {0};
    RCC_ClkInitTypeDef clk = {0};

    osc.OscillatorType = RCC_OSCILLATORTYPE_HSI;
    osc.HSIState = RCC_HSI_ON;
    osc.HSICalibrationValue = RCC_HSICALIBRATION_DEFAULT;
    osc.PLL.PLLState = RCC_PLL_ON;
    osc.PLL.PLLSource = RCC_PLLSOURCE_HSI_DIV2;
    osc.PLL.PLLMUL = RCC_PLL_MUL16;
    if (HAL_RCC_OscConfig(&osc) != HAL_OK) Error_Handler();

    clk.ClockType = RCC_CLOCKTYPE_HCLK | RCC_CLOCKTYPE_SYSCLK |
                    RCC_CLOCKTYPE_PCLK1 | RCC_CLOCKTYPE_PCLK2;
    clk.SYSCLKSource = RCC_SYSCLKSOURCE_PLLCLK;
    clk.AHBCLKDivider = RCC_SYSCLK_DIV1;
    clk.APB1CLKDivider = RCC_HCLK_DIV2;
    clk.APB2CLKDivider = RCC_HCLK_DIV1;
    if (HAL_RCC_ClockConfig(&clk, FLASH_LATENCY_2) != HAL_OK) Error_Handler();
}

static void gpio_init(void)
{
    GPIO_InitTypeDef g = {0};

    __HAL_RCC_GPIOA_CLK_ENABLE();
    __HAL_RCC_GPIOB_CLK_ENABLE();

    /* HRTIM outputs (AF13) */
    g.Pin = PWM_LEG_A_HS | PWM_LEG_A_LS | PWM_LEG_B_HS | PWM_LEG_B_LS;
    g.Mode = GPIO_MODE_AF_PP;
    g.Pull = GPIO_NOPULL;
    g.Speed = GPIO_SPEED_FREQ_HIGH;
    g.Alternate = PWM_GPIO_AF;
    HAL_GPIO_Init(PWM_GPIO_PORT, &g);

    /* Second-stage buck HRTIM outputs (TC1/TC2, AF13) */
    g.Pin = PWM2_HS_PIN | PWM2_LS_PIN;
    g.Mode = GPIO_MODE_AF_PP;
    g.Alternate = PWM2_GPIO_AF;
    HAL_GPIO_Init(PWM2_GPIO_PORT, &g);

    /* CAN (AF9) */
    g.Pin = CAN_RX_PIN | CAN_TX_PIN;
    g.Mode = GPIO_MODE_AF_PP;
    g.Alternate = CAN_GPIO_AF;
    HAL_GPIO_Init(CAN_GPIO_PORT, &g);

    /* status LED and output bypass relay */
    g.Pin = LED_PIN | BYPASS_RELAY_PIN;
    g.Mode = GPIO_MODE_OUTPUT_PP;
    g.Pull = GPIO_NOPULL;
    g.Speed = GPIO_SPEED_FREQ_LOW;
    HAL_GPIO_Init(LED_PORT, &g);
    HAL_GPIO_WritePin(LED_PORT, LED_PIN, GPIO_PIN_RESET);
    HAL_GPIO_WritePin(BYPASS_RELAY_PORT, BYPASS_RELAY_PIN, GPIO_PIN_RESET);

    /* ADC inputs: PA0..PA3 (VIN, VOUT, IL, V2), PB0/PB1 (iL2, iout) */
    g.Pin = ADC_IN_A_PINS;
    g.Mode = GPIO_MODE_ANALOG;
    g.Pull = GPIO_NOPULL;
    HAL_GPIO_Init(GPIOA, &g);
    g.Pin = ADC_IN_B_PINS;
    HAL_GPIO_Init(GPIOB, &g);
}

/* ---- ADC: 6 channels, DMA circular -------------------------------------- */
static void adc_init(void)
{
    ADC_ChannelConfTypeDef ch = {0};

    __HAL_RCC_ADC12_CLK_ENABLE();
    __HAL_RCC_DMA1_CLK_ENABLE();

    hadc1.Instance = ADC1;
    hadc1.Init.ClockPrescaler = ADC_CLOCK_SYNC_PCLK_DIV4;
    hadc1.Init.Resolution = ADC_RESOLUTION_12B;
    hadc1.Init.ScanConvMode = ADC_SCAN_ENABLE;
    hadc1.Init.ContinuousConvMode = ENABLE;
    hadc1.Init.DiscontinuousConvMode = DISABLE;
    hadc1.Init.ExternalTrigConv = ADC_SOFTWARE_START;
    hadc1.Init.DataAlign = ADC_DATAALIGN_RIGHT;
    hadc1.Init.NbrOfConversion = 6;
    hadc1.Init.DMAContinuousRequests = ENABLE;
    hadc1.Init.EOCSelection = ADC_EOC_SEQ_CONV;
    if (HAL_ADC_Init(&hadc1) != HAL_OK) Error_Handler();

    ch.Channel = ADC_CH_VIN;  ch.Rank = ADC_REGULAR_RANK_1; ch.SamplingTime = ADC_SAMPLETIME_71CYCLES_5;
    HAL_ADC_ConfigChannel(&hadc1, &ch);
    ch.Channel = ADC_CH_VOUT; ch.Rank = ADC_REGULAR_RANK_2; ch.SamplingTime = ADC_SAMPLETIME_71CYCLES_5;
    HAL_ADC_ConfigChannel(&hadc1, &ch);
    ch.Channel = ADC_CH_IL;   ch.Rank = ADC_REGULAR_RANK_3; ch.SamplingTime = ADC_SAMPLETIME_7CYCLES_5;
    HAL_ADC_ConfigChannel(&hadc1, &ch);
    ch.Channel = ADC_CH_V2;   ch.Rank = ADC_REGULAR_RANK_4; ch.SamplingTime = ADC_SAMPLETIME_7CYCLES_5;
    HAL_ADC_ConfigChannel(&hadc1, &ch);
    ch.Channel = ADC_CH_IL2;  ch.Rank = ADC_REGULAR_RANK_5; ch.SamplingTime = ADC_SAMPLETIME_7CYCLES_5;
    HAL_ADC_ConfigChannel(&hadc1, &ch);
    ch.Channel = ADC_CH_IOUT; ch.Rank = ADC_REGULAR_RANK_6; ch.SamplingTime = ADC_SAMPLETIME_7CYCLES_5;
    HAL_ADC_ConfigChannel(&hadc1, &ch);

    hdma_adc1.Instance = DMA1_Channel1;
    hdma_adc1.Init.Direction = DMA_PERIPH_TO_MEMORY;
    hdma_adc1.Init.PeriphInc = DMA_PINC_DISABLE;
    hdma_adc1.Init.MemInc = DMA_MINC_ENABLE;
    hdma_adc1.Init.PeriphDataAlignment = DMA_PDATAALIGN_HALFWORD;
    hdma_adc1.Init.MemDataAlignment = DMA_MDATAALIGN_HALFWORD;
    hdma_adc1.Init.Mode = DMA_CIRCULAR;
    hdma_adc1.Init.Priority = DMA_PRIORITY_HIGH;
    HAL_DMA_Init(&hdma_adc1);
    __HAL_LINKDMA(&hadc1, DMA_Handle, hdma_adc1);

    HAL_ADC_Start_DMA(&hadc1, (uint32_t *)adc_raw, 6);
}

/* ---- HRTIM: 150 kHz complementary legs with dead time ------------------- */
static void hrtim_init(void)
{
    HRTIM_TimeBaseCfgTypeDef tb = {0};
    HRTIM_TimerCfgTypeDef tcfg = {0};
    HRTIM_OutputCfgTypeDef ocfg = {0};
    HRTIM_DeadTimeCfgTypeDef dt = {0};
    uint8_t i;

    __HAL_RCC_HRTIM1_CLK_ENABLE();

    hhrtim.Instance = HRTIM1;
    hhrtim.Init.HRTIMInterruptResquests = HRTIM_IT_NONE;
    hhrtim.Init.SyncOptions = HRTIM_SYNCOPTION_NONE;
    hhrtim.Init.SyncInputSource = HRTIM_SYNCINPUTSOURCE_NONE;
    if (HAL_HRTIM_Init(&hhrtim) != HAL_OK) Error_Handler();

    tb.Period = PWM_PERIOD;
    tb.RepetitionCounter = 0;
    tb.PrescalerRatio = HRTIM_PRESCALERRATIO_MUL32;   /* DLL x32 */
    tb.Mode = HRTIM_MODE_CONTINUOUS;
    HAL_HRTIM_TimeBaseConfig(&hhrtim, HRTIM_TIMERINDEX_TIMER_A, &tb);
    HAL_HRTIM_TimeBaseConfig(&hhrtim, HRTIM_TIMERINDEX_TIMER_B, &tb);
    HAL_HRTIM_TimeBaseConfig(&hhrtim, HRTIM_TIMERINDEX_TIMER_C, &tb);

    /* outputs: high side set at period, reset on CMP1; low side opposite.
     * A/B are the FSBB legs, C is the second-stage buck. */
    for (i = 0; i < 3; ++i) {
        uint32_t t, out_hi, out_lo;
        if (i == 0) {
            t = HRTIM_TIMERINDEX_TIMER_A; out_hi = HRTIM_OUTPUT_TA1; out_lo = HRTIM_OUTPUT_TA2;
        } else if (i == 1) {
            t = HRTIM_TIMERINDEX_TIMER_B; out_hi = HRTIM_OUTPUT_TB1; out_lo = HRTIM_OUTPUT_TB2;
        } else {
            t = HRTIM_TIMERINDEX_TIMER_C; out_hi = HRTIM_OUTPUT_TC1; out_lo = HRTIM_OUTPUT_TC2;
        }

        tcfg.Mode = HRTIM_MODE_CONTINUOUS;
        tcfg.DACTrigger = HRTIM_DACTRIG_NONE;
        tcfg.PrescalerRatio = HRTIM_PRESCALERRATIO_MUL32;
        tcfg.ResetTrigger = HRTIM_RESETTRIGGER_NONE;
        tcfg.ResetUpdate = HRTIM_UPDATEONREPETITION_ENABLED;
        HAL_HRTIM_WaveformTimerConfig(&hhrtim, t, &tcfg);

        ocfg.Polarity = HRTIM_OUTPUTPOLARITY_HIGH;
        ocfg.SetSource = HRTIM_OUTPUTSET_TIMPERIOD;
        ocfg.ResetSource = HRTIM_OUTPUTRESET_TIMCMP1;
        ocfg.IdleMode = HRTIM_OUTPUTIDLEMODE_NONE;
        ocfg.IdleLevel = HRTIM_OUTPUTIDLELEVEL_INACTIVE;
        ocfg.FaultLevel = HRTIM_OUTPUTFAULTLEVEL_INACTIVE;
        ocfg.ChopperModeEnable = HRTIM_OUTPUTCHOPPERMODE_DISABLED;
        ocfg.BurstModeEntry = HRTIM_OUTPUTBURSTMODEENTRY_REGULAR;
        HAL_HRTIM_WaveformOutputConfig(&hhrtim, t, out_hi, &ocfg);

        ocfg.SetSource = HRTIM_OUTPUTSET_NONE;
        ocfg.ResetSource = HRTIM_OUTPUTRESET_NONE;
        ocfg.IdleLevel = HRTIM_OUTPUTIDLELEVEL_INACTIVE;
        HAL_HRTIM_WaveformOutputConfig(&hhrtim, t, out_lo, &ocfg);

        dt.RisingValue = DT_COUNTS;
        dt.RisingLock = HRTIM_DEADTIME_LOCK_OFF;
        dt.FallingValue = DT_COUNTS;
        dt.FallingLock = HRTIM_DEADTIME_LOCK_OFF;
        dt.DTUnits = HRTIM_TIMDEADTIMEUNIT_NANOSECOND;
        dt.Prescaler = HRTIM_TIMDEADTIME_PRESCALERRATIO_DIV1;
        HAL_HRTIM_DeadTimeConfig(&hhrtim, t, &dt);
    }
}

/* ---- CAN 500 kbit/s ----------------------------------------------------- */
static void can_init(void)
{
    CAN_FilterTypeDef f = {0};

    __HAL_RCC_CAN1_CLK_ENABLE();

    hcan.Instance = CAN;
    hcan.Init.Prescaler = 4;             /* 8 MHz / 4 / 16 = 500 kbit/s */
    hcan.Init.Mode = CAN_MODE_NORMAL;
    hcan.Init.SyncJumpWidth = CAN_SJW_1TQ;
    hcan.Init.TimeSeg1 = CAN_BS1_13TQ;
    hcan.Init.TimeSeg2 = CAN_BS2_2TQ;
    hcan.Init.TimeTriggeredMode = DISABLE;
    hcan.Init.AutoBusOff = ENABLE;
    hcan.Init.AutoWakeUp = DISABLE;
    hcan.Init.AutoRetransmission = ENABLE;
    hcan.Init.ReceiveFifoLocked = DISABLE;
    hcan.Init.TransmitFifoPriority = DISABLE;
    if (HAL_CAN_Init(&hcan) != HAL_OK) Error_Handler();

    f.FilterBank = 0;
    f.FilterMode = CAN_FILTERMODE_IDMASK;
    f.FilterScale = CAN_FILTERSCALE_32BIT;
    f.FilterIdHigh = (uint16_t)((CAN_ID_DC_CMD >> 13) & 0xFFFFu);
    f.FilterIdLow = (uint16_t)(((CAN_ID_DC_CMD << 3) & 0xFFF8u) | 0x4u);
    f.FilterMaskIdHigh = 0xFFFF;
    f.FilterMaskIdLow = 0xFFFF;
    f.FilterFIFOAssignment = CAN_RX_FIFO0;
    f.FilterActivation = ENABLE;
    HAL_CAN_ConfigFilter(&hcan, &f);

    HAL_CAN_Start(&hcan);
    HAL_CAN_ActivateNotification(&hcan, CAN_IT_RX_FIFO0_MSG_PENDING);
}

/* ---- 20 kHz control tick ------------------------------------------------ */
static void tim6_init(void)
{
    TIM_ClockConfigTypeDef c = {0};
    TIM_MasterConfigTypeDef m = {0};

    __HAL_RCC_TIM6_CLK_ENABLE();
    htim6.Instance = TIM6;
    htim6.Init.Prescaler = 0;
    htim6.Init.CounterMode = TIM_COUNTERMODE_UP;
    htim6.Init.Period = (SYSCLK_HZ / 20000u) - 1u;
    htim6.Init.AutoReloadPreload = TIM_AUTORELOAD_PRELOAD_DISABLE;
    HAL_TIM_Base_Init(&htim6);

    c.ClockSource = TIM_CLOCKSOURCE_INTERNAL;
    HAL_TIM_ConfigClockSource(&htim6, &c);
    m.MasterOutputTrigger = TIM_TRGO_RESET;
    m.MasterSlaveMode = TIM_MASTERSLAVEMODE_DISABLE;
    HAL_TIMEx_MasterConfigSynchronization(&htim6, &m);

    HAL_NVIC_SetPriority(TIM6_DAC_IRQn, 0, 0);
    HAL_NVIC_EnableIRQ(TIM6_DAC_IRQn);
    HAL_TIM_Base_Start_IT(&htim6);
}

/* ---- board API ---------------------------------------------------------- */
void board_init(void)
{
    HAL_Init();
    clock_init();
    gpio_init();
    adc_init();
    hrtim_init();
    can_init();
    tim6_init();

    /* Start the counters but keep ALL gate outputs off until the controller
     * requests a mode; the relay starts open. */
    HAL_HRTIM_WaveformOutputStop(&hhrtim,
        HRTIM_OUTPUT_TA1 | HRTIM_OUTPUT_TA2 | HRTIM_OUTPUT_TB1 | HRTIM_OUTPUT_TB2 |
        HRTIM_OUTPUT_TC1 | HRTIM_OUTPUT_TC2);
    HAL_HRTIM_WaveformCounterStart(&hhrtim,
        HRTIM_TIMERID_TIMER_A | HRTIM_TIMERID_TIMER_B | HRTIM_TIMERID_TIMER_C);
    pwm_mode = 0;
    pwm_mode2 = 0;
}

uint32_t board_now_ms(void) { return HAL_GetTick(); }

void board_measure(double *vin, double *vout, double *il)
{
    *vin  = (double)adc_raw[0] * ADC_V_PER_LSB_VIN;
    *vout = (double)adc_raw[1] * ADC_V_PER_LSB_VOUT;
    *il   = (double)adc_raw[2] * ADC_A_PER_LSB_IL;
}

void board_measure_all(board_meas_t *m)
{
    double raw;

    m->vin  = (double)adc_raw[0] * ADC_V_PER_LSB_VIN;
    m->v1   = (double)adc_raw[1] * ADC_V_PER_LSB_VOUT;
    m->il1  = (double)adc_raw[2] * ADC_A_PER_LSB_IL;
    m->v2   = (double)adc_raw[3] * ADC_V_PER_LSB_V2;

    /* current sense is offset at 1.65 V (raw 2048);
     * iL2 is bidirectional (synchronous buck), iout is clamped at zero */
    m->il2 = ((double)adc_raw[4] - (double)ADC_IL2_ZERO_RAW) * ADC_A_PER_LSB_IL2;

    raw = (double)adc_raw[5] - (double)ADC_IOUT_ZERO_RAW;
    if (raw < 0.0) raw = 0.0;
    m->iout = raw * ADC_A_PER_LSB_IOUT;
}

void board_bypass_set(int closed)
{
    HAL_GPIO_WritePin(BYPASS_RELAY_PORT, BYPASS_RELAY_PIN,
                      closed ? GPIO_PIN_SET : GPIO_PIN_RESET);
}

void board_pwm_apply2(int mode, double duty)
{
    uint32_t c;

    if (mode != 1 || duty <= 0.0) {
        HAL_HRTIM_WaveformOutputStop(&hhrtim,
            HRTIM_OUTPUT_TC1 | HRTIM_OUTPUT_TC2);
        pwm_mode2 = 0;
        return;
    }
    if (pwm_mode2 == 0) {
        HAL_HRTIM_WaveformOutputStart(&hhrtim, HRTIM_OUTPUT_TC1 | HRTIM_OUTPUT_TC2);
    }
    pwm_mode2 = mode;
    c = (uint32_t)(duty * (double)PWM_PERIOD);
    pwm_cmp_c = c;
    __HAL_HRTIM_SETCOMPARE(&hhrtim, HRTIM_TIMERINDEX_TIMER_C, HRTIM_COMPAREUNIT_1, c);
}

void board_pwm_apply(int mode, double duty)
{
    uint32_t a, b;

    if (mode == 0 || duty <= 0.0) {
        HAL_HRTIM_WaveformOutputStop(&hhrtim,
            HRTIM_OUTPUT_TA1 | HRTIM_OUTPUT_TA2 | HRTIM_OUTPUT_TB1 | HRTIM_OUTPUT_TB2);
        pwm_mode = 0;
        return;
    }
    if (pwm_mode == 0) {
        HAL_HRTIM_WaveformOutputStart(&hhrtim,
            HRTIM_OUTPUT_TA1 | HRTIM_OUTPUT_TA2 | HRTIM_OUTPUT_TB1 | HRTIM_OUTPUT_TB2);
    }
    pwm_mode = mode;

    /* mode 1 BUCK : leg A PWM at d, leg B high side static on
     * mode 2 BOOST: leg A static on, leg B PWM at 1-d
     * mode 3 MIX   : both legs PWM at d and 1-d */
    if (mode == 1) {
        a = (uint32_t)(duty * (double)PWM_PERIOD);
        b = PWM_PERIOD + 1u;                 /* compare never matches -> high */
    } else if (mode == 2) {
        a = PWM_PERIOD + 1u;
        b = (uint32_t)((1.0 - duty) * (double)PWM_PERIOD);
    } else {
        a = (uint32_t)(duty * (double)PWM_PERIOD);
        b = (uint32_t)((1.0 - duty) * (double)PWM_PERIOD);
    }
    pwm_cmp_a = a;
    pwm_cmp_b = b;
    __HAL_HRTIM_SETCOMPARE(&hhrtim, HRTIM_TIMERINDEX_TIMER_A, HRTIM_COMPAREUNIT_1, a);
    __HAL_HRTIM_SETCOMPARE(&hhrtim, HRTIM_TIMERINDEX_TIMER_B, HRTIM_COMPAREUNIT_1, b);
}

int board_can_recv(can_frame_t *f)
{
    uint8_t next;
    if (rx_tail == rx_head) return 0;
    next = (uint8_t)((rx_tail + 1u) % 16u);
    *f = rxq[rx_tail];
    rx_tail = next;
    return 1;
}

void board_can_send(uint32_t id, const uint8_t *data, uint8_t dlc)
{
    CAN_TxHeaderTypeDef h;
    uint32_t mailbox;

    if (HAL_CAN_GetTxMailboxesFreeLevel(&hcan) == 0) return;
    h.ExtId = id;
    h.IDE = CAN_ID_EXT;
    h.RTR = CAN_RTR_DATA;
    h.DLC = dlc;
    h.TransmitGlobalTime = DISABLE;
    HAL_CAN_AddTxMessage(&hcan, &h, (uint8_t *)data, &mailbox);
}

void board_log(const char *line) { (void)line; }

/* ---- HAL callbacks ------------------------------------------------------ */
void HAL_CAN_RxFifo0MsgPendingCallback(CAN_HandleTypeDef *h)
{
    CAN_RxHeaderTypeDef rh;
    can_frame_t f;
    uint8_t next;

    if (HAL_CAN_GetRxMessage(h, CAN_RX_FIFO0, &rh, f.data) != HAL_OK) return;
    if (rh.IDE != CAN_ID_EXT || rh.ExtId != CAN_ID_DC_CMD) return;
    f.id = rh.ExtId;
    f.dlc = (uint8_t)rh.DLC;
    next = (uint8_t)((rx_head + 1u) % 16u);
    if (next == rx_tail) return;             /* overflow: drop newest */
    rxq[rx_head] = f;
    rx_head = next;
}

void HAL_TIM_PeriodElapsedCallback(TIM_HandleTypeDef *htim)
{
    if (htim->Instance == TIM6) {
        board_control_isr();                 /* implemented in main.c */
    }
}

void Error_Handler(void)
{
    __disable_irq();
    for (;;) { }
}
