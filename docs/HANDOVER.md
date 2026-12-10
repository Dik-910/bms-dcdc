# 交接文档

> 状态时间：2026-12-10
> 仓库：https://github.com/Dik-910/bms-dcdc （public，main 分支）
> 本文档面向接手的人：读完能知道**哪些东西是真的能跑的**、**哪些是半成品**、**坑在哪**。

---

## 0. 一分钟看懂

| 模块 | 状态 | 说明 |
|---|---|---|
| CAN 协同协议（BMS ↔ DC-DC） | ✅ 完成并验证 | 8 字节命令帧 + CRC-8/J1850，MATLAB 与 Python 双实现**逐字节一致**（7/7 用例） |
| 系统级联合仿真（平均化功率级） | ✅ 完成并验证 | 放电 / 充电 / 心跳丢失三场景，波形和数据都在 `simulink/out/` |
| 参考仓库下载 | ✅ 完成 | 5 个仓库在 `refs/`，**未纳入版本库**（第三方代码） |
| GitHub 仓库 | ✅ 已建并推送 | 历史已清洗，`bms-dcdc.txt` 已从所有提交中移除 |
| **开关级四开关模型（BMS + 真实 MOSFET）** | ❌ **未完成** | 只做到"把参考模型修好、验证能加块能仿真"，联合集成没做 |
| bms-node 固件侧 CAN 代码 | ❌ 未开始 | 协议只在仿真侧实现 |
| 硬件在环（HIL） | ❌ 未开始 | — |

**一句话**：系统级（SOC/保护/协议）是能演示的；开关级（四路门极、死区、电感电流纹波）只有地基，没有房子。

---

## 1. 环境

| 项 | 值 |
|---|---|
| MATLAB | R2022a，装在 `D:/MATLAB`，启动用 `/d/MATLAB/bin/matlab.exe -batch "脚本名"` |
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

**验证结果**：7/7 用例通过，两端字节完全一致。这一步的价值在于——"两块板子怎么对话"是可验证的，不是文档里的一句话。

### 2.2 系统级联合仿真（平均化功率级）

模型：`simulink/bms_dcdc_joint.slx`（**脚本生成，不要手改**，改参数跑 `build_joint_model` 重建）

- 拓扑：13S LFP（32.5–47.5 V，20 Ah，内阻 20 mΩ）→ 60 V 母线，200 W
- 功率级是**平均化模型**（`fcn/PowerStage.m`），不是逐开关。原因见 §5.3
- 控制：PI 调压 → 占空比钳位；BMS 决定 `Vref` / 使能 / 限流

三场景实测（`simulink/run_joint_model.m` 一次跑完，出图 + 降采样 CSV）：

| 场景 | 结果 | 可手算核对 |
|---|---|---|
| A 放电 | 母线稳 60.0 V，占空比 0.315；SOC 15% 起降额（母线→54 V、D→0.22）；10%（t≈330 s）停机，母线/电流/占空比同时归零 | `D = 1−41.1/60 = 0.315`，`I = 60×3.33/41.1 = 4.88 A` |
| B 充电 | SOC 94→95%，电池 −3.6 A；95%（t≈199 s）限流归零停机 | — |
| C 心跳丢失 | BMS 60 s 卡死，从机 **60.6 s** 判超时（500 ms 门限），自行封锁 PWM | — |

### 2.3 仓库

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

## 5. 没做完的：开关级联合模型

### 5.1 卡在哪

我试过用脚本从零生成一个"四开关 + BMS"的模型（`bms_fsbb_joint.slx`），失败：

- **纯 Simulink 块**的模型（也就是现在的 `bms_dcdc_joint.slx`）脚本生成完全正常
- **含 `powerlib` 物理块**的模型，用脚本分阶段构建时，会在「加载 → 加块 → 存盘」的某个环节
  确定性崩溃（`0xC0000374` / 退出码 1），位置随阶段变化
- 分阶段构建时：stage 1（功率级 16 个块 + 21 段连线）成功；stage 2（PI）、stage 3（PWM）稳定失败

**但 `FSBB_fixed.slx` 上"加载 → 加块 → 存盘 → 仿真"整条链路是通的**（见 §4 验证表）。
所以路子是对的，只是别从零搭，**要在 `FSBB_fixed.slx` 上改**。

### 5.2 下一步怎么做（照着做就行）

以 `FSBB_fixed.slx` 为底，复制成 `bms_fsbb_joint.slx`，然后：

**第一步：把定压源换成电池**

| 原块 | 换成 | 说明 |
|---|---|---|
| `DC Voltage Source`（240 V） | `powerlib/Electrical Sources/Controlled Voltage Source` | 控制端接 OCV |
| — | 串一个 `Series RLC Branch`（`BranchType=R`, `Resistance=0.02`） | 电池内阻 |

`Controlled Voltage Source` 的端口：`1` 是控制信号（Inport），`LConn1`/`RConn1` 是电气端子。
`Source_Type` 设为 `DC`。

**第二步：SOC 与 OCV**

- SOC 用库仑计：`Discrete-Time Integrator`，`Gainval=1`（**必须为正**），前面串一个 `Gain = -1/Q_AS`
  把放电电流取负；`LimitOutput=on`，上下限 `[0, 1]`，`InitialCondition` 设初值
- OCV 用 `1-D Lookup Table` 或 MATLAB Function：

```matlab
ax  = [0 .05 .10 .20 .30 .40 .50 .60 .70 .80 .90 .95 1.00];
cmv = [2500 3000 3150 3220 3260 3280 3295 3310 3325 3340 3360 3400 3650]; % mV/cell
ocv = 13 * interp1(ax, cmv, min(max(soc,0),1), 'linear') / 1000;
```

这张表和 `fcn/PowerStage.m` 里的是同一张，别改两处。

**第三步：BMS 接管 Vref**

原模型里 `Constant1 = 300` 接到 `closedloop` 的 `in2`（就是 Vref）。把这个常量换掉，
接 BMS 输出。BMS 判据**直接抄 `fcn/BMSCore.m`**（过充 95% / 过放 10% / 15% 起降额 /
0.5 A 方向死区锁存 / 1% 迟滞），只去掉 CAN 打包部分。

**第四步：使能门控**

BMS 判 STOP 时，`vref = 0`。但光这样不够——PI 会积到饱和。要把 4 路门极都和一个使能信号
做 AND，确保真的封锁。门极信号在 `pwm generator` 子系统的 `S1..S4` 输出口。

**第五步：加记录**

在 `Vout`、电感电流、电池电流、SOC、占空比、4 路门极上挂 `To Workspace`（`SaveFormat=Timeseries`）。

### 5.3 参数怎么选（48 V → 60 V，200 W）

原模型是 240 V/500 W/150 kHz，直接照搬到 48 V 会不匹配。建议值：

| 参数 | 值 | 依据 |
|---|---|---|
| 输入 | OCV 39–47.5 V（13S LFP） | 与系统级模型一致 |
| 输出 | 60 V | 母线目标 |
| 负载 | 18 Ω | 60²/18 = 200 W |
| 开关频率 | **100 kHz** | 比 150 kHz 好算（周期 10 µs），仿真也快 |
| powergui Ts | **1e-7** | 每周期 100 点。**不要用 1e-8**，慢 10 倍没收益 |
| 电感 | 100 µH | ΔIL ≈ Vin·D/(L·fs) ≈ 2.5 A（约 50% 纹波，CCM 边界） |
| 输入/输出电容 | 100 µF | ΔVout ≈ Iout·D/(fs·C) ≈ 0.2 V |
| 死区 | 200 ns | = 2 个 `Unit Delay`（Ts=1e-7） |
| 占空比 | 0.05 – 0.95 | — |
| PI | Kp = 0.005，Ki = 1.5 | 与系统级模型一致；被控对象增益 ≈ 247 V/单位占空比，Kp 再大就振 |

**四路门极的相位关系**（这是四开关 Buck-Boost 的核心，别搞反）：

```
Vin+ ── S1 ──┬── L ──┬── S3 ── Vout+
             │       │
             S2      S4
             │       │
GND ─────────┴───────┴──────
```

- `S1 = S4 = D`（同时导通，电感储能，vL = +Vin）
- `S2 = S3 = 1−D`（同时导通，电感放能，vL = −Vout）
- 转换比：`Vout/Vin = D/(1−D)` → 42.8 V 输入时 D ≈ 0.584

**死区实现**（两桥臂都要，双向死区）：

```
g_high = raw      AND  NOT( delay(~raw, td) )
g_low  = NOT(raw) AND  NOT( delay(raw,  td) )
```

`delay` 用两个 `Unit Delay` 串联（Ts=1e-7 × 2 = 200 ns）。这个写法保证每个管子的**开通**被延迟
`td`，关断立即执行，所以永远不会直通。

**限流**（和系统级模型同样的思路：钳占空比，不要削 Vref）：

```matlab
% Iin = Vin*D^2/(R*(1-D)^2)，解 Iin = ilim 得 D = k/(1+k)，k = sqrt(ilim*R/Vin)
k = sqrt(max(ilim,0) * Rload / max(ocv,1));
d_lim = min(max(k/(1+k), 0), 0.95);
```

自检：`ilim=4.67 A, R=18 Ω, Vin=42.8 V` → `k=1.401` → `D=0.5836`，与标称 D 一致 ✓

### 5.4 一个必须接受的现实

开关级模型**跑不了长时场景**。

100 kHz、Ts=1e-7 时，跑 20 ms = 2×10⁵ 步；跑系统级的 330 s 需要 **10⁹ 步量级**，不现实。

所以正确做法是**两个模型各司其职**：

| 模型 | 时间尺度 | 回答什么问题 |
|---|---|---|
| `bms_dcdc_joint.slx`（平均化） | 几百秒 | SOC 怎么走、保护什么时候动作、降额曲线对不对 |
| `bms_fsbb_joint.slx`（开关级） | 几十毫秒 | 四路门极时序对不对、死区够不够、纹波多大、启动有没有过冲 |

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
│   ├── run_joint_model.m         三场景：跑仿真、出图、导 CSV、打印事件
│   ├── verify_protocol.m         产出命令帧供 Python 核对
│   ├── fcn/                      模型里的 4 个 MATLAB Function 源码
│   │   ├── BMSCore.m             BMS 保护/降额/CAN 打包
│   │   ├── PowerStage.m          平均化功率级 + 电池
│   │   ├── CanRx.m               命令帧解析
│   │   └── PICtrl.m              PI（备用纯函数路径）
│   └── out/                      三场景波形 PNG + 10 Hz 降采样 CSV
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

# 3. 三场景仿真 + 出图 + 导 CSV
cd simulink && /d/MATLAB/bin/matlab.exe -batch "run_joint_model"

# 4. Python 侧协议自检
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
13. **`powerlib` 路径是 `powerlib/...`**，不是 `sps_lib/...`（虽然 `sps_lib` 也存在）。
14. **`Transport Delay` 在离散求解器下不可靠** —— 死区用 `Unit Delay` 串联实现。
15. **代理端口每次会话都变**，别硬编码。
16. **崩溃后会有 0 内存的僵尸 MATLAB 进程**残留，杀不掉，但也不影响后续（内存充足）。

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

## 10. 如果你只想做一件事

**把 `FSBB_fixed.slx` 跑出四路门极波形。**

具体：加载 `FSBB_fixed.slx`，把 `pwm generator` 的 4 个输出口（`S1`–`S4`）接到 `To Workspace`，
`StopTime` 设 `2e-4`（200 µs，约 30 个开关周期），跑一次，画出 4 路门极 + 电感电流。

这一步能验证：载波频率对不对（150 kHz）、死区是不是 200 ns、互补关系有没有直通。
**跑通这个，再谈加 BMS。** 顺序反了会一直在两种问题之间打转。
