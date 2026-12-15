# 交接文档

> 状态时间：2026-12-14
> 仓库：https://github.com/Dik-910/bms-dcdc （public，main 分支）
> 本文档面向接手的人：读完能知道**哪些东西是真的能跑的**、**哪些是半成品**、**坑在哪**。

---

## 0. 一分钟看懂

| 模块 | 状态 | 说明 |
|---|---|---|
| CAN 协同协议（BMS ↔ DC-DC） | ✅ 完成并验证 | 8 字节命令帧 + CRC-8/J1850，MATLAB 与 Python 双实现**逐字节一致**（10/10 用例，含 BUCK/MIX 模式字节） |
| 系统级联合仿真（平均化功率级） | ✅ 完成并验证 | 放电 / 充电 / 心跳丢失 / 动态母线 / **级联降压** 五场景，波形和数据都在 `simulink/out/` |
| 参考仓库下载 | ✅ 完成 | 5 个仓库在 `refs/`，**未纳入版本库**（第三方代码） |
| GitHub 仓库 | ✅ 已建并推送 | 历史已清洗，`bms-dcdc.txt` 已从所有提交中移除 |
| **开关级模型（FSBB.slx 底座）** | ✅ 完成并验证 | `fsbb_vref_auto.slx`：代码化 PI/PWM，Vref 60→24→12→42→60 V 自动切模式，误差 ≤1.4%，Buck 12 V 误差 −0.09% |
| **开关级级联（+二级 Buck）** | ✅ 完成并验证 | `fsbb_cascade_sw.slx`：3.3/5 V 由 12 V 中间母线二次降压，纹波 19–31 mV；6–11 V 由 FSBB 直出（Kdamp=0.05，7–8 mV）；短路 3.56 A、负载跳变 83 mV/0.68 ms、60→3.3 V 大信号（V1 最低 6.56 V）均通过 |
| bms-node 固件侧 CAN 代码 | ❌ 未开始 | 协议只在仿真侧实现；C 控制律已用 MinGW gcc 做主机验证 |
| 硬件在环（HIL） | ❌ 未开始 | — |

**一句话**：系统级（SOC/保护/协议/模式切换）和开关级（FSBB 底座 + 代码 PI/PWM、Vref 自动切换）都能跑了；开关级里 BMS 还没闭环（Vref 由脚本给），固件和 HIL 没做。

---

## 1. 环境

| 项 | 值 |
|---|---|
| MATLAB | R2024b 24.2.0.2712019，装在 `D:/MATLAB`，启动用 `/d/MATLAB/bin/matlab.exe -batch "脚本名"` |
| 工具箱 | Simulink、Simscape、Simscape Electrical（`powerlib` / `sps_lib` 都可用） |
| Python | 3.x，用于 `tools/*.py` |
| C 工具链 | MinGW gcc 13.1（`D:/dsy/Clion/CLion 2025.1/bin/mingw/bin`）可用于 `simulink/csrc` 主机测试；本机无 `make` |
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
- 功率级是**平均化模型**（`fcn/PowerStage.m`），不是逐开关。原因见 §5.5
- 控制：模式判断（BUCK/BOOST/MIX/STOP）→ 前馈 + 增益调度 PI（`fcn/Ctrl.m`）→ 占空比钳位；BMS 决定 `Vref` / 使能 / 限流
- 模式按 **Vref 与 Vbat 的比值**选，不按充放电方向；判据见 §2.3
- CAN 是**帧级**而不是信号直连：`fcn/CanLink.m` 每 100 ms 把命令帧搬上“总线”并延迟一帧，
  `fcn/CanSts.m`/`fcn/CanRxSts.m` 走反方向状态帧；`fcn/CanRx.m` 按 alive 计数停走判 500 ms 超时。
  自检 `matlab -batch "check_can_link"`：正常时 alive 每 0.1 s 一跳，1.0 s 断链 → 1.4 s 判超时、
  duty 与 vref 归零。

五场景实测（`simulink/run_joint_model.m` 一次跑完，出图 + 降采样 CSV）：

| 场景 | 结果 | 可手算核对 |
|---|---|---|
| A 放电 | 母线稳 60.0 V，占空比 0.315；SOC 15% 起降额（母线→54 V、D→0.22）；10%（t≈330 s）停机，母线/电流/占空比同时归零 | `D = 1−41.1/60 = 0.315`，`I = 60×3.33/41.1 = 4.88 A` |
| B 充电 | SOC 94→95%，电池 −3.6 A；95%（t≈199 s）限流归零停机 | — |
| C 心跳丢失 | BMS 60 s 卡死，alive 停走，从机 **60.5 s** 判超时（500 ms 门限），自行封锁 PWM | — |
| D 动态母线 | 60→24→12→42→60 V，每 10 s 一步；四段均方根误差 < 0.2 V；模式依次 BOOST→BUCK→BUCK→MIX→BOOST；Kp 在 0.0050/0.0098/0.0025 之间切换 | 24 V: D=24/41≈0.585；12 V: D=12/41≈0.293；42 V(MIX): D=0.5 |
| E 级联降压 | 60→24→12→5→3.5 V，各 10 s；≤12 V 时 FSBB 稳 12.00 V 中间母线，二级 Buck 出 5.07/3.51 V（前馈 d2=0.42/0.29） | V2=5 V 段：12×0.417≈5.0；3.5 V：12×0.292≈3.5 |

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

### 2.3.1 低电压目标：12 V 中间总线 + 二次降压

四开关直出 3.3/5 V 时占空比只有 6–10%，150 kHz 下 200 ns 死区占掉导通
时间的 10% 以上。开关级实测（`simulink/probe_lowv.m`，1e-7 步长、3.3 Ω）：

| 目标 | 实测 | 误差 | 占空比 |
|---|---|---|---|
| 12 V | 12.235 V | +2.0% | 0.249 |
| 5 V | 5.018 V | +0.4% | 0.102 |
| 3.3 V | 3.643 V | +10.4% | 0.060 |

所以 `fcn/VrefSplit.m` 只把 **5.5 V 以下** 拆到二级（滞环 5.5/6.5 V）：FSBB 稳 12 V
中间总线，二级 Buck 再出 5/3.3 V。**6–11 V 仍由 FSBB 直出**（Kdamp=0.05）；
9–11 V 若走 12 V 母线需要 d2=0.75–0.92，没有调节/限流余量。平均值模型里二级 Buck
用静态增益 `v2=d2·v1`、前馈 `d2=vref2/max(v1,0.5)`、限幅 [0.02, 0.95]；真实二级 Buck
有自己的电压环。场景 E 的 5/3.5 V 仍走二级，验证跟踪无静差。

**注意**：早期协议把"充电=BUCK、放电=BOOST"当模式判据，这是错的。42 V 电池挂
60 V 母线，充放电都是 BOOST；要 24 V/12 V 母线就必须 BUCK。功率方向和电压比是两件事。
协议文档 §3.1 已改。

### 2.3.2 开关级级联模型（2026-12-14）

`simulink/fsbb_cascade_sw.slx`（`build_cascade_sw.m` 生成后已手工排版）在 FSBB 后级
串了一个同步 Buck：Q5/Q6（Ron 0.1 Ω）、L2 = 22 µH、C2 = 100 µF（ESR 0.01 Ω）、负载 3.3 Ω，
`BuckCtrl.m` 用前馈 + 慢 PI + **电感电流虚拟电阻阻尼**（Rd = 1.0 Ω），`GateGenBuck.m`
产生互补门极（200 ns 死区）。负载回流串 10 mΩ `Rshunt` 测 `iout` 做前馈（不是限流，
限流看 iL2）。直出/级联切换用 `VrefSplit.m`（6.5/5.5 V 滞环），直出旁路用
`BypassGate.m` + `Bypass` 断路器（>12.5 V 或走二级时打开，直出→直出保持闭合）。

实测（48 V 输入、150 kHz、40 ms、最后 3 ms 取窗，Kdamp=0.05）：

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

关键教训：只做前馈时二级 LC（3.3 kHz、Q≈7）谐振把 V2 纹波放大到 0.6 V p-p；加
`Rd·(iL2 − iout)/V1` 后压到 19–31 mV。9–11 V 不稳定的根因是第一级虚拟阻尼
`Kdamp·Vin` 占掉大量占空比余量：Kdamp=0.10（4.8 Ω）时 10 V 直出只剩约 0.1 余量，
输出跌到 8 V 附近低频摆动；改成 Kdamp=0.05（2.4 Ω）后 6–11 V 直出纹波 4–8 mV。
曾试 AC-only 阻尼（100 Hz 高通）反而使 11/9/6/8 V 变成 126–252 mV，已回退。
验证脚本 `probe_casc_sw.m`、`probe_vhigh.m`、`probe_casc_vstep.m`（12→9→6→5→3.3→10 V）。
波形逐图说明见 `docs/仿真验证报告_开关级级联.docx`。

模型可读性：新增 `Scope_V1V2`（蓝 V1 中间母线 / 红 V2 负载）和 `Disp_V2`，左边
`vref` 常数块改目标电压；布局已整理成左侧控制、右侧功率级。注意 Vref=3.3 时 V1 显示
12 V 是设计值（12 V 中间母线），3.3 V 在 V2。

补充动态实验（2026-12-14）：

| 实验 | 脚本 | 结果 |
|---|---|---|
| 短路/过流 | `probe_ocp.m` | 0.33 Ω 时 iL2 峰值 3.56 A、平均 2.58 A（滞环 3.0/2.0 A），V2 跌到 0.91 V |
| 负载跳变 | `probe_load2.m` | 1 A→2 A（3.3→1.65 Ω @30 ms）：跌落 83 mV，0.68 ms 恢复，V1 最低 11.247 V；iL2 峰值 3.02 A（贴近 3.0 A 保护） |
| 大信号阶跃 | `probe_bigstep.m` | 60→3.3 V：V1 瞬时最低 6.56 V，V2 峰值 3.47 V，iL2 峰值 3.55 A，30 ms 后稳在 3.30 V |

过流保护实现：`BuckCtrl.m` 内滞环（`iL2>3.0 A` 关双管、`<2.0 A` 恢复），`mode2=2` 可观测。
教训：改 `fcn/*.m` 后必须同步进模型（模型里是代码副本）。模型已手工排版后，用
`sync_model_code` 把代码写回 MATLAB Function 块（不动布局）；`build_cascade_sw` 默认
拒绝覆盖 `fsbb_cascade_sw.slx`，需要时显式 `build_cascade_sw('force')`，实验变体用
`build_cascade_sw('step')/('load')`。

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

## 5. 开关级模型（已完成，基于 FSBB.slx）

### 5.1 怎么做的

**底座用的是你提供的 `FSBB.slx`**，不是另搭一个。`simulink/build_fsbb_auto.m` 做的事：

1. `copyfile('FSBB.slx','fsbb_vref_auto.slx')`，只改副本；
2. 删掉原来的 `closedloop`（PI）、`pwm generator`（固定占空比）、`Constant1`；
3. 加 `Supervisor`（MATLAB Function：自动判模式 + PI + 前馈）和 `GateGenFSBB`
   （MATLAB Function：150 kHz、200 ns 死区，拆 4 路门极）；
4. 加 `Clock`、`vref`（**Constant**，值即目标母线电压，默认 60 V）和 6 路 `To Workspace`
   记录（`log_Vout/log_IL/log_Vref/log_d/log_mode/log_S`）。模型自包含、打开即可 Run；
   换目标电压就是双击 `vref` 改 `Value`（12–60 V）。脚本用 `set_param` 改它，
   `probe_steps` 跑阶梯时复制临时副本、把 `vref` 换成 `From Workspace`，不改主模型；
5. 门极经原来的 `Goto1..Goto4` 标签接到 4 个 `Mosfet`，**接线沿用原模型**。

原模型保留的东西：48 V 直流源、L=220 µH、RC 负载（100 µF + 0.01 Ω、R=60 Ω）、
4 个 `Mosfet`（Ron=0.1）、`powergui` 离散 1e-7、`TransportDelay` 200 ns×2。

模式判定（`Supervisor.m`）：`Vref > Vin + 3` → BOOST；`Vref < Vin - 3` → BUCK；
中间 → MIX。回差 3 V，防抖。

### 5.2 结果

**Vref 阶梯 60→24→12→42→60 V**（每段 20 ms，共 100 ms，`probe_steps.m`）：

| 段 | Vref | 稳态 Vout | 误差 | 段内纹波 | d | 模式 |
|---|---|---|---|---|---|---|
| 1 | 60 V | 60.00 V | 0.00% | 0.038 V | 0.192 | BOOST |
| 2 | 24 V | 24.00 V | −0.01% | 0.028 V | 0.493 | BUCK |
| 3 | 12 V | 12.00 V | +0.01% | 0.030 V | 0.239 | BUCK |
| 4 | 42 V | 42.00 V | 0.00% | 0.014 V | 0.868 | BUCK |
| 5 | 60 V | 60.00 V | −0.01% | 0.047 V | 0.192 | BOOST |

段末纯稳态峰峰值（40 ms 跑、取最后 3 ms，`measure_steady.m`）：
27 mV / 38 mV / 38 mV / 51 mV。此前 20 ms 段看到的 42/60 V "纹波"主要是 1 kHz 振铃
未衰减完，不是稳态指标。

**两点稳态指标**（`validate_fsbb_auto.m`，写 `out/fsbb_auto_validation.csv`）：

| 工况 | d | Vout | 误差 | 纹波 | iL 峰值 |
|---|---|---|---|---|---|
| Buck 12 V | 0.239 | 11.976 V | −0.20% | 0.084 V | 2.3 A |
| Boost 60 V | 0.193 | 59.959 V | −0.07% | 0.074 V | 9.6 A |

门极日志反推 fsw=149–152 kHz、死区 400 ns（日志 0.1 µs 量化，设定 200 ns）。

### 5.2.1 控制律：为什么加电流有源阻尼

最初的纯 PI 在 24 V 稳态能看到 **1.5 V 峰峰、~1 kHz** 的持续抖动（原模型自带的 PI 也有
2.5 V / 500 Hz 的摆动）。原因在被控对象：L=220 µH、C=100 µF，谐振 1.07 kHz，60 Ω 负载
下 Q≈40，PI 在这个频率上相位裕度不够，只能维持极限环。查证过程：把占空比冻结在 0.492
后纹波只有 7 mV，说明功率级本身干净，抖动是闭环引入的。

改法是给占空比加一条电感电流反馈：

```
d = d_ff + Kp*e + integ - Kdamp*ilf       ilf = 40 kHz LPF(iL), Kdamp = 0.05 /A
```

等效于在输出 LC 上串 `R = Kdamp*Vin ≈ 2.4 Ω` 的虚拟电阻，把 Q 压到个位数；\n（Kdamp 原为 0.10/4.8 Ω；0.10 时 10 V 直出占空比余量不足会低频摆动，故改为 0.05。）
`ilf` 先滤掉 150 kHz 开关纹波（不过滤时阻尼项把开关纹波也放大进占空比，42/60 V 更差）；
DC 误差仍由
积分器消掉（所以积分限幅必须给够，否则 42/60 V 会掉 3~8%）。同一工况下稳态峰峰值
1.5 V → **24 mV**。代价：iL 直流分量占一点占空比；硬件实现要在开关中点采样 iL，
否则采到的是纹波尖峰。

数据：`out/fsbb_vref_steps.csv/.png/.mat`、`out/fsbb_auto_validation.csv/.png`。

### 5.3 必须说清的边界

- **上电**：电容初值 0、没有预充支路，0→60 V 靠 20 V/ms 软启动 + 8 A 限流，峰值
  60.1 V、iL 瞬态 9.5 A（略超限幅，一个控制周期内的过冲）。硬件仍建议预充电阻。
- 控制律 = 电压环 PI + 电流有源阻尼 + 慢环限流，不是逐周期峰值电流模式。
- 电池不在这个模型里：`FSBB.slx` 的源是理想 48 V。电池/Rint/SOC 仍由平均化模型负责。

### 5.4 踩过的坑（这一段最值钱）

1. **`powergui` 的离散步长参数叫 `SampleTime`，不是 `Ts`**。`DialogParameters` 里两个
   都有，`Ts` 是 FFT 页签的采样时间。写错的现象：模型设 1e-7 实际按 5e-5 跑。
2. **To Workspace 的 `SampleTime` 默认 -1** 会按基本步长抽样，看起来像"电路不开关"。
3. 函数里调用 `sim` 时，`To Workspace` 的变量不进 base workspace，脚本里跑才拿得到
   （或者用 `out=sim(mdl)`）。这是 `validate_fsbb_auto.m` 从函数改成脚本的原因。
4. **不要按端口连接关系反推网表**：`PortConnectivity` 结构体没有 `Name` 字段，端口
   `SrcBlock` 只给模块不给端口号。判断哪个 Mosfet 是高/低边，用"静态门极 + 看 Vds
   极性"的探针法（见 `probe_gates.m` 的结论：S1/S2 = A 桥臂高/低边，S3/S4 = B 桥臂高/低边）。
5. 电感初始电流不能设（会爆炸）；只预充电容。
6. `add_line` 到已被 `Goto` 占用的输入口会报"目标端口已连接信号"，先 `delete_line`
   再连。
7. 死区逻辑：互补管之间插空隙，BUCK 腿高边开 `d`、低边在 `d+dd` 后开；BOOST/MIX
   腿用 `dh=1-d-2*dd`，否则升压比少 `2*dd`。
8. **不要用 `build_fsbb_auto` 去改代码**：它从 FSBB.slx 重建，会把手动整理过的布局全部
   覆盖掉。改完 `fcn/*.m` 用 `patch_fsbb_auto`（只换 chart 代码，位置不动）；`build_fsbb_auto`
   现在检测到模型已存在时也会自动转成 patch。
9. **稳态纹波要先分清是对象还是环路**：把占空比用 Constant 冻结（`open_loop_test.m`）
   跑一次，纹波 7 mV 就说明功率级没问题，抖动来自反馈；否则会一直在 PI 参数里打转。

### 5.5 两个模型各司其职

| 模型 | 时间尺度 | 回答什么问题 |
|---|---|---|
| `bms_dcdc_joint.slx`（平均化） | 几百秒 | SOC 怎么走、保护何时动作、降额曲线对不对 |
| `fsbb_vref_auto.slx`（开关级） | 100 ms | 门极时序、死区、纹波、Vref 变化时模式自动切换对不对 |

100 kHz、Ts=1e-7 跑 330 s 需要 10⁹ 步量级，不现实；长时场景只能平均化。

## 5.6 上板固件（`firmware/`，新增）

目标：把仿真里跑通的同一套控制律搬到板子上，让板子脱离 MATLAB 也能复现
Vref 自动切换、CAN 命令、失效安全。

| 层 | 文件 | 说明 |
|---|---|---|
| core | `firmware/core/fsbb_ctrl.c` | `Supervisor.m` 的 C 孪生：模式回差、前馈、PI、软启动、阻尼、限流 |
| core | `firmware/core/can_protocol.c` | `DC_CMD`/`DC_STS` 编解码 + CRC-8/SAE-J1850，自检向量 `25 03 E8 07 D0 78 02 96` |
| core | `firmware/core/app.c` | 命令 -> 控制核心；`alive` 变化才刷新，500 ms 看门狗关断 |
| port | `firmware/port/host/` | 100 ns 开关级对象（220 µH/100 µF/60 Ω/150 kHz/200 ns）+ 虚拟 CAN |
| port | `firmware/port/stm32f334/` | HRTIM 四路门极、ADC、bxCAN、20 kHz TIM6 控制中断 |
| test | `firmware/test/host_main.c` | 协议自检 + 闭环 + 失效安全 + bench |

已验证（主机 gcc 13.1，`cd firmware && mingw32-make run`）：

```
CAN codec: CRC check 0x4B, frame vector 25 03 E8 07 D0 78 02 96 OK
 seg  Vref  mean     err%   ripple
  1     60   59.571   -0.71  0.6320   <- 含上电，30 ms 窗口
  2     24   24.003    0.01  0.0540
  3     12   11.999   -0.01  0.0183
  4     42   41.997   -0.01  0.0232
  5     60   59.995   -0.01  0.0643
fail-safe: state -> FAULT at t=621 ms（最后一条命令后 500 ms）
```

与仿真的差异：板上门极由 HRTIM 硬件产生（软件只写比较值），控制中断 20 kHz
（`app_set_control_period(50e-6)`），不是 Simulink 的 1 µs 调用。

**未完成**：本机没有 arm-none-eabi 工具链，STM32F334 端口未编译、未上板；
上板前先按 `firmware/port/stm32f334/README.md` 核对时钟树、引脚与 ADC 系数。
上电 1 s 无 CAN 时板子进入 bench 模式（60→24→12→42→60 V 循环），用于脱机演示。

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
│   ├── check_can_link.m          帧级 CAN 自检：alive 周期 + 断链 500 ms 停机
│   ├── fsbb_vref_auto.slx        开关级底座 + Vref 自动切换（由 FSBB.slx 生成）
│   ├── build_fsbb_auto.m         复制 FSBB.slx → 用代码块替换 PI/PWM
│   ├── probe_steps.m             Vref 阶梯 60→24→12→42→60 V 验证
│   ├── probe_vrefs.m             稳态扫描 Vref ∈ {60,42,24,12} V
│   ├── fsbb_cascade_sw.slx       开关级级联：FSBB + 二级 Buck + 直出旁路（已手工排版）
│   ├── fsbb_casc_step.slx        实验变体：Vref 多段阶跃
│   ├── fsbb_casc_load.slx        实验变体：负载跳变
│   ├── build_cascade_sw.m        生成级联/实验变体（默认不覆盖手工模型）
│   ├── sync_model_code.m         fcn/*.m → 现有模型 MATLAB Function（不动布局）
│   ├── probe_casc_sw.m           级联五点 60/24/12/5/3.3 V + 带标注波形
│   ├── probe_vhigh.m             6–11 V 直出纹波
│   ├── probe_casc_vstep.m        12→9→6→5→3.3→10 V 自动切换
│   ├── probe_ocp.m               短路/过流（0.33 Ω，滞环 3 A 限流）
│   ├── probe_load2.m             负载跳变 1 A→2 A（断路器并 3.3 Ω）
│   ├── probe_bigstep.m           60 V→3.3 V 大信号阶跃
│   ├── validate_fsbb_auto.m      Buck/Boost 两点：误差/纹波/fsw/死区/iL
│   ├── fcn/                      模型里的 MATLAB Function 源码
│   │   ├── BMSCore.m             BMS 保护/降额/CAN 打包 + 模式判定
│   │   ├── PowerStage.m          平均化功率级 + 电池
│   │   ├── Ctrl.m                前馈 + 模式相关 PI
│   │   ├── CanRx.m               命令帧解析
│   │   ├── CanLink.m             命令帧 100 ms 上总线 + 一帧延迟（可注入断链）
│   │   ├── CanSts.m              DCDC → BMS 状态帧打包
│   │   ├── CanRxSts.m            BMS 侧状态帧解析 + alive 超时
│   │   ├── Supervisor.m          Vref→模式 + PI + 前馈（开关级）
│   │   ├── GateGenFSBB.m         四路门极 + 200 ns 死区（开关级）
│   │   ├── VrefSplit.m           级联切换：>6.5 直出 / <5.5 走二级（滞环）
│   │   ├── BypassGate.m          直出旁路状态机（>12.5 V/级联时打开）
│   │   ├── BuckCtrl.m            二级 Buck：前馈 + 慢 PI + iL2 阻尼 + 3 A 滞环限流
│   │   ├── GateGenBuck.m         二级同步 Buck 互补门极 + 200 ns 死区
│   │   └── PICtrl.m              PI（备用纯函数路径）
│   ├── csrc/                     控制律 C 版（fsbb_ctrl.c/.h，主机测试）
│   └── out/                      波形 PNG + 降采样 CSV + 开关级 CSV
├── FSBB.slx                      你给的四开关底座（R2024b 实测可开）
├── FSBB_fixed.slx                修好块名的版本（历史备份）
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

# 4. 开关级：在 FSBB.slx 上重建 + Vref 阶梯验证
cd simulink && /d/MATLAB/bin/matlab.exe -batch "build_fsbb_auto"
cd simulink && /d/MATLAB/bin/matlab.exe -batch "probe_steps"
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
16. **`powergui` 离散步长是 `SampleTime` 不是 `Ts`**（见 §5.4），写错静默按 5e-5 跑。
17. **`PortConnectivity` 没有 `Name` 字段**，块名要 `get_param(handle,'Name')`。
18. **`Voltage Measurement` 两个端口都是 `LConn`**；直流源 `LConn` 是负端。
19. **电感不能设初始电流**，只预充电容。
20. **崩溃后会有 0 内存的僵尸 MATLAB 进程**残留，杀不掉，但也不影响后续（内存充足）。

---

## 9. 已知风险 / 需要你确认的事

1. **令牌**：仓库里没有任何令牌；之前会话里出现过的 `ghp_...` 只存在于聊天记录，建议去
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

**建议的先后顺序**（按"投入产出比"排）：

1. **把 BMS 的 Vref 包络接进开关级**：`fsbb_vref_auto.slx` 里 `vref` 现在是 Constant，
   用 `From Workspace` + `BMSCore` 的输出 timeseries 替换它（或加一个 Switch 切换
   "手动设定/上位机包络"），就能验证"SOC 降额时 Vref 变化，变换器跟着变"的整条链路
   （目前只验证了 Vref 阶跃本身）。
2. **上电冲击已压到 60.1 V 峰值**（软启动 20 V/ms + 8 A 限流），但 iL 瞬态到 9.5 A，
   硬件侧仍建议加预充电阻；下一步可以把限流改成逐周期比较器，别让一个周期超 8 A。
3. **`bms-node` 固件侧 CAN**：按 `docs/can_protocol.md` 实现 8 字节帧的打包/解析 +
   CRC-8/J1850，和 `tools/can_codec.py` 逐字节对拍；本机有 gcc（CLion MinGW 13.1），
   可以先在 PC 上编译单元测试，再上板。
4. **HIL**：需要硬件，本机做不了。

**不建议**：把开关级模型拉到几秒去跑 SOC 场景——100 kHz/1e-7 下不现实，
长时问题继续用平均化模型回答。
