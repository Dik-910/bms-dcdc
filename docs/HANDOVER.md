# 交接文档

> 状态时间：2026-12-10
> 仓库：https://github.com/Dik-910/bms-dcdc （public，main 分支）
> 本文档面向接手的人：读完能知道**哪些东西是真的能跑的**、**哪些是半成品**、**坑在哪**。

---

## 0. 一分钟看懂

| 模块 | 状态 | 说明 |
|---|---|---|
| CAN 协同协议（BMS ↔ DC-DC） | ✅ 完成并验证 | 8 字节命令帧 + CRC-8/J1850，MATLAB 与 Python 双实现**逐字节一致**（10/10 用例，含 BUCK/MIX 模式字节） |
| 系统级联合仿真（平均化功率级） | ✅ 完成并验证 | 放电 / 充电 / 心跳丢失 / 动态母线四场景，波形和数据都在 `simulink/out/` |
| 参考仓库下载 | ✅ 完成 | 5 个仓库在 `refs/`，**未纳入版本库**（第三方代码） |
| GitHub 仓库 | ✅ 已建并推送 | 历史已清洗，`bms-dcdc.txt` 已从所有提交中移除 |
| **开关级四开关模型（真实 MOSFET）** | ✅ 完成并验证 | `fsbb_switching.slx`，5 个稳态工况 + 60→12 V 切换，误差 ≤1.3%，无直通 |
| bms-node 固件侧 CAN 代码 | ❌ 未开始 | 协议只在仿真侧实现 |
| 硬件在环（HIL） | ❌ 未开始 | — |

**一句话**：系统级（SOC/保护/协议/模式切换）和开关级（四路门极/死区/纹波）都能跑了；开关级里 BMS 还没闭环（占空比由脚本给），固件和 HIL 没做。

---

## 1. 环境

| 项 | 值 |
|---|---|
| MATLAB | R2024b 24.2.0.2712019，装在 `D:/MATLAB`，启动用 `/d/MATLAB/bin/matlab.exe -batch "脚本名"` |
| 工具箱 | Simulink、Simscape、Simscape Electrical（`powerlib` / `sps_lib` 都可用） |
| Python | 3.x，用于 `tools/*.py` |
| C 工具链 | **没有可用的 gcc / make**，所以 `bms-node` 的 `make test` 跑不了 |
| 机器 | 16 GB 内存（排查过，不是内存问题） |

### 网络（很重要，否则什么都推不上去）

环境变量里有 `http_proxy` / `https_proxy`，**指向 `127.0.0.1` 上一个每次会话都会变端口的本地代理**。

- `git` 会读这两个变量，所以 `git clone` / `git push` 走代理
- `curl` 也读，但代理对 `github.com` 的支持不稳定（间歇 `502 CONNECT tunnel failed`、`schannel: server closed abruptly`）
- `api.github.com` 走代理基本稳定（可用它建仓、查仓、改 topics）
- **不要硬编码代理端口**，每次都用当前 shell 里的 `$http_proxy`

结论：**推送失败先重试**，多数是代理抖动，不是权限问题。

---

## 2. 已经做完并验证过的

### 2.1 CAN 协议

- `docs/can_protocol.md` —— 唯一真源。ID `0x18FF0020`，8 字节，CRC-8/SAE-J1850
- `tools/can_codec.py` —— Python 基准实现（含 `crc8_j1850`，标准校验值 `0x4B` 吻合）
- `tools/check_protocol.py` —— 跨语言核对：解码再重新编码，逐字节比对
- `simulink/verify_protocol.m` + `simulink/fcn/BMSCore.m` —— MATLAB 侧实现

**验证结果**：10/10 用例通过，两端字节完全一致（新增 24 V BUCK、12 V BUCK、42 V MIX 三组模式字节）。这一步的价值在于——"两块板子怎么对话"是可验证的，不是文档里的一句话。

### 2.2 系统级联合仿真（平均化功率级）

模型：`simulink/bms_dcdc_joint.slx`（**脚本生成，不要手改**，改参数跑 `build_joint_model` 重建）

- 拓扑：13S LFP（32.5–47.5 V，20 Ah，内阻 20 mΩ）→ 60 V 母线，200 W
- 功率级是**平均化模型**（`fcn/PowerStage.m`），不是逐开关。原因见 §5.3
- 控制：模式判断（BUCK/BOOST/MIX/STOP）→ 前馈 + 增益调度 PI（`fcn/Ctrl.m`）→ 占空比钳位；BMS 决定 `Vref` / 使能 / 限流
- 模式按 **Vref 与 Vbat 的比值**选，不按充放电方向；判据见 §2.3

四场景实测（`simulink/run_joint_model.m` 一次跑完，出图 + 降采样 CSV）：

| 场景 | 结果 | 可手算核对 |
|---|---|---|
| A 放电 | 母线稳 60.0 V，占空比 0.315；SOC 15% 起降额（母线→54 V、D→0.22）；10%（t≈330 s）停机，母线/电流/占空比同时归零 | `D = 1−41.1/60 = 0.315`，`I = 60×3.33/41.1 = 4.88 A` |
| B 充电 | SOC 94→95%，电池 −3.6 A；95%（t≈199 s）限流归零停机 | — |
| C 心跳丢失 | BMS 60 s 卡死，从机 **60.6 s** 判超时（500 ms 门限），自行封锁 PWM | — |
| D 动态母线 | 60→24→12→42→60 V，每 10 s 一步；四段均方根误差 < 0.2 V；模式依次 BOOST→BUCK→BUCK→MIX→BOOST；Kp 在 0.0050/0.0098/0.0025 之间切换 | 24 V: D=24/41≈0.585；12 V: D=12/41≈0.293；42 V(MIX): D=0.5 |

### 2.3 动态母线 / 自动模式切换（本轮新增）

这是项目规划里"第二步"的主体：让上位机在线改 Vref，从机自己选模式并调度 PI。

- `fcn/BMSCore.m`：新增第 6 个输入 `vref_cmd`（来自 CAN b5），输出第 7 路 `mode`。
  模式判据是 **Vref 对 Vbat**：BUCK 当 `Vref < Vbat−1.5`，BOOST 当 `Vref > Vbat+1.5`，
  MIX 当 `|Vref−Vbat| ≤ 1.5`；退出 MIX 用 3.0 V 回差，防止在电池电压附近抖动。
- `fcn/Ctrl.m`：取代固定 P=0.005/I=1.5 的 `PI_Voltage`。前馈 `Dff` 按模式给
  （BUCK `Vref/Vbat`，BOOST `1−Vbat/Vref`，MIX `Vref/(Vbat+Vref)`），
  比例增益按被控对象小信号增益归一化 `Kp = 0.42/g`：
  BUCK `g=Vbat`，BOOST `g=Vref²/Vbat`，MIX `g=(Vbat+Vref)²/Vbat`。
  这就是规划里"按 Vref 和 Vin 查表"的解析形式，省掉插值表也不会外插跑飞。
  模式变化时清积分，饱和时回算抗饱和；`Vref≤0.5 V` 直接封锁。
- `fcn/PowerStage.m`：第 10 个输入 `mode`。平均模型按模式切换方程
  BUCK `Vbus=Voc·D`、BOOST `Vbus=Voc/(1−D)`、MIX `Vbus=Voc·D/(1−D)`；
  限流上限 `D_lim` 也从同一个 `Vbus_lim` 按模式反解，停机行为与旧版一致。
- `build_joint_model.m`：新增 `VrefCmd`（From Workspace，`vref_cmd_ts`，零阶保持）、
  `Ctrl`、`Delay_Mode`/`Delay_Mode2`。模式走两拍延迟，与 Vref 经
  `Delay_Frame + Delay_Vref` 的两拍对齐，避免切换瞬间模式先到造成一个采样点凹陷。
- `run_joint_model.m`：新增场景 D（60→24→12→42→60 V，每 10 s 一步），
  并记录 `Mode/Kp/Ki`；报告里按段打印 Vref、Vbus 均值与模式。

**注意**：早期协议把"充电=BUCK、放电=BOOST"当模式判据，这是错的。42 V 电池挂
60 V 母线，充放电都是 BOOST；要 24 V/12 V 母线就必须 BUCK。功率方向和电压比是两件事。
协议文档 §3.1 已改。

### 2.4 仓库

- `refs/`（30 MB，5 个第三方仓库）和 `bms-node/`（你自己的独立仓库）**都在 `.gitignore` 里**
- 远端实际 21 个文件、约 800 KB，已核实**不含**任何第三方代码
- `bms-dcdc.txt`（项目计划原文）已从**所有提交**中移除并强推（历史已改写，远端 HEAD `3148255`）

---

## 3. 这次新增的：FSBB 参考模型分析

你给的 `FSBB.slx`（来自 CSDN）我拆开分析了，**它是真的四开关拓扑**，参数如下：

| 项 | 值 |
|---|---|
| 输入 | DC 240 V |
| 开关管 | 4 × Mosfet（Ron 0.1 Ω，Rd 0.01 Ω，Rs 1e5，Cs inf） |
| 电感 | 51.3 µH（带电流测量） |
| 电容 | 输入 100 µF / 输出 100 µF，另有 4 × 100 pF 吸收电容跨在管子上 |
| 负载 | 180 Ω（≈500 W @ 300 V） |
| 载波 | 三角波 **150 kHz**（Repeating Sequence） |
| 死区 | **200 ns**（5 个 Transport Delay） |
| 占空比钳位 | 0.1 – 0.9 |
| 求解器 | powergui 离散，**Ts = 1e-8** |
| 结构 | 顶层功率级 + `closedloop`（PI 调压）+ `pwm generator`（4 路门极 + 死区） |

它的调制方式是：**左桥臂（S1/S2）用 PI 输出的占空比互补开关，右桥臂（S3/S4）固定 45% 占空比**。
注意这不是最优的三模式 FSBB，是个简化方案（学生模型常见）。转换比 `Vout = Vin·D/(1−0.45)`，
240 V → 300 V 对应 D ≈ 0.6875。

**顺带一个巧合**：它的 240→300 V 恰好也是 **1.25 倍**，和你项目的 48→60 V 转换比完全相同，
所以控制方案可以直接搬，只是功率等级不同。

---

## 4. 最重要的发现：`FSBB.slx` 会让 MATLAB 堆损坏

### 现象

打开 `FSBB.slx` 后，MATLAB **退出时崩溃**，错误码 `0xC0000374`（`STATUS_HEAP_CORRUPTION`）。
表现是：模型能加载，但任何稍微复杂的操作（`find_system` 遍历、批量取参数、`sim`）都可能
把进程直接打死，**连 `try/catch` 都拦不住**（这是进程级崩溃，不是 MATLAB 异常）。
复现 5 次以上，位置随机。

### 根因

`FSBB.slx` 里有 **18 个块的 `Name` 属性包含换行符**，在 XML 里是 `&#xA;`：

```
Name="Bus&#xA;Selector"
Name="Logical&#xA;Operator"
Name="Transport&#xA;Delay"
...
```

Simulink 的块名**不允许包含换行**——块路径用 `/` 分隔，换行会破坏路径解析和内部字符串处理。
这个模型不是正常 MATLAB 存出来的（还带 `SavedCharacterEncoding = GBK`），多半是被别的工具
或手改过。

### 修复

把 `Name="..."` 里的换行实体替换成空格，重新打包 zip 即可（`.slx` 就是个 zip）：

```python
import zipfile, re
ent = re.compile(r'&#(?:x[aA]|10|13);|&#[xX][dD];')
# 只对 Name="..." 属性内的实体做替换，其它地方不要动
```

产物：**`FSBB_fixed.slx`**（40 KB，与原文件同目录）。

### 验证结果

| 操作 | 结果 |
|---|---|
| 加载 | ✅ 105 个块，正常 |
| 新增块（Gain / Constant / MATLAB Function） | ✅ 全部成功 |
| `save_system` | ✅ |
| `sim` 跑 2 ms | ✅ 正常返回 |
| **退出码** | ✅ **0**（堆损坏消失） |

**结论：`FSBB.slx` 不要再直接打开，用 `FSBB_fixed.slx`。**

---

## 5. 开关级模型（已完成）

### 5.1 怎么做的

没有去改 `FSBB_fixed.slx`，而是用 `build_fsbb_switching.m` 从零程序化搭了
`fsbb_switching.slx`。之前"从零搭含 powerlib 的模型会崩"的结论，实际原因是脚本里
对 `powergui`/端口属性的错误假设（见 §8），不是 Simulink 本身的问题。

模型组成：

| 部分 | 实现 |
|---|---|
| 功率级 | 42 V 直流源、4 个 `Mosfet`（Ron=10 mΩ）、L=100 µH、C=100 µF、R=18 Ω |
| 门极 | `fcn/GateGen.m`（MATLAB Function），100 kHz、200 ns 死区 |
| 输入 | `duty`/`mode` 两个 From Workspace（`duty_ts`/`mode_ts`） |
| 记录 | Vout、IL、4 路门极，To Workspace，`SampleTime=1e-7` |
| 求解 | `FixedStepDiscrete 1e-7`，`powergui` 离散、`SampleTime=1e-7` |

门极逻辑（关键）：死区是**互补管之间的空隙**，不缩短占空比。

```
S1: ph < d                      S3: ph < dh
S2: d+dd < ph < 1-dd            S4: dh+dd < ph < 1-dd
BUCK:  dh = 0（S3 常通）        BOOST/MIX: dh = 1 - d - 2*dd
```

`dh = 1-d-2*dd` 保证 `S4` 开通时间正好是 `d`。若写成 `dh = 1-d`，`S4` 只开
`d-2*dd`，升压比会少 4%，60 V 目标只到 56.8 V（实测过）。

### 5.2 结果

Vin = 42 V，2026-12-10，R2024b，`run_switching_validation`：

| 工况 | 模式 | D | Vout | 目标 | 误差 | 纹波 | 直通 |
|---|---|---|---|---|---|---|---|
| buck_25V | BUCK | 0.600 | 25.52 V | 25.20 V | +1.3% | 0.20 V | 0 |
| buck_12V | BUCK | 0.286 | 12.09 V | 12.01 V | +0.6% | 0.12 V | 0 |
| boost_60V | BOOST | 0.300 | 59.87 V | 60.00 V | −0.2% | 0.40 V | 0 |
| mix_60V | MIX | 0.588 | 59.81 V | 59.94 V | −0.2% | 0.71 V | 0 |
| mix_17V | MIX | 0.286 | 17.00 V | 16.82 V | +1.0% | 0.20 V | 0 |
| 60→12 V 切换 | BOOST→BUCK | — | 12.16 V | 12 V | +1.3% | — | 0 |

数据在 `simulink/out/switching_validation.csv`，波形在
`switching_validation.png` / `switching_transition.png`。

### 5.3 踩过的坑（这一段最值钱）

1. **`powergui` 的离散步长参数叫 `SampleTime`，不是 `Ts`**。`DialogParameters` 里两个都有，
   但 `Ts` 是 FFT 页签的"采样时间"，改了不影响求解器。写错了的现象是：模型设 1e-7，
   实际按默认 5e-5 跑，100 kHz 开关波形全被混叠，所有模式 Vout 都约等于 42 V。
   判断方法：看 To Workspace 的点数，`dt` 应为 1e-7。
2. **`PortConnectivity` 的结构体没有 `Name` 字段**（只有 `Type/SrcBlock/DstBlock/Position`），
   读 `.Name` 直接报"无法识别的字段名称"。
3. **`Voltage Measurement` 是两个 `LConn`（1、2），不是 LConn+RConn**；接错端口模型能建但量不到电压。
4. **直流源 `LConn1` 是负端、`RConn1` 是正端**（探针实测 −10 V 得出）。MOSFET 的
   `LConn1` 是漏极、`RConn1` 是源极，体二极管 S→D。
5. **电感初始电流不能设**：`SetiL0='on', InitialCurrent=1.4` 会让 t=0 时 `i0=32810 A`、
   Vout=8089 V。只预充电容（`Setx0='on', InitialVoltage=...`）即可；`Setx0='1'` 无效。
6. **To Workspace 的 `SampleTime` 默认是 -1**，会按 SPS 的基本步长抽样，看起来像"电路不开关"。
   显式写 1e-7。
7. `add_line` 同一个电气端口可以连多根线（多分支没问题），每个接地元件可以各用一个
   `Ground`，它们都接到节点 0。
8. `Series RLC Branch` 的 `Setx0` 对 L 和 C 是同一个参数，预充电容时不要连带把电感也设初值。

### 5.4 一个必须接受的现实

开关级模型**跑不了长时场景**。

100 kHz、Ts=1e-7 时，跑 20 ms = 2×10⁵ 步；跑系统级的 330 s 需要 **10⁹ 步量级**，不现实。

所以正确做法是**两个模型各司其职**：

| 模型 | 时间尺度 | 回答什么问题 |
|---|---|---|
| `bms_dcdc_joint.slx`（平均化） | 几百秒 | SOC 怎么走、保护什么时候动作、降额曲线对不对 |
| `fsbb_switching.slx`（开关级） | 10~20 ms | 四路门极时序对不对、死区够不够、纹波多大、模式切换有没有冲击 |

**不要试图用一个模型回答所有问题**，这是我一开始就该说清楚的。

---

## 6. 文件清单

```
bms-dcdc/
├── README.md                     项目说明（给人看的门面）
├── docs/
│   ├── can_protocol.md           CAN 协议（唯一真源）
│   └── HANDOVER.md               本文档
├── tools/
│   ├── can_codec.py              协议基准实现
│   └── check_protocol.py         跨语言核对
├── simulink/
│   ├── bms_dcdc_joint.slx        系统级联合仿真模型（脚本生成）
│   ├── build_joint_model.m       程序化建模脚本
│   ├── run_joint_model.m         四场景：跑仿真、出图、导 CSV、打印事件
│   ├── verify_protocol.m         产出命令帧供 Python 核对
│   ├── fsbb_switching.slx        开关级四开关模型（脚本生成）
│   ├── build_fsbb_switching.m    开关级建模脚本
│   ├── run_switching_validation.m 开关级 5 工况 + 模式切换验证
│   ├── fcn/                      模型里的 MATLAB Function 源码
│   │   ├── BMSCore.m             BMS 保护/降额/CAN 打包 + 模式判定
│   │   ├── PowerStage.m          平均化功率级 + 电池
│   │   ├── Ctrl.m                前馈 + 模式相关 PI
│   │   ├── CanRx.m               命令帧解析
│   │   ├── GateGen.m             四路门极 + 死区（开关级）
│   │   └── PICtrl.m              PI（备用纯函数路径）
│   └── out/                      波形 PNG + 10 Hz 降采样 CSV + 开关级 CSV
├── FSBB.slx                      你给的参考模型（**有 bug，别直接开**）
├── FSBB_fixed.slx                修好块名的版本（**用这个**）
├── refs/                         5 个第三方仓库（.gitignore，需自己 clone）
└── bms-node/                     你的 BMS 固件仓库（.gitignore）
```

`refs/` 和 `bms-node/` 不随仓库分发，取回命令见 `README.md`。

---

## 7. 怎么跑

```bash
# 1. 协议一致性（MATLAB 出帧 → Python 核对）
cd simulink && /d/MATLAB/bin/matlab.exe -batch "verify_protocol"
cd .. && python tools/check_protocol.py simulink/out/frames.txt

# 2. 重建系统级模型（改了参数才需要跑）
cd simulink && /d/MATLAB/bin/matlab.exe -batch "build_joint_model"

# 3. 四场景仿真 + 出图 + 导 CSV
cd simulink && /d/MATLAB/bin/matlab.exe -batch "run_joint_model"

# 4. 开关级：重建 + 5 工况验证
cd simulink && /d/MATLAB/bin/matlab.exe -batch "build_fsbb_switching"
cd simulink && /d/MATLAB/bin/matlab.exe -batch "run_switching_validation"

# 5. Python 侧协议自检
python tools/can_codec.py
```

每次 MATLAB 调用约 **1–3 分钟**（启动占大头），改完不要期待秒回。

---

## 8. 踩过的坑（按重要性排序）

### 建模 / 逻辑

1. **MATLAB Function 块里不能有中文注释** —— `.slx` 存取后编码往返会损坏，报"解析 MATLAB 函数时出错"。所有 `fcn/*.m` 都是纯 ASCII，中文写在 `docs/` 里。
2. **两个 MATLAB Function 块里本地函数不能同名** —— 都叫 `crc8_j1850` 会让模型存盘后解析失败。现在叫 `crc8_pack` / `crc8_unpack`。
3. **`clear cleanup` 会触发 `onCleanup` 把模型关掉** —— 构建脚本里别这么写。
4. **升压拓扑不能用"削减 Vref"限流** —— Vref 低于电池电压不可达，PI 在 D=0 饱和，母线停在电池电压照样送电，"停机"根本没发生。要钳占空比。
5. **按 `ibat` 符号判断充放电方向会形成极限环** —— 停机瞬间电流过零，方向翻转，选到另一侧限值，变换器重启。要 0.5 A 死区 + 锁存。
6. **限流按比例降到 0 会让 SOC 渐近停在阈值** —— 跳闸永远不触发。要保底电流（4 A）+ 到 10% 硬停。
7. **过充锁存的释放条件不能只看 SOC** —— 会把单体电压刚置上的锁存立刻清掉，等于静默禁用过充保护。要 SOC 和单体电压同时回到范围内。
8. **PI 增益**：被控对象增益约 247 V/单位占空比，P 必须降到 0.005 量级才稳。

### 环境

9. **`FSBB.slx` 块名含换行 → 堆损坏**（见 §4）。
10. **`Ground` 块只有一个端子**，是 `LConn1`，不是 `RConn1`。
11. **`Discrete-Time Integrator` 的 `Gainval` 必须为正** —— 负增益要用前置 `Gain` 块实现。
12. **`Mosfet` 块的 `Measurements` 参数**没有 `'None'` 这个值，别乱设。
13. **`sps_lib/...` 和 `powerlib/...` 都能加载**；本项目统一用 `sps_lib`（块路径更直观）。
14. **`Transport Delay` 在离散求解器下不可靠** —— 死区用 `Unit Delay` 串联实现。
15. **代理端口每次会话都变**，别硬编码。
16. **`powergui` 离散步长是 `SampleTime` 不是 `Ts`**（见 §5.3），写错静默按 5e-5 跑。
17. **`PortConnectivity` 没有 `Name` 字段**，块名要 `get_param(handle,'Name')`。
18. **`Voltage Measurement` 两个端口都是 `LConn`**；直流源 `LConn` 是负端。
19. **电感不能设初始电流**，只预充电容。
20. **崩溃后会有 0 内存的僵尸 MATLAB 进程**残留，杀不掉，但也不影响后续（内存充足）。

---

## 9. 已知风险 / 需要你确认的事

1. **令牌**：你给的 `ghp_...` 已经出现在聊天记录里，建议去
   https://github.com/settings/tokens 删掉，以后用 Git Credential Manager 走浏览器授权。
2. **`FSBB.slx` 版权**：它来自 CSDN 博客。我在 `FSBB_fixed.slx` 里只做了块名修复，
   没有声称它是我的作品。如果要公开分发，注意原作者授权。
3. **`bms-node` 固件没有改过**，协议只在仿真侧实现。要真正上车，得在 C 里实现
   8 字节帧的打包/解析和 CRC-8，并且要和 `tools/can_codec.py` 对拍。
4. **平均化模型的可信边界**：它假设变换器能瞬时跟随占空比。真实系统的环路带宽、
   电感饱和、开关损耗都不在里面。所以它的结论只对**秒级以上**的动态有效。
5. **电池模型很粗**：OCV 查表 + 安时积分 + 内阻，没有 RC 极化、没有温升、没有老化。

---

## 10. 下一步

开关级已经能跑，剩下最值钱的一步是**把 BMS 接进开关级**：

1. 复制 `build_fsbb_switching.m` 的功率级，把 `duty/mode` 换成 `Ctrl` + `BMSCore` 的输出；
2. 电流环/电压环用 `Ctrl.m`，增益调度按 `Vref` 查表；
3. 跑 20~50 ms，看模式切换（60→24→12 V）时的电感电流冲击和母线过冲。

再往后是 `bms-node` 固件侧 CAN 与 HIL；那需要 gcc / 硬件，本机做不了。
