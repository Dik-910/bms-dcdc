# 48 V 储能系统：BMS 与双向四开关 Buck-Boost 协同控制

[![CI](https://github.com/Dik-910/bms-dcdc/actions/workflows/ci.yml/badge.svg)](https://github.com/Dik-910/bms-dcdc/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/Dik-910/bms-dcdc?display_name=tag)](https://github.com/Dik-910/bms-dcdc/releases)

一个把 **BMS 电池管理** 与 **双向四开关 Buck-Boost（FSBB）** 接成完整系统的工程仓库：
BMS 通过 CAN 下发电压/电流包络，DC-DC 在 12–60 V 全范围自动选择 Buck / Boost / 混合模式，
用一套可移植到固件的控制律完成闭环，并在 BMS 失效时安全停机。

仓库包含三个层次、可独立验证的实现：

| 层次 | 内容 | 验证方式 |
|---|---|---|
| 协议 | 8 字节命令帧（29 位扩展 ID、CRC-8、alive 计数） | MATLAB 出帧与 Python 基准实现逐字节比对，10/10 通过 |
| 系统级 | 平均值模型联合仿真：电池 SOC、BMS 限流、CAN 收发、DC-DC 闭环 | 四个场景（放电/充电/心跳丢失/动态母线）实际仿真 |
| 开关级 | 在 `FSBB.slx` 上以代码实现 PI + PWM，Vref 自动切换 | 12–60 V 稳态、Vref 阶梯、开关频率/死区/电感电流实测 |

控制律另有等价的 C 实现（`simulink/csrc/fsbb_ctrl.c`），可在主机编译运行，用来证明算法不依赖 Simulink。

---

## 系统架构

```
┌──────────────┐    CAN 2.0B, 100 ms      ┌─────────────────────────┐
│   BMS 节点   │ ──────────────────────▶ │   DC-DC 控制器（目标）   │
│ 电池采样/SOC │  0x18FF0020              │  模式选择 + PI + PWM     │
│ 保护/限流    │ ◀────────────────────── │  四开关半桥驱动          │
└──────────────┘   状态帧 0x18FF1020      └───────────┬─────────────┘
                                                      │
                                           ┌──────────▼───────────┐
                                           │ 四开关 Buck-Boost    │
                                           │ 48 V 侧 ↔ 3.3–60 V 侧│
                                           └──────────────────────┘
```

- **BMS 只给包络**：允许充电/放电电流、目标母线电压、保护位。具体用 Buck 还是 Boost、
  PI 参数、占空比全部由 DC-DC 侧自主决定——这是本项目的核心分工。
- 目标母线电压由 BMS 写入命令帧 `b5`（0.5 V/LSB），DC-DC 按该值自动切换模式与增益。

---

## 仓库结构

```
bms-dcdc/
├── bms-node/                        BMS 从控节点固件（独立仓库，.gitignore）
├── docs/
│   ├── can_protocol.md              BMS ↔ DC-DC 应用层协议规范
│   ├── bms_dcdc.dbc                 CAN 数据库文件（DBC），描述两条报文
│   ├── 调参指南.md                   参数位置、PI/PWM 整定与模式切换说明
│   └── 仿真验证报告_开关级级联.docx   开关级/级联仿真验证报告
├── tools/
│   ├── can_codec.py                 协议编解码基准实现
│   ├── check_protocol.py            跨语言逐字节核对
│   ├── bms_sim.py                   BMS 侧 CAN 模拟器（发 DC_CMD，收并解码 DC_STS）
│   └── fsbb_ctrl_test.c             C 版控制律的主机测试
├── simulink/
│   ├── bms_dcdc_joint.slx           系统级联合仿真模型（脚本生成）
│   ├── build_joint_model.m          程序化建模，改参数重跑即可重建
│   ├── run_joint_model.m            五场景仿真、出图、导 CSV
│   ├── verify_protocol.m            产出固定工况的命令帧供 Python 核对
│   ├── fsbb_vref_auto.slx           开关级模型：FSBB.slx + 代码 PI/PWM
│   ├── build_fsbb_auto.m            首次生成；模型已存在时自动转为 patch
│   ├── patch_fsbb_auto.m            只更新两个 MATLAB Function 的代码，不动布局
│   ├── probe_steps.m                Vref 阶梯 60→24→12→42→60 V
│   ├── probe_vrefs.m                稳态扫描 60/42/24/12 V
│   ├── validate_fsbb_auto.m         Buck/Boost 两点：误差、纹波、fsw、死区、iL
│   ├── probe_boundary.m             44–52 V 模式边界扫描
│   ├── fsbb_cascade_sw.slx          开关级级联：FSBB + 二级同步 Buck（已手工排版）
│   ├── fsbb_casc_step.slx           级联实验变体：Vref 多段阶跃（脚本生成）
│   ├── fsbb_casc_load.slx           级联实验变体：负载跳变（脚本生成）
│   ├── build_cascade_sw.m           生成级联/实验变体（默认不覆盖手工模型）
│   ├── sync_model_code.m            fcn/*.m → 现有模型 MATLAB Function（不动布局）
│   ├── probe_casc_sw.m              60/24/12/5/3.3 V 五点验证 + 带标注波形
│   ├── probe_vhigh.m                6–11 V 直出纹波验证
│   ├── probe_casc_vstep.m           12→9→6→5→3.3→10 V 自动切换
│   ├── measure_steady.m             40 ms 稳态测量（最后 3 ms 取窗）
│   ├── sweep_damp.m                 阻尼系数/滤波截止频率扫描
│   ├── fcn/
│   │   ├── VrefSplit.m              6.5/5.5 V 滞环：6 V 以上直出，5.5 V 以下走二级
│   │   ├── BypassGate.m             直出旁路状态机（>12.5 V/级联时打开，防负载突卸）
│   │   ├── Supervisor.m             Vref → 模式 + 占空比（电压环，Kdamp=0.05）
│   │   ├── GateGenFSBB.m            占空比 → 四路门极（含死区）
│   │   ├── BuckCtrl.m               二级 Buck：前馈 + PI + 电感电流阻尼
│   │   └── GateGenBuck.m            二级 Buck 互补门极（含死区）
│   ├── csrc/
│   │   ├── fsbb_ctrl.c/.h           同一控制律的 C 实现
│   └── out/                         仿真波形 PNG 与 CSV
├── firmware/                        上板 C 固件（与仿真同一套控制律，含两级版本）
│   ├── core/                        fsbb_ctrl / buck_ctrl / vref_split / bypass_ctrl / app
│   ├── port/host/                   100 ns 开关级对象 + 虚拟 CAN（单级与两级）
│   ├── port/stm32f334/              HRTIM + ADC + bxCAN 参考实现（两级）
│   └── test/                        host_main.c（单级）+ cascade_main.c（两级）

```

`refs/`（参考工程）与 `bms-node/` 为本地参考资料，不随仓库分发。

---

## 快速开始

环境：MATLAB R2024b + Simulink（本机 `D:/MATLAB/bin/matlab.exe`）、Python 3、
可选 MinGW gcc（编译 C 测试）。

### 1. 系统级联合仿真

```matlab
cd simulink
run_joint_model      % 建模 + 跑 A/B/C/D/E 五场景 + 出图 + 导 CSV
```

产物：`out/A_discharge.csv`、`B_charge.csv`、`C_hb_loss.csv`、`D_vref_step.csv` 及同名 PNG。

### 2. 协议一致性

```matlab
cd simulink
verify_protocol                      % 生成 out/frames.txt
```

```bash
python tools/check_protocol.py simulink/out/frames.txt
# 通过 10，失败 0
```

### 3. 开关级模型（Vref 自动切换）

```matlab
cd simulink
build_fsbb_auto      % 首次：从 FSBB.slx 生成 fsbb_vref_auto.slx
                     % 之后：自动调用 patch_fsbb_auto，只更新代码
probe_steps          % Vref 阶梯，出 out/fsbb_vref_steps.png/.csv
validate_fsbb_auto   % Buck 12 V / Boost 60 V 两点指标
probe_boundary       % 44–52 V 模式边界
```

**修改目标电压**：打开 `fsbb_vref_auto.slx`，双击 `vref` 常数块，把 `Value` 改成
12–60 V 之间的值，点 Run。脚本会自动 `set_param` 改这个块；`probe_steps` 为跑阶梯
会临时复制副本并把 `vref` 换成 `From Workspace`，不修改模型文件。

### 3.1 开关级级联（12 V 中间母线 + 二次 Buck，3.3/5 V）

```matlab
cd simulink
build_cascade_sw     % 从 fsbb_vref_auto.slx 生成 fsbb_cascade_sw.slx
probe_casc_sw        % 60/24/12/5/3.3 V 五点，出 out/casc_sw_*.png + csv
```

模型里同样只有一个 `vref` 常数块：**>6.5 V 第一级直出**（Bypass 闭合），**<5.5 V 第一级稳压
12 V + 二级 Buck 接管**（回差 5.5/6.5 V），无需改任何开关。9–11 V 不再经过 12 V 中间母线
（否则二级 Buck 占空比 0.75–0.92，没有调节余量），改为 FSBB 直出；Kdamp 降到 0.05 后
10 V 纹波 8 mV。波形逐图说明见 `docs/仿真验证报告_开关级级联.docx`；每个参数在哪、怎么调见
`docs/调参指南.md`。

**看清模型的三个位置**（模型已整理成三块，打开后从左到右读）：

- 左边 `vref` 常数块：目标电压，12–60 V；
- 中间 `Scope_V1V2`：蓝色 **V1 = 第一级输出（中间母线）**，红色 **V2 = 负载端
  （3.3/5 V）**。改 Vref=3.3 时看到 V1 是 12 V 属正常——12 V 是设计好的中间母线，
  3.3 V 在 V2（红线）和 `Disp_V2` 里；
- 右边 `Disp_V2`：V2 的实时数值。

补充实验（出图在 `simulink/out/`）：

```matlab
probe_vhigh      % 6–11 V 直出：10 V 输出 10.00 V、纹波 8 mV
probe_casc_vstep % Vref 12→9→6→5→3.3→10 V 自动切换，无 12 V 过冲
probe_ocp        % 短路 0.33 Ω：iL2 峰值 3.56 A（保护 3.0 A），V2 跌到 0.91 V
probe_load2      % 负载 1 A→2 A：V2 跌落 83 mV，0.68 ms 恢复（电流前馈 + 1.5 A 软限幅）
probe_bigstep    % 60 V→3.3 V 大信号：V1 瞬时最低 6.56 V，V2 峰值 3.47 V
```

两个开关级模型的分工：

- `fsbb_vref_auto.slx`：**单级** FSBB（12–60 V），验证四开关拓扑与代码 PI/PWM；
- `fsbb_cascade_sw.slx`：在单级基础上加**二级同步 Buck**（3.3/5 V）与直出旁路。
  已手工排版，**默认不要重建**；改 `fcn/*.m` 后用 `sync_model_code` 同步代码。

动态切换验证：`probe_casc_vstep`（12 → 9 → 6 → 5 → 3.3 → 10 V，出 `out/casc_sw_vstep.png`）。

### 4. 上板固件自测（主机）

```bash
cd firmware
make test         # 单级 + 两级：CRC/帧向量、闭环 Vref 阶梯、500 ms 心跳失效、
                  # 自动切换/旁路/Buck OCP、两级 CAN 闭环（全部 PASS）
make arm CUBEF3=/path/to/STM32CubeF3   # 交叉编译到 STM32F334（需 ARM 工具链）
```

`firmware/core` 与 Simulink 是同一套控制律（两级版本包含 `BuckCtrl.m` 对应的
`buck_ctrl.c`、`VrefSplit.m` 对应的 `vref_split.c`、`BypassGate.m` 对应的
`bypass_ctrl.c`），`firmware/port/host` 用同拓扑的 100 ns 开关级对象跑闭环，
用于在不上板的情况下核对固件行为。Windows 下 gcc 所在目录需加入 `PATH`，并用
`mingw32-make test`。上板说明见 `firmware/port/stm32f334/README.md`（STM32 端口
未上板验证；采样系数、引脚和 ISR 预算需按实际板子核对）。

### 5. C 控制律自测

```bash
export PATH="/d/dsy/Clion/CLion 2025.1/bin/mingw/bin:$PATH"
gcc -O2 -std=c99 -Wall -o tools/fsbb_ctrl_test.exe \
    simulink/csrc/fsbb_ctrl.c tools/fsbb_ctrl_test.c -Isimulink/csrc
./tools/fsbb_ctrl_test
```

输出 Vref 阶梯响应与门极真值表，用于检查控制律可移植性与门极无直通。

---

## 联调：三层

仓库里现在有两条链路，能力完全不同：

| 层 | 谁和谁说话 | 怎么跑 | 现在有没有 |
|---|---|---|---|
| L1 信号级 | `BMSCore` ↔ `PowerStage/Ctrl`（Simulink 内部直连） | `run_joint_model` | 有 |
| L2 帧级 | BMS 打包 ↔ DCDC 解包（同一台电脑，字节流） | `run_joint_model`（`CanLink/CanSts/CanRxSts`） | 有：100 ms 帧周期 + 一帧延迟 + alive 停走 500 ms 超时 |
| L3 总线级 | BMS 板/上位机 ↔ F334 板（真实 CAN） | `tools/bms_sim.py` + 板子 | 有模拟器，板子未上电 |

L1 是控制律验证，L2 防的是「缩放/字节序/CRC/看门狗」这类只有打包才暴露的错，
L3 才是真正的联调。**上位机不是 L1/L2 的必需品，L3 才需要。**

> 三个模型别混：`bms_dcdc_joint.slx` 是**系统级平均值模型**（功率级是
> `vout=vin·D/(1-D)`、`v2=d2·v1` 的数学关系，所以没有 MOSFET），用来跑 BMS/CAN
> 场景和秒级工作过程；带 MOSFET、PWM、死区的是两个**开关级模型**
> `fsbb_vref_auto.slx`（单级）和 `fsbb_cascade_sw.slx`（级联）。

### L2：不接硬件，在电脑上跑帧级闭环

联合仿真自身就是 L2：`bms_dcdc_joint` 里

- `BMSCore` 每 100 ms 把命令打包成一帧（alive 低 4 位、vref、限流、保护字、CRC-8），
- `CanLink` 按 100 ms 网格把帧搬上“总线”、再延迟一帧（≈100 ms），
- `CanRx` 解帧、按 alive 计数停走判断 500 ms 超时；超时即封锁 PWM、vref 清零，
- 反方向 `CanSts → CanRxSts` 走同一条规则，把 vbus/ibus/duty/state/fault 回给 BMS。

这样场景 C（BMS 卡死）验的是真实的“计数不再加一 → 500 ms 后停机”，
而不是信号直连——旧模型每个基步重打包，alive 每步都跳，超时永远触发不了。

`tools/bms_sim.py` 是同一套协议的 Python 侧实现：

```bash
python tools/bms_sim.py --self-test                 # 编解码 + CRC 自检
python tools/bms_sim.py --interface virtual \
       --demo-peer --duration 5                     # 假 DCDC 回帧，整条链路跑通
```

`--demo-peer` 起一个同进程的假从机，只为验证编解码与 alive/看门狗；真实闭环要接 L3。

### L3：接 USB-CAN 或 vcan

```bash
pip install python-can
# Windows + PCAN
python tools/bms_sim.py --interface pcan --channel PCAN_USBBUS1 --duration 30
# Linux vcan0（无硬件也能端到端）
python tools/bms_sim.py --interface socketcan --channel vcan0 --profile 60:1,24:1,12:1,42:1,60:1
```

收到的 `DC_STS` 会解码成 `state/vbus/ibus/duty/fault`，`age` 超过 500 ms 会标
`TIMEOUT`；`--csv` 可落盘。`docs/bms_dcdc.dbc` 可以直接被
[can-studio](https://github.com/Dik-910/can-studio) 的报文监视页载入，
总线上的 `0x18FF0020`/`0x18FF0010` 就会显示成物理量而不是十六进制。

can-studio 本身是 UDS 诊断上位机（`link.py` 只有 SocketCAN + 假链路），
它的「报文监视」页可提供**总线观测**能力；但它没有「周期发 DC_CMD」
的应用层，所以 BMS 模拟放在本仓库的 `tools/bms_sim.py`，两边用同一个 DBC。

---

## 控制设计

### 模式选择

以 48 V 输入为基准，按目标电压 `Vref` 选择模式，并带 3 V 回差防止边界抖动：

| 条件 | 模式 | 行为 |
|---|---|---|
| `Vref < Vin − 3` | BUCK (1) | A 桥 PWM，B 桥高边常通 |
| `Vref > Vin + 3` | BOOST (2) | A 桥高边常通，B 桥 PWM |
| 其余 | MIX (3) | 两桥互补 PWM，占空比 0.5 |
| `Vref ≤ 1` | STOP (0) | 封锁门极、清积分 |

上电/大阶跃时先以 Buck 建立母线，`Vout < Vin − 4` 时不允许进 Boost，
避免把 48 V 源直接跨接在 LC 上。

### 低电压目标：12 V 中间总线 + 二次降压

四开关在 48 V 输入、3.3 V 输出时，所需占空比只有 6–10%；150 kHz 下 200 ns
死区就占掉导通时间的 10% 以上，纹波和静态误差都被死区/最小脉宽吞掉。
开关级模型里单级直出实测（`probe_lowv`，1e-7 步长、3.3 Ω 负载）：

| 目标 | 实测 | 误差 | 占空比 | 导通时间 |
|---|---|---|---|---|
| 12 V | 12.235 V | +2.0% | 0.249 | 1.7 µs |
| 5 V | 5.018 V | +0.4% | 0.102 | 600 ns |
| 3.3 V | 3.643 V | **+10.4%** | 0.060 | 400 ns |

所以 5 V / 3.3 V 不硬让 FSBB 直出，而是切级联；但 6–11 V 仍由 FSBB 直出：

- Vref > 6.5 V：FSBB 直出，二级 Buck 关断（en=0）；
- Vref < 5.5 V（1 V 滞环 5.5/6.5 V）：FSBB 只稳压 **12 V 中间总线**，二级同步 Buck
  再把 12 V 降到 5/3.3 V，负载 3.3 Ω。
- 9–11 V 若走 12 V 母线，d2=0.75–0.92，失去调节/限流余量，因此不采用；
  `Kdamp=0.05` 时 FSBB 直出 10 V 纹波 8 mV、误差 0。

平均值模型里二级 Buck 就是静态增益 `v2 = d2·v1`，控制器直接前馈
`d2 = vref2 / max(v1, 0.5)`、限幅 [0.02, 0.95]，不再套 PI（这里没有延迟可补偿，
PI 反会引入跨速率振荡）。取 12 V 中间级是因为次级输入从 48 V 降到 12 V 后，
d2 从 7% 抬到 28–42%，死区占比降到 1–2%，且 12 V 仍在 FSBB 的 BUCK 区。
工程上就是常见的两级/级联降压：宽输入先降到中间总线，再低压差出小电压
（TI SLYT765、ADI RAQ-149 都是这个思路）。

注意：平均模型里 `v2 = d2·v1` 精确成立，所以前馈就够；真实二级 Buck 需要
自己的电压环（12 V 输入固定，PI 好设计），本模型只验证上层调度与功率分配。

### 电压环

```
d = d_ff + Kp·e + ∫Ki·e − Kdamp·ilf
d_ff = Vref/Vin          (Buck)
      = 1 − Vin/Vref     (Boost)
```

- **前馈** 给出工作点占空比，PI 只做小信号修正；Boost 区使用较小的 `KiB`（右半平面零点）。
- **软启动** 目标电压按 20 V/ms 上升，阶跃下降立即跟随，抑制 LC 冲击。
- **有源阻尼** `−Kdamp·ilf`：`ilf` 是电感电流经 40 kHz 一阶低通后的值。
  输出 LC 在 1.07 kHz 处 Q≈40，纯电压 PI 会留下持续极限环；引入电流阻尼后
  稳态纹波从 V 级降到 30–50 mV。
- **限流**：`iL > 8 A` 时按比例回退占空比并回退积分。
- 调节器固定 1 µs 步长，与 100 ns 求解步长解耦。

### 门极映射与死区

| 开关 | 作用 | 占空比 |
|---|---|---|
| S1 | A 桥高边 | `D` |
| S2 | A 桥低边 | `1 − D` |
| S3 | B 桥高边 | `1 − D` |
| S4 | B 桥低边 | `D` |

`GateGenFSBB.m` 在 150 kHz 载波上生成四路信号，互补对之间插入 200 ns 死区
（受 100 ns 求解步长量化，实测约 400 ns）。`T = 6.7 µs` 取 100 ns 的整数倍，
保证开关边沿落在求解网格上。

### 主要参数

| 参数 | 值 |
|---|---|
| 输入 / 输出 | 48 V / 12–60 V |
| 开关频率 | 150 kHz |
| 电感 / 输出电容 | 220 µH / 100 µF |
| 仿真步长 | 100 ns |
| Kp / Ki / KiB | 5e-4 / 8 / 6 |
| Kdamp / iL 滤波截止 | 0.05 1/A / 40 kHz |
| 软启动斜率 | 20 V/ms |
| 电感电流限值 | 8 A |
| 模式回差 | 3 V |

---

## 验证结果

### 系统级联合仿真（平均值模型）

| 场景 | 输入 | 结果 |
|---|---|---|
| A 放电到欠压 | SOC 12%，200 W 恒阻 | 母线 60.0 V、D=0.315；SOC 15% 起降额至 ~54 V；SOC 10%（t≈330 s）停机 |
| B 充电到过充 | SOC 94%，母线侧 6 A | 母线 60.0 V、电池 −3.6 A；SOC 95%（t≈199 s）充电限流归零并停机 |
| C 心跳丢失 | BMS 在 60 s 卡死 | 60.6 s 判定超时（500 ms 门限），封锁 PWM，母线/电流归零 |
| D 动态母线 | Vref 60→24→12→42→60 V | 四段 RMS 误差 <0.2 V；模式 BOOST→BUCK→BUCK→MIX→BOOST 自动切换 |
| E 级联降压 | Vref 60→24→12→5→3.5 V（各 10 s） | 前三段同 D；≤12 V 后 FSBB 稳 12.00 V 中间总线，二级 Buck 出 5.07/3.51 V，d2=0.42/0.29 |

场景 A 可手算核对：`D = 1 − 41.1/60 = 0.315`，负载 3.33 A，电池 4.88 A，与仿真一致。

### 开关级模型

稳态（40 ms 仿真，最后 3 ms 取窗）：

| Vref | 输出 | 误差 | 纹波 p-p | 模式 |
|---|---|---|---|---|
| 12 V | 11.997 V | 0.00% | 27 mV | BUCK |
| 24 V | 24.000 V | 0.00% | 38 mV | BUCK |
| 42 V | 42.002 V | 0.01% | 38 mV | BUCK |
| 60 V | 60.006 V | 0.01% | 51 mV | BOOST |

Vref 阶梯 60→24→12→42→60 V：各段误差 ≤0.01%，段内纹波 14–47 mV，
上电峰值 60.15 V，电感电流峰值 9.6 A。

模式边界扫描（`probe_boundary`，40 ms/点）：44 V BUCK、45–51 V MIX、52 V BOOST，
误差 ≤0.06%、纹波 26–131 mV、无模式抖动。`validate_fsbb_auto` 两点：Buck 12 V 输出 11.976 V（−0.20%）、Boost 60 V 59.959 V（−0.07%），
开关频率 149.25 kHz，死区约 400 ns。

级联开关级（`fsbb_cascade_sw.slx`，48 V 输入、150 kHz、40 ms）：

| Vref | V1 中间母线 | V1 纹波 | V2 负载 | V2 纹波 | d2 |
|---|---|---|---|---|---|
| 60 V | 60.01 V | 57 mV | —（直出，旁路开） | — | 0 |
| 24 V | 24.00 V | 13 mV | —（直出，旁路开） | — | 0 |
| 12 V | 12.00 V | 8 mV | 12.00 V | 7 mV | 0 |
| 11 V | 11.00 V | 6 mV | 11.00 V | 6 mV | 0 |
| 10 V | 10.00 V | 8 mV | 10.00 V | 8 mV | 0 |
| 9 V | 9.00 V | 7 mV | 9.00 V | 7 mV | 0 |
| 6 V | 6.00 V | 4 mV | 6.00 V | 4 mV | 0 |
| 5 V | 11.99 V | 63 mV | 5.00 V | 31 mV | 0.438 |
| 3.3 V | 11.99 V | 40 mV | 3.30 V | 19 mV | 0.282 |

单级直出 3.3 V 时为 3.643 V（+10.4%，占空比 0.06、导通 400 ns），因此 3.3/5 V 走
二级降压；6–11 V 仍直出（Kdamp=0.05）。动态/短路/负载/大信号结果见报告与 `docs/调参指南.md`。

### 协议

`tools/check_protocol.py` 读取 MATLAB 生成的 10 个工况（含 24/12 V BUCK、42 V MIX 的模式字节），
独立解码后重新编码，要求逐字节还原：**通过 10，失败 0**。

---

## 失效安全

CAN 接收采用 **alive 计数** 而不是“有没有收到帧”：

- 只看收帧：BMS 主任务卡死、发送中断仍在跑时，帧照常到达，超时永不触发。
- 看 alive 计数：主任务停走，计数冻结，500 ms 后必然触发封锁 PWM。

500 ms 的取法：命令帧 100 ms 周期，允许连丢 4 帧不误动，第 5 帧不来判死；
再短会在总线重载时误触发，再长电池已经过放。

---

## 已知限制

1. **上电冲击**：模型输出电容初始为 0，60 V 上电时有约 0.15 V 过冲和 9.6 A 电感电流尖峰
   （限流 8 A 来不及完全压制）。真实硬件需要预充电路径或更慢的软启动。
2. **模式回差区**：45–51 V 由 3 V 回差覆盖，`probe_boundary.m` 用于确认边界无抖动；
   该区间尚未纳入常规回归。
3. **损耗与效率**：开关级模型只含导通电阻 0.1 Ω 与死区，未建模开关损耗、磁芯损耗、
   温度与驱动延迟，效率数字不可直接引用。
4. **单向测试**：开关级模型目前只验证了源→负载方向；电池充电（功率反向）由平均值模型覆盖。
5. **死区量化**：200 ns 死区受 100 ns 步长量化，实测约 400 ns，高频下会略微降低增益。
6. **模型依赖**：`fsbb_vref_auto.slx` 由第三方 `FSBB.slx` 生成，后者不随仓库分发；
   克隆后需自备同名底座，否则只能用平均值模型。
7. **硬件未验证**：`firmware/` 的 STM32F334 端口是参考实现（两级 HRTIM/ADC/旁路
   已接入代码），但本机没有 ARM 工具链与 STM32CubeF3，**未交叉编译、未上板验证**；
   已验证的是主机 `make test`（单级 + 两级：同一套 core + 开关级对象 + 虚拟 CAN）。
   BMS 固件、真实 CAN 收发、HIL 仍未跑通，见路线图。
8. **两级实验边界**：开关级级联已覆盖稳态五点、短路/过流、负载跳变、60→3.3 V 大信号
   （`probe_casc_sw` / `probe_ocp` / `probe_load2` / `probe_bigstep`）；尚未覆盖第二级效率、
   同步整流管反向恢复，以及把二级 Buck 换成真实驱动芯片后的环路延迟。平均值联合模型里
   `v2=d2·v1` 仍是静态增益，只用于场景级验证。

---

## 路线图

- [ ] `bms-node` 侧 CAN 命令帧/状态帧固件联调
- [ ] 开关级模型补充充电方向与效率估算
- [ ] HIL（dSPACE/Speedgoat 或 STM32 + 功率级）闭环
- [ ] 预充电路径与软启动参数整定
- [ ] 峰值电流模式内环替换有源阻尼（参考 TI PMP23421）

---

## 版本发布

[Releases](https://github.com/Dik-910/bms-dcdc/releases) 页面的 `vX.Y.Z` 是本项目对外
发布的正式版本包；推送 `v*` 标签会触发 `.github/workflows/release.yml`，自动重新跑
固件主机测试并创建/更新 Release（附发布源码压缩包）。规则：

- 小修/文档：直接提交 `main`，不发版；
- 控制律、模型接口、固件行为有较大更新：先更新 `README`/`docs` 与测试结果，打新标签并推送：

```bash
git tag -a v0.6.0 -m "release: ..." && git push origin v0.6.0
```

- 每个版本建议在 Releases 里写明：改了什么、验证结果（`make test`、MATLAB 场景）、已知限制；
- 已存在的 `v*` 标签如需重发，先删掉远端标签再重新推（`release.yml` 会更新同名 Release）。

---

## 参考与致谢

- [TI SLYT765: Multimode control for a four-switch buck-boost converter](https://www.ti.com/cn/lit/an/slyt765/slyt765.pdf)
  —— Buck/Boost/Buck-Boost 三模式与边界平滑切换
- [TI PMP23421](https://www.ti.com.cn/tool/zh-cn/PMP23421) —— GaN 四开关、峰值电流模式
- [IEEE: Dual-Peak Current Control for Four-Switch Buck-Boost](https://xplorestaging.ieee.org/ielx8/8782709/10366862/10717453.pdf?arnumber=10717453)
- [TI US9088211](https://patentimages.storage.googleapis.com/dd/89/92/481971b47ccd46/US9088211.pdf) —— 电感充放电时间超限的过渡切换
- `gemesa/stm32-dc-dc`、`Anmol-G-K/bidirectional-dcdc-solar`、
  `mohammadrezwankhan/matlab-simulink-energy-lab` —— 建模与固件写法参考


