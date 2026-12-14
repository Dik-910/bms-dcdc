# STM32F334 端口

这是 `firmware/core` 的板级实现：HRTIM 生成四路门极，ADC 采样母线电压/电感电流，
bxCAN 收发 BMS 命令帧，20 kHz 控制中断调用同一套 `app_step()`。

> **状态**：参考实现，仓库内没有 ARM 工具链，因此未在本机编译/上板验证。
> 可验证部分是 `firmware/core` + 主机仿真（`make host`，见上级 README）。
> 上功率级前务必先低压、限流、示波器确认门极时序与死区。

## 硬件假设

| 项 | 取值 |
|---|---|
| MCU | STM32F334C8/K8（Cortex-M4F，64 MHz） |
| 系统时钟 | HSI/2 × 16 = 64 MHz（`clock_init`） |
| HRTIM | PLL × 32（DLL），150 kHz，死区 200 ns |
| 门极 | TA1/TA2 = A 桥高/低（PA8/PA9），TB1/TB2 = B 桥高/低（PA10/PA11） |
| ADC | VIN=PA0/CH1，VOUT=PA1/CH2，IL=PA2/CH3，DMA 循环 |
| CAN | PB8/PB9，500 kbit/s，只听 `0x18FF0020` |
| 控制频率 | 20 kHz（TIM6），`app_set_control_period(50e-6)` |

分压/采样系数在 `board_pins.h`，按实际电阻与 shunt 改。

### 与 Simulink 的差异

仿真里门极由 MATLAB Function 在 100 ns 网格上"算"出来；板上由 HRTIM 硬件产生，
软件只写比较值：

- BUCK：A 桥互补 PWM（`CMP1 = d·PER`），B 桥高边常通（`CMP1 > PER` 不翻转）。
- BOOST：A 桥高边常通，B 桥互补 PWM（`CMP1 = (1−d)·PER`）。
- MIX：两桥都互补（`d` 与 `1−d`）。
- STOP/FAULT：停止 HRTIM 输出，四管全关。

HRTIM 的 `SetSource = TIMPERIOD`、`ResetSource = TIMCMP1` 是这段代码的前提；
若你的 CubeMX 配置不同，改 `hrtim_init()` 里的输出设置。

## 构建

需要 `arm-none-eabi-gcc` 与 STM32CubeF3（HAL + CMSIS）：

```bash
cd firmware
make arm CUBEF3=/path/to/STM32CubeF3
```

产物在 `build/arm/*.o`。链接脚本、启动文件、`system_stm32f3xx.c` 与
`stm32f3xx_hal_msp.c` 由你的板级工程提供（CubeMX 生成即可），
本目录只提供应用层与端口。

## 上板顺序

1. 不接功率级，只上 3.3 V：确认 LED 翻转、CAN 能收到 BMS 帧（`DC_STATE_READY`）。
2. 接 48 V 源、电子负载，先跑 bench：上电 1 s 无 CAN 时板子自动按
   60→24→12→42→60 V（每段 30 ms）循环，用示波器看门极与 Vout。
3. 接 BMS（或 CAN 分析仪发 `DC_CMD`），确认状态帧 `DC_STS` 与 500 ms 超时停机。
4. 最后接电池与功率级。

## 失效安全

`app_tick()` 只在 `alive` 计数**变化**时刷新时间戳；500 ms 不变即：
`state=FAULT`、`fault=HB_LOST`、`board_pwm_apply(0,0)` 关断四管。
BMS 主动发 `mode=0` 或 `vref=0` 也走同一条关断路径。
