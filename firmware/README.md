# 上板固件（C）

与 `simulink/fcn` 同一套控制律的可移植 C 实现：Vref 自动选模式、PI + 前馈 +
软启动 + 有源阻尼 + 限流；两级版本还包含 **12 V 中间母线 + 二级同步 Buck**
（`vref_split.c` / `buck_ctrl.c` / `bypass_ctrl.c`），以及 CAN 命令帧解码、
500 ms 心跳失效安全、状态帧回送。分成两层，只有 port 依赖硬件：

```
core/fsbb_ctrl.c     Vref -> 模式 + 占空比（Supervisor.m 的 C 孪生）
core/buck_ctrl.c     二级 Buck：前馈 + PI + 电感电流阻尼 + 3 A 滞环限流（BuckCtrl.m 的 C 孪生）
core/vref_split.c    Vref -> V1/V2 分配与回差（VrefSplit.m）
core/bypass_ctrl.c   旁路继电器状态机（BypassGate.m）
core/can_protocol.c  DC_CMD / DC_STS 编解码 + CRC-8/SAE-J1850
core/app.c           CAN 命令 -> 两级控制核心 -> 占空比/继电器；500 ms 看门狗
port/board.h         板级接口（ADC/PWM/CAN/时间）
port/host/           主机仿真：100 ns 开关级对象 + 虚拟 CAN
port/stm32f334/      HRTIM + ADC + bxCAN 参考实现
test/host_main.c     单级：协议自检 + 闭环 + 失效安全 + bench 自测
test/cascade_main.c  两级：单元 + 闭环 + 自动切换 + 旁路 + Buck OCP 自测
```

## 主机仿真（可重复验证）

Linux / CI：

```bash
cd firmware
make test
```

Windows（MinGW + `mingw32-make`，gcc 所在目录需在 `PATH` 中，cc1 依赖同目录 DLL）：

```bash
export PATH="/d/dsy/Clion/CLion 2025.1/bin/mingw/bin:$PATH"
cd firmware && mingw32-make test
```

`make test` 跑两套测试：

- `build/fsbb_host`（单级）：CRC/帧向量、虚拟 BMS -> 开关级对象闭环、500 ms
  心跳失效安全、bench 序列。
- `build/fsbb_cascade_test`（两级）：Vref 分配与回差、旁路状态机、Buck 启动/OCP、
  **CAN 闭环 12→9→6→5→3.5→10 V**（走相同的 `app_step_all()` 与虚拟 CAN），
  以及 60/24/12/5/3.3/42/60 V bench。全部通过时打印 `ALL PASS (0 failures)`。

最近一次本机实测（Windows gcc 13.1，`make test` 退出码 0）：

```
单级闭环：
 60 -> 59.603 V (-0.66%)   ripple 0.4375 V   (含上电过程)
 24 -> 23.998 V (-0.01%)   ripple 0.0251 V
 12 -> 12.000 V (-0.00%)   ripple 0.0133 V
 42 -> 42.017 V (+0.04%)   ripple 0.2871 V
 60 -> 60.002 V (+0.00%)   ripple 0.0570 V
 fail-safe: 最后一条命令 t=120 ms, t=621 ms 进入 FAULT, Vout=0

两级闭环（3.3 Ω 负载）：
 Vref 12.0 -> V2 12.172 V (直接/旁路闭合)
       9.0 -> V2  8.997 V (直接)
       6.0 -> V2  5.999 V (直接)
       5.0 -> V2  5.000 V (V1=12.003 V, 二级 Buck)
       3.5 -> V2  3.500 V (V1=12.002 V, 二级 Buck)
      10.0 -> V2 10.003 V (直接)
整段 V2 峰值 5.006 V，iL2 峰值 1.485 A
bench 3.3 V -> V2 3.300 V, V1 ~ 12 V
ALL PASS (0 failures)
```

主机的开关对象与 Simulink 同拓扑（单级 220 µH / 100 µF / 60 Ω；两级 C1/C2
330 µF、L2 22 µH、Rload 3.3 Ω、输出分流 10 mΩ；150 kHz / 200 ns 死区，
100 ns 步长），控制以相同步长运行，与 `fsbb_cascade_sw.slx` 对应。上板后实际
开关频率/死区由 HRTIM 配置决定。

## 上板

见 [`port/stm32f334/README.md`](port/stm32f334/README.md)：时钟树、引脚、HRTIM
输出配置、两级功率级、ADC 采样与上板顺序。板子烧录后有两种运行方式：

- **接 BMS**：正常接收 `DC_CMD`，回送 `DC_STS`；500 ms 无 alive 变化即关断
  两级所有门极并打开旁路。
- **bench 模式**：上电 1 s 内没有收到有效命令时，板子自己按
  60→24→12→5→3.3→42→60 V（每段 30 ms）循环，等价于 `probe_steps` 的两级版，
  用于脱机演示与示波器检查；收到第一条真实命令后自动退出。

## 移植到其他 MCU

实现 `port/board.h` 的板级函数，`core/` 一行不用改：

| 函数 | 作用 |
|---|---|
| `board_init` | 时钟、GPIO、ADC、PWM、CAN 初始化 |
| `board_now_ms` | 毫秒时基（看门狗用） |
| `board_measure` | 旧接口：读 Vin / Vout / iL1（SI 单位） |
| `board_measure_all` | 新接口：读 Vin / V1 / V2 / iL1 / iL2 / iout |
| `board_pwm_apply` | 按 mode+duty 更新第一级四路门极（mode 0 全关） |
| `board_pwm_apply2` | 按 mode+duty 更新二级 Buck 互补门极（0/2 全关） |
| `board_bypass_set` | 驱动输出旁路继电器 |
| `board_can_recv` / `board_can_send` | CAN 收发 |
| `board_log` | 可选调试输出 |

换 MCU 时 PWM 部分可以用软件生成门极（参考 `fsbb_gates()` / `GateGenBuck.m`），
只要保证互补与死区。
