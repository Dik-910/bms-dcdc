# 上板固件（C）

与 Simulink 模型**同一套控制律**的可移植 C 实现：Vref 自动选模式、PI + 前馈 +
软启动 + 有源阻尼 + 限流，CAN 命令帧解码、500 ms 心跳失效安全、状态帧回送。
分成三层，只有最底层依赖硬件：

```
core/fsbb_ctrl.c     Vref -> 模式 + 占空比（Supervisor.m 的 C 孪生）
core/can_protocol.c  DC_CMD / DC_STS 编解码 + CRC-8/SAE-J1850
core/app.c           CAN 命令 -> 控制核心 -> 占空比；500 ms 看门狗
port/board.h         板级接口（ADC/PWM/CAN/时间）
port/host/           主机仿真：100 ns 开关级对象 + 虚拟 CAN
port/stm32f334/      HRTIM + ADC + bxCAN 参考实现
test/host_main.c     协议自检 + 闭环 + 失效安全 + bench 自测
```

## 主机仿真（可重复验证）

```bash
cd firmware
make run
```

输出（本机 gcc 13.1 实测）：

```
CAN codec: CRC check 0x4B, frame vector 25 03 E8 07 D0 78 02 96 OK

closed loop, virtual BMS -> switching plant
 seg  Vref  mean     err%   ripple   mode
  1     60   59.571   -0.71  0.6320
  2     24   24.003    0.01  0.0540
  3     12   11.999   -0.01  0.0183
  4     42   41.997   -0.01  0.0232
  5     60   59.995   -0.01  0.0643

fail-safe: last command at t=120 ms, state -> FAULT at t=621 ms
final Vout 0.00 V, duty 0.000 (gates OFF)
```

主机的对象模型与 `FSBB.slx` 同拓扑（220 µH / 100 µF / 60 Ω / 150 kHz / 200 ns
死区，100 ns 步长），所以 12–60 V 的稳态与 Simulink 结果一致（误差 ≤0.01%，
纹波 18–64 mV，与 Simulink 的 27–51 mV 同量级；第一段 60 V 含上电过程，
30 ms 窗口内还有 0.7% 未收敛）。失效安全在最后一条命令后 500 ms（t=621 ms）
精确触发，Vout 归零。

## 上板

见 [`port/stm32f334/README.md`](port/stm32f334/README.md)：时钟树、引脚、HRTIM
输出配置、上板顺序。板子烧录后有两种运行方式：

- **接 BMS**：正常接收 `DC_CMD`，回送 `DC_STS`；500 ms 无 alive 变化即关断。
- **bench 模式**：上电 1 s 内没有收到有效命令时，板子自己按
  60→24→12→42→60 V（每段 30 ms）循环，等价于 `probe_steps`，用于脱机演示与
  示波器检查；收到第一条真实命令后自动退出。

## 移植到其他 MCU

只需实现 `port/board.h` 的 7 个函数，`core/` 一行不用改：

| 函数 | 作用 |
|---|---|
| `board_init` | 时钟、GPIO、ADC、PWM、CAN 初始化 |
| `board_now_ms` | 毫秒时基（看门狗用） |
| `board_measure` | 读 Vin / Vout / iL（SI 单位） |
| `board_pwm_apply` | 按 mode+duty 更新四路门极 |
| `board_can_recv` / `board_can_send` | CAN 收发 |
| `board_log` | 可选调试输出 |

换 MCU 时 PWM 部分可以用软件生成门极（参考 `fsbb_gates()`），只要保证互补与死区。
