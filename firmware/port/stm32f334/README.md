# STM32F334 端口

这是 `firmware/core` 的板级实现：HRTIM 生成第一级 FSBB 四路门极 + 第二级 Buck
两路门极，ADC 采样母线/两级电压与三路电流，bxCAN 收发 BMS 命令帧，20 kHz 控制
中断调用完整的 `app_step_all()`（两级控制、旁路继电器）。

> **状态**：参考实现，仓库内没有 ARM 工具链和 STM32CubeF3，因此
> **STM32 端口本身未在本机编译、未上板验证**；已在本机编译并跑通的是
> `firmware/core` + 主机开关级仿真（`firmware/README.md` 的 `make test`）。
> 上功率级前务必先低压、限流、示波器确认门极时序、死区与旁路互锁。

## 硬件假设

| 项 | 取值 |
|---|---|
| MCU | STM32F334C8/K8（Cortex-M4F，64 MHz） |
| 系统时钟 | HSI/2 × 16 = 64 MHz（`clock_init`） |
| HRTIM | PLL × 32（DLL），150 kHz，死区 200 ns |
| 第一级门极 | TA1/TA2 = A 桥高/低（PA8/PA9），TB1/TB2 = B 桥高/低（PA10/PA11） |
| 第二级门极 | TC1/TC2 = Buck 高/低（PB12/PB13，AF13），与第一级同频同相 |
| 旁路继电器 | PB6 推挽输出，高电平闭合（`BYPASS_RELAY_PIN`） |
| ADC | VIN=PA0/CH1，VOUT(V1)=PA1/CH2，IL1=PA2/CH3，V2=PA3/CH4，iL2=PB0/CH11，iout=PB1/CH12；6 通道 DMA 循环 |
| CAN | PB8/PB9，500 kbit/s，只听 `0x18FF0020` |
| 控制频率 | 20 kHz（TIM6），`app_set_control_period(50e-6)` |

分压/采样系数在 `board_pins.h`，按实际电阻与 shunt 改：
V2 默认 47k/12k（0.00395 V/LSB），iL2/iout 默认 10 mΩ × 100 增益、1.65 V 偏置
（0.00806 A/LSB，零点是 raw 2048）。**V2 采样不要超过 3.3 V 量程**；旁路闭合时
V2 节点等于 V1，设计上只允许 ≤12.5 V 闭合。

### 与 Simulink 的差异

仿真里门极由 MATLAB Function 在 100 ns 网格上"算"出来；板上由 HRTIM 硬件产生，
软件只写比较值：

- 第一级 BUCK：A 桥互补 PWM（`CMP1 = d·PER`），B 桥高边常通。
- 第一级 BOOST：A 桥高边常通，B 桥互补 PWM（`CMP1 = (1−d)·PER`）。
- 第一级 MIX：两桥都互补（`d` 与 `1−d`）。
- 第二级 Buck：TC1/TC2 互补 PWM，比较值 `d2·PER`；`buck_ctrl` 置 OFF/OCP 时
  停 TC 输出。
- 旁路：`bypass_ctrl` 输出经 PB6 驱动继电器；进入二级模式或用高压直出前，
  软件要求 V1 落到 Vref+0.5 V 以下才闭合（`BypassGate.m` 逻辑）。
- STOP/FAULT：停第一级 A/B、第二级 C 全部输出，打开旁路，led 继续翻转。

HRTIM 的 `SetSource = TIMPERIOD`、`ResetSource = TIMCMP1` 是这段代码的前提；
若你的 CubeMX 配置不同，改 `hrtim_init()` 里的输出设置。`board_init()` 一开始
只启动计数器、**不启动任何门极输出**，等控制循环写入第一个有效 mode 后才启动。

## 控制中断做的事（`main.c`）

1. `board_measure_all(&m)`：从 DMA 数组换算 Vin/V1/V2/iL1/iL2/iout；
2. 填 `app_input_t`，调用 `app_step_all()`：Vref 分配、第一级/第二级控制、旁路状态；
3. `board_pwm_apply(out.mode1, out.duty1)`、`board_pwm_apply2(out.mode2, out.duty2)`、
   `board_bypass_set(out.bypass)`。

注意：当前 ISR 里是浮点控制 + 双精度三角函数，20 kHz（50 µs）下 Cortex-M4F
（带 FPU）预算是紧的；首次上板建议先降低控制频率（改 `app_set_control_period` 和
TIM6 周期）或改用单精度，并用示波器确认 ISR 耗时与 ADC 采样时刻。

## 构建

主机自测（本机验证过）：

```bash
cd firmware
make test                 # Linux / CI
# Windows MinGW：先把 gcc 所在 bin 放进 PATH，再 mingw32-make test
```

STM32 交叉编译需要 `arm-none-eabi-gcc` 与 STM32CubeF3（HAL + CMSIS）：

```bash
cd firmware
make arm CUBEF3=/path/to/STM32CubeF3
```

产物在 `build/arm/*.o`。链接脚本、启动文件、`system_stm32f3xx.c` 与
`stm32f3xx_hal_msp.c` 由你的板级工程提供（CubeMX 生成即可），本目录只提供
应用层与端口。`arm` 目标只编译，不在本机链接/烧录。

## 上板顺序

1. **不接功率级**，只上 3.3 V：确认 LED 翻转、CAN 能收到 BMS 帧（`DC_STATE_READY`），
   用调试器看 `adc_raw[]` 与 `board_measure_all()` 换算值。
2. 接 48 V 源（限流）、不接负载，先跑开环/bench：上电 1 s 无 CAN 时板子自动按
   60→24→12→5→3.3→42→60 V（每段 30 ms）循环，用示波器看 TA/TB/TC 门极、死区与 V1/V2。
3. 接电子负载（3.3 Ω 或 1 A 电子负载），确认 12→5→3.3 V 自动切到二级 Buck、
   旁路断开；再验证 10 V/9 V 直出和旁路闭合条件（V1≤Vref+0.5 V）。
4. 接 BMS（或 CAN 分析仪发 `DC_CMD`），确认状态帧 `DC_STS` 与 500 ms 超时停机、
   短路时 Buck OCP（>3 A 关双管，<2 A 恢复）及 Σ 保护逻辑。
5. 最后接电池与完整功率级。

## 失效安全

`app_tick()` 只在 `alive` 计数**变化**时刷新时间戳；500 ms 不变即：
`state=FAULT`、`fault=HB_LOST`，`app_step_all()` 下一拍返回 `mode1=STOP`、
`mode2=OFF`、`bypass=0`，即关断两级全部门极并打开旁路。
BMS 主动发 `mode=0` 或 `vref=0` 也走同一条关断路径。

## 未验证项（务必知晓）

- 没有 ARM 交叉编译/链接/烧录记录；PB12/PB13、PB6 等引脚是否与你的板子冲突需核对。
- 采样系数是示例值，必须按实际分压电阻、shunt 与运放增益校准。
- 中断预算、ADC 与 PWM 同步、继电器机械动作时间与旁路互锁需示波器实测；
  建议旁路继电器保留硬件互锁/限流，不要只依赖软件。
