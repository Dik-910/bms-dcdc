# 48V 储能系统：BMS 与双向四开关 DC-DC 协同控制

把「BMS（大脑）」和「四开关 Buck-Boost（肌肉）」用一个 CAN 协议接成一个系统的工程目录。  
BMS 侧固件来自 Dik910`/bms-node`，DC-DC 侧的参考实现来自 `gemesa/stm32-dc-dc`  
与 ST 官方 HRTIM 例程，两边按同一份协议文档对话。

---

## 目录

```
bms-dcdc/
├── bms-node/                  BMS 从控节点固件（你的仓库，未改动）
├── docs/
│   ├── can_protocol.md        BMS ↔ DC-DC 应用层协议（三端共享的唯一真源）
│   └── HANDOVER.md            **交接文档**：现状、未完成项、下一步怎么做
├── tools/
│   ├── can_codec.py           协议编解码**基准实现**（Python）
│   └── check_protocol.py      跨语言核对：MATLAB 出的帧必须与 Python 逐字节一致
├── simulink/
│   ├── bms_dcdc_joint.slx     联合仿真模型（脚本生成，可重新构建）
│   ├── build_joint_model.m    程序化建模：改参数跑一次就重建
│   ├── run_joint_model.m      四个场景：跑仿真、出图、导 CSV、打印关键事件
│   ├── verify_protocol.m      用固定工况产出命令帧，供 Python 核对
│   ├── fsbb_vref_auto.slx     **开关级底座 + Vref 自动切换**（由 FSBB.slx 脚本生成）
│   ├── build_fsbb_auto.m      复制 FSBB.slx → 用代码块替换 PI/PWM（可重跑）
│   ├── probe_steps.m          Vref 阶梯 60→24→12→42→60 V：出图/CSV/指标
│   ├── probe_vrefs.m          稳态扫描 Vref ∈ {60,42,24,12} V
│   ├── validate_fsbb_auto.m   Buck/Boost 两点：误差/纹波/fsw/死区/iL 峰值
│   ├── fcn/                   代码化 PI 与 PWM：Supervisor.m / GateGenFSBB.m
│   ├── csrc/fsbb_ctrl.c       同一控制律的 C 实现（可编译成主机测试程序）
│   └── out/                   仿真结果（波形 PNG + CSV）
├── FSBB.slx                   **四开关开关级底座**（CSDN 来源；本机 R2024b 实测可打开）
├── FSBB_fixed.slx             修好块名的版本（见 HANDOVER §4）
│                              两个都是第三方来源，仅本地保留，不随仓库分发；
│                              fsbb_vref_auto.slx 是 build_fsbb_auto.m 从 FSBB.slx 复制生成的
└── refs/                      参考仓库（未纳入版本库，获取方式见下）
```

> **先读 [`docs/HANDOVER.md`](docs/HANDOVER.md)。** 它写清了哪些东西真能跑、哪些是半成品，
> 以及 `FSBB.slx` 为什么会把 MATLAB 打崩（根因是 18 个块名里含换行符）。

| 参考仓库                                            | 位置                                         | 用来做什么                                                                      |
| ----------------------------------------------- | ------------------------------------------ | -------------------------------------------------------------------------- |
| `Anmol-G-K/bidirectional-dcdc-solar`            | `refs/simulink/bidirectional-dcdc-solar`   | 四开关拓扑与 Buck/Boost/Mix 波形参照，含 `bidirection_buck_boost.slx`                  |
| `mohammadrezwankhan/matlab-simulink-energy-lab` | `refs/simulink/matlab-simulink-energy-lab` | 电池 RC 模型、SOC/EKF、变换器闭环的**脚本化建模**写法（本项目建模风格取自这里）                            |
| `gemesa/stm32-dc-dc`                            | `refs/firmware/stm32-dc-dc`                | F334 + HRTIM + PI 的 C 实现，控制律与 ADC/PWM 同步方式                                 |
| `STMicroelectronics/STM32CubeF3`                | `refs/firmware/STM32CubeF3`                | 只取了 `HRTIM_BuckBoost` 与 `HRTIM_BuckBoost_AN4449` 两个示例（整包 44MB，按需下载 40 个文件） |

> STM32CubeF3 整仓克隆在本机会因网络中断失败，`refs/` 里是用 GitHub trees API  
> 按目录精确抽取的两个示例，路径结构与官方一致。

### 参考仓库不随本仓库分发

`refs/` 和 `bms-node/` 都在 `.gitignore` 里——它们是第三方代码和你自己的另一个仓库，
不重复搬运。克隆本仓库后按下面取回：

```bash
mkdir -p refs/simulink refs/firmware

git clone --depth 1 https://github.com/Anmol-G-K/bidirectional-dcdc-solar.git \
    refs/simulink/bidirectional-dcdc-solar
git clone --depth 1 https://github.com/mohammadrezwankhan/matlab-simulink-energy-lab.git \
    refs/simulink/matlab-simulink-energy-lab
git clone --depth 1 https://github.com/gemesa/stm32-dc-dc.git \
    refs/firmware/stm32-dc-dc

# STM32CubeF3 整包约 44MB 且容易断流，只取两个 HRTIM 示例即可：
#   Projects/STM32F3348-Discovery/Examples/HRTIM/HRTIM_BuckBoost
#   Projects/STM32F3348-Discovery/Examples/HRTIM/HRTIM_BuckBoost_AN4449
# 可用 GitHub trees API 按目录抽取到 refs/firmware/STM32CubeF3

# 你自己的 BMS 固件（独立仓库）
git clone --depth 1 https://github.com/Dik-910/bms-node.git bms-node
```

`refs/` 里的内容只做阅读对照，本项目没有任何代码从这些仓库复制过来——
建模写法是参考 energy-lab 的**思路**（`new_system` + `add_block` 程序化建模型），代码是重写的。

---

## 已经跑通的东西

四个场景都是**实际仿真跑出来的**，波形在 `simulink/out/*.png`，原始数据在 `*.csv`。

| 场景      | 输入                | 结果                                                                                             |
| ------- | ----------------- | ---------------------------------------------------------------------------------------------- |
| A 放电到欠压 | SOC 12%，200W 恒阻负载 | 母线稳 60.0V、占空比 0.315；SOC 降到 15% 起降额，母线跌到 ~54V、占空比降到 ~0.22；**SOC 到 10%（t≈330s）停机，母线/电流/占空比同时归零** |
| B 充电到过充 | SOC 94%，母线侧注入 6A  | 母线稳 60.0V、电池 −3.6A 充电、占空比 0.263；**SOC 到 95%（t≈199s）充电限流归零并停机**                                 |
| C 心跳丢失  | BMS 在 60s 卡死      | 从机在 **60.6s** 判定命令超时（500ms 门限），自行封锁 PWM，母线/电流/占空比归零                                            |
| D 动态母线  | Vref 每 10s 一步：60→24→12→42→60V | 四段 Vbus 均方根误差 < 0.2V；模式 **BOOST→BUCK→BUCK→MIX→BOOST** 自动切换；Kp 随工作点在 0.0050/0.0098/0.0025 间调度 |

场景 A 的稳态数字可以手工验算，用来确认模型没跑偏：

```
母线目标 60V，电池 41.1V（12% SOC）
占空比  D = 1 - 41.1/60        = 0.315   ← 仿真 0.315
负载电流 60/18                 = 3.33A
电池电流 60*3.33/41.1          = 4.88A   ← 仿真 4.88A
```

---

## CAN 协议

8 字节命令帧，29 位扩展 ID，CRC-8/SAE-J1850 保护：

```
ID 0x18FF0020  BMS(0x10) -> DC-DC(0x20)，100ms 周期
b0  mode(高4位) | alive(低4位)
b1-2 允许充电电流  uint16 大端, 0.1 A/LSB
b3-4 允许放电电流  uint16 大端, 0.1 A/LSB
b5 目标母线电压    uint8, 0.5 V/LSB
b6 保护位掩码
b7 CRC8(覆盖 b0..b6)
```

完整定义（含状态帧、失效安全、时序）见 [`docs/can_protocol.md`](docs/can_protocol.md)。

**三端一致性是验证过的，不是"应该一致"**：`tools/check_protocol.py` 读 MATLAB 产出的  
9 个工况（含 24V/12V BUCK、42V MIX 模式字节），用 Python 独立解码再重新编码，要求逐字节还原。

```
$ matlab -batch verify_protocol      && python tools/check_protocol.py simulink/out/frames.txt
通过 10，失败 0
```

---

## 失效安全：为什么用 alive 计数而不是接收超时

这是「BMS 死机了怎么办」的标准答案，也是本项目里唯一"看起来实现对了、其实是错的"的地方：

- 只看**有没有收到帧**：BMS 主任务卡死、但 CAN 发送中断还在跑时，帧照到，超时永不触发。
- 看 **alive 计数还在不在动**：主任务卡住，计数停走，500ms 后必然触发。

`CanRx.m` 里的实现就是后者。500ms 的取法：命令帧 100ms 周期，允许连丢 4 帧不误动，  
第 5 帧不来判死；更短会在总线重载时误触发，更长电池已经过放。

---

## 怎么运行

需要 MATLAB R2024b + Simulink（本机 R2024b 24.2.0.2712019，`D:/MATLAB/bin/matlab.exe`）。

```matlab
cd simulink
run_joint_model          % 建模 + 跑四场景 + 出图 + 导 CSV
```

只想重建模型：

```matlab
build_joint_model        % 生成 bms_dcdc_joint.slx
```

### 开关级模型：在 FSBB.slx 上加自动切换的 PI/PWM

```matlab
cd simulink
build_fsbb_auto          % 首次：从 FSBB.slx 生成；之后：只就地更新代码块（不动布局）
probe_steps              % Vref 阶梯 60→24→12→42→60 V，出 out/fsbb_vref_steps.png/.csv
validate_fsbb_auto       % Buck 12 V / Boost 60 V 两点：误差、纹波、fsw、死区、iL 峰值
```

**改目标电压最简单的方法**：双击模型里的 `vref` 块（标签在块上方），把
`Value` 改成你要的电压（**12–60 V**），点 Run。全范围都验证过：12 V（Buck，
实测 12.00 V）、24 V（Buck）、42 V（Buck/Boost 混合）、60 V（Boost）；
典型误差 ≤1.5%，阶跃 60→24→12→42→60 的跟踪见 `out/fsbb_vref_steps.png`。
脚本 (`probe_steps`/`probe_vrefs`/`validate_fsbb_auto`) 直接用 `set_param` 改这个
`Constant`；其中 `probe_steps` 为了跑阶梯会临时复制一个副本、把 `vref` 换成
`From Workspace`，**不会动你的模型文件**。

C 版本（同一套控制律，用来证明它能落固件；本机 MinGW gcc 13.1）：

```bash
# 本机 gcc 在 CLion 自带的 MinGW 里，先加进 PATH
export PATH="/d/dsy/Clion/CLion 2025.1/bin/mingw/bin:$PATH"
gcc -O2 -std=c99 -Wall -o tools/fsbb_ctrl_test.exe \
    simulink/csrc/fsbb_ctrl.c tools/fsbb_ctrl_test.c -Isimulink/csrc
./tools/fsbb_ctrl_test
```

输出是一条 Vref 阶梯曲线（60→24→12→42→60 V）和一张门极真值表，
用来证明同一套控制律离开 Simulink 也能跑、门极没有直通。

**布局保护**：`build_fsbb_auto` 只在模型不存在时从 `FSBB.slx` 生成；模型已存在时它会调用
`patch_fsbb_auto`，只改 `Supervisor`/`GateGenFSBB` 两个 MATLAB Function 的代码，**块位置、
注释、连线一律不动**。改完 `simulink/fcn/*.m` 后跑 `patch_fsbb_auto` 即可；只有想彻底重来
才删掉 `fsbb_vref_auto.slx` 再跑 `build_fsbb_auto`。

---

## 模型结构

```
Clock/Rload/Icharger/BMS_alive/VrefCmd                     ← 场景输入
        │
   ┌────▼─────────┐   ┌──────────┐   ┌────────┐
   │  PowerStage  │──▶│  BMSCore │──▶│  CanRx │
   │ 平均化拓扑    │   │ 保护+降额 │   │ 解帧+超时│
   │ +13S LFP电池 │   │ +打包帧   │   │ 看门狗   │
   └────▲─────────┘   └────┬─────┘   └───┬────┘
        │  D / mode         │ mode        │ en / 限值 / Vref
   ┌────┴─────┐             │             │
   │   Ctrl   │◀────────────┴─────────────┘
   │ 前馈+调度 │  Dff, Kp, Ki, mode
   └──────────┘
```

| 模块           | 端口                                                         | 说明                                 |
| ------------ | ---------------------------------------------------------- | ---------------------------------- |
| `PowerStage` | in: D, en, i_src, soc, vbat, Rload, Ts, ilim_chg, ilim_dsg, mode | 平均化四开关拓扑 + 电池。按模式用 BUCK/BOOST/MIX 方程；**限流靠钳位占空比** |
| `BMSCore`    | in: soc, vbat, ibat, t, alive_cmd, vref_cmd                 | 保护/降额 → Vref/模式 → 打包 8 字节帧            |
| `CanRx`      | in: frame, t, Ts                                           | 校验 CRC、解帧、alive 停走判超时 → en/Vref/限值 |
| `Ctrl`       | in: vref, vbus, vbat, mode, Ts                             | 前馈 + 按对象增益归一化的 PI，输出 D/Kp/Ki；替代固定增益 PID |

八个 `Unit Delay` 打断代数环，物理含义就是"本周期采样、下周期参与控制"，真实固件也是这个节拍。  
模式与 Vref 都走两拍，保证切换沿对齐。

---

## 建模过程中改掉的五个错误

这几个坑都写进代码注释了，因为它们是"看起来能跑、实际是错的"那类问题：

1. **用削减 Vref 来等效限流**（第一版）  
   升压拓扑里 Vref 低于电池电压是不可达的：PI 在 D=0 饱和，母线停在电池电压、  
   照样往负载送电流，"停机"没发生。改成把电流限值换算成占空比上限  
   （`Pmax = Ilim*Voc → Vbus_lim → D_lim`）。
2. **按 ibat 符号判断充放电方向**  
   停机瞬间 ibat 过零，方向翻转 → 选到另一侧的限值 → 转换器重启 → 极限环。  
   场景 B 里表现为母线在 0/60V 之间高频跳变。改成带 0.5A 死区的锁存方向。
3. **限流按比例降到 0**  
   `Ilim ∝ (SOC-10%)` 会让 SOC 渐近停在 10%，跳闸永远不触发。  
   改成降额到 4A 保底、到 10% 硬停机。
4. **PI 增益按"响应快"来给**  
   被控对象增益约 84 V/单位占空比，叠加一拍延迟后环路增益 4.2 直接不稳。  
   先降到 P=0.005 才稳；后来改成按模式归一化的增益调度（`Kp = 0.42/g`），  
   同一组参数在 60V BOOST、24V/12V BUCK、42V MIX 都稳。
5. **用充放电方向决定 BUCK/BOOST**  
   协议最初把"充电=BUCK、放电=BOOST"。但 42V 电池挂 60V 母线，充放电都是  
   BOOST；要 24V/12V 母线必须 BUCK。方向是功率流，模式是电压比，两者正交。  
   改成按 `Vref` 对 `Vbat` 判模式，并带 1.5V 进 / 3.0V 出回差。

---

## 已验证 / 未验证

**已验证**

- 协议编解码：MATLAB 与 Python 逐字节一致（9 个工况 + CRC 标准校验值 0x4B）
- 四场景闭环仿真可复现，稳态数字与手算吻合
- 动态母线 60→24→12→42→60V：平均化模型下 Vbus 跟住 Vref，模式与 Kp/Ki 按预期切换
- 失效安全超时在正确时刻（60.6s）触发

**未做 / 有边界**

- **开关级模型是在 FSBB.slx 底座上改的**：`fsbb_vref_auto.slx` 由脚本生成，
  PI/PWM 全部是代码（`Supervisor.m` / `GateGenFSBB.m`），Vref 变化时自动切 BUCK/BOOST。
  Buck 12 V 误差 +0.71%、稳态纹波 0.016 V；Boost 60 V 误差 −0.11%、稳态纹波 0.141 V；
  Vref 阶梯 60→24→12→42→60 V 全段误差 ≤0.32%。上电 0→60 V 峰值 60.1 V（无预充模型，
  靠软启动电流限幅压住，iL 瞬态 9.5 A）。
- 电池是 OCV 查表 + 安时积分 + 内阻，没有 RC 极化环节，也没有温升。
- 协议在仿真里是**函数调用**，没有真的跑 CAN 报文（没有硬件在环）。
- `bms-node` 固件没有接进本仓库构建（协议规格已交付）；`simulink/csrc` 的 C 控制律
  用本机 MinGW gcc 13.1 编译成主机测试程序验证过，但还没编进任何 MCU 工程。

---

## 开关级验证：FSBB 底座 + 代码化 PI/PWM（已完成）

**这版是按"在 FSBB.slx 上加，而不是另建一个模型"做的**：`build_fsbb_auto.m` 复制
`FSBB.slx`，删掉原来的固定占空比 PWM 与 Constant 模块，换上两个 MATLAB Function：

| 文件 | 作用 |
|---|---|
| `simulink/fcn/Supervisor.m` | 根据 `vref_cmd` 自动判 BUCK/BOOST/MIX，PI + 前馈出占空比 `d` 与 `mode` |
| `simulink/fcn/GateGenFSBB.m` | 150 kHz、200 ns 死区，把 `d` 拆成 4 路门极（S1/S2 为 A 桥臂，S3/S4 为 B 桥臂） |
| `simulink/csrc/fsbb_ctrl.c` | 同一控制律的 C 实现，可编译成主机测试程序 |

```bash
cd simulink
/d/MATLAB/bin/matlab.exe -batch "build_fsbb_auto"   # 生成 fsbb_vref_auto.slx
/d/MATLAB/bin/matlab.exe -batch "probe_steps"       # Vref 阶梯，出图/CSV
/d/MATLAB/bin/matlab.exe -batch "validate_fsbb_auto" # 两点稳态指标
```

### Vref 阶梯 60→24→12→42→60 V（30 ms 一段，150 ms 总长）

| 段 | Vref | 稳态 Vout | 误差 | 段内纹波 | d | 自动选到的模式 |
|---|---|---|---|---|---|---|
| 1 | 60 V | 60.00 V | 0.00% | 0.038 V | 0.192 | BOOST |
| 2 | 24 V | 24.00 V | −0.01% | 0.028 V | 0.493 | BUCK |
| 3 | 12 V | 12.00 V | +0.01% | 0.030 V | 0.239 | BUCK |
| 4 | 42 V | 42.00 V | 0.00% | 0.014 V | 0.868 | BUCK |
| 5 | 60 V | 60.00 V | −0.01% | 0.047 V | 0.192 | BOOST |

每段 30 ms，表里取段末 2 ms；早期用 20 ms 段时，42/60 V 的窗口里 1 kHz 振铃还没衰减完，
看起来像 0.15–1.2 V 的"大纹波"，其实是暂态。段末纯稳态峰峰值（`measure_steady`，
跑 40 ms 取最后 3 ms）= **27 / 38 / 38 / 51 mV**（12/24/42/60 V）。

模式切换由 Vref 与 Vin(=48 V) 的电压比决定，带 3 V 回差（`Supervisor.m`），
不需要外部告诉它"现在该升压还是降压"。

### 两点稳态指标（`out/fsbb_auto_validation.csv`）

| 工况 | d | Vout | 误差 | 纹波 | iL 峰值 |
|---|---|---|---|---|---|
| Buck 12 V | 0.239 | 11.976 V | −0.20% | 0.084 V | 2.3 A |
| Boost 60 V | 0.193 | 59.959 V | −0.07% | 0.074 V | 9.6 A |

门极日志反推 fsw 149–152 kHz、死区 400 ns（量化到 0.1 us 采样，物理设定 200 ns）。

### 控制律：PI + 前馈 + 电流有源阻尼

输出侧 LC 是 220 µH / 100 µF，谐振约 **1.07 kHz**，负载 60 Ω 时 Q≈40。纯 PI 在这个
频率上的环路相位裕度很低，实测会出现 ~1 kHz、幅度 1~3 V 的持续极限环（原来的固定
占空比 PWM 底座也一样有 2.5 V / 500 Hz 的摆动）。改法不是继续磨 PI 参数，而是给电感
电流加一条**有源阻尼**项：

```
d = d_ff + Kp*e + integ - Kdamp*ilf       ilf = 40 kHz 低通后的 iL, Kdamp = 0.10 /A
```

等效于在输出 LC 上串了一个 `R = Kdamp*Vin ≈ 4.8 Ω` 的虚拟电阻，把 Q 从 40 压到个位数；
`ilf` 先滤掉 150 kHz 的开关纹波再进阻尼项（否则占空比里会混进开关频率的抖动，42/60 V 更明显）；
积分器仍负责消掉 DC 误差（限幅 ±0.45）。实测同一工况下稳态峰峰值从 1.5 V 降到 24 mV。
代价是 `iL` 的直流分量会占用一点占空比，需要积分器补回来，所以积分限幅不能太小。

### 必须说清的边界

- **上电**：输出电容初始电压为 0，模型里没有预充路径，0→60 V 启动靠 20 V/ms 软启动
  + 8 A 电流限幅，峰值 60.1 V、iL 瞬态 9.5 A（略超 8 A 限幅，属于一个控制周期内的过冲）。
  实际硬件仍建议加预充电阻。
- 控制律是**电压环 PI + 电流有源阻尼 + 峰值限流**；没有做逐周期峰值电流模式，
  阻尼项用的是电感电流的瞬时采样（仿真里没有 PWM 采样保持，硬件实现时要在中点采样）。
- 电池仍是 OCV+安时积分+内阻的平均化模型，开关级只验证"功率级 + 控制 + PWM"这一层。
- 与平均化模型是两套独立模型：平均化模型跑 400 s 长时场景，开关级模型跑 100 ms
  验证控制与门极时序，两者不共享状态。
