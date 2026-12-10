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
│   ├── run_joint_model.m      三个场景：跑仿真、出图、导 CSV、打印关键事件
│   ├── verify_protocol.m      用固定工况产出命令帧，供 Python 核对
│   ├── fcn/                   模型里的四个 MATLAB Function 模块源码
│   └── out/                   仿真结果（波形 PNG + 10Hz 降采样 CSV）
├── FSBB.slx                   四开关参考模型（CSDN 来源，块名含换行会崩 MATLAB，别直接开）
├── FSBB_fixed.slx             修好块名的版本（**用这个**，见 HANDOVER §4）
│                              上面两个是第三方来源，仅本地保留，不随仓库分发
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

三个场景都是**实际仿真跑出来的**，波形在 `simulink/out/*.png`，原始数据在 `*.csv`。

| 场景      | 输入                | 结果                                                                                             |
| ------- | ----------------- | ---------------------------------------------------------------------------------------------- |
| A 放电到欠压 | SOC 12%，200W 恒阻负载 | 母线稳 60.0V、占空比 0.315；SOC 降到 15% 起降额，母线跌到 ~54V、占空比降到 ~0.22；**SOC 到 10%（t≈330s）停机，母线/电流/占空比同时归零** |
| B 充电到过充 | SOC 94%，母线侧注入 6A  | 母线稳 60.0V、电池 −3.6A 充电、占空比 0.263；**SOC 到 95%（t≈199s）充电限流归零并停机**                                 |
| C 心跳丢失  | BMS 在 60s 卡死      | 从机在 **60.6s** 判定命令超时（500ms 门限），自行封锁 PWM，母线/电流/占空比归零                                            |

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
6 组帧，用 Python 独立解码再重新编码，要求逐字节还原。

```
$ matlab -batch verify_protocol      && python tools/check_protocol.py simulink/out/frames.txt
通过 7，失败 0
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

需要 MATLAB R2022a + Simulink（本机为 R2022a，PID Controller 用离散 1ms）。

```matlab
cd simulink
run_joint_model          % 建模 + 跑三场景 + 出图 + 导 CSV
```

只想重建模型：

```matlab
build_joint_model        % 生成 bms_dcdc_joint.slx
```

模型是**脚本生成**的，不是手工拖出来的。理由很实际：参数一改就要重画一遍是人力的浪费，  
而且手工模型没法进版本库 diff。

---

## 模型结构

```
Clock/Rload/Icharger/BMS_alive                            ← 场景输入
        │
   ┌────▼─────────┐   ┌──────────┐   ┌────────┐
   │  PowerStage  │──▶│  BMSCore │──▶│  CanRx │
   │ 平均化拓扑    │   │ 保护+降额 │   │ 解帧+超时│
   │ +13S LFP电池 │   │ +打包帧   │   │ 看门狗   │
   └────▲─────────┘   └──────────┘   └───┬────┘
        │  D                               │ en / 电流限值 / Vref
   ┌────┴─────┐   ┌────────┐              │
   │ PI_Voltage│◀──│ Vref_err│◀─────────────┘
   └──────────┘   └────────┘
```

| 模块           | 端口                                                         | 说明                                 |
| ------------ | ---------------------------------------------------------- | ---------------------------------- |
| `PowerStage` | in: D, en, i_src, soc, vbat, Rload, Ts, ilim_chg, ilim_dsg | 平均化四开关拓扑 + 电池。**限流靠钳位占空比**，不靠削参考电压 |
| `BMSCore`    | in: soc, vbat, ibat, t, alive_cmd                          | 保护/降额 → Vref → 打包 8 字节帧            |
| `CanRx`      | in: frame, t, Ts                                           | 校验 CRC、解帧、alive 停走判超时 → en/Vref/限值 |
| `PI_Voltage` | 离散 PID，P=0.005，I=1.5，限幅 0–0.9，clamping 抗饱和                 | 电压外环                               |

四个 `Unit Delay` 打断代数环，物理含义就是"本周期采样、下周期参与控制"，真实固件也是这个节拍。

---

## 建模过程中改掉的四个错误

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
   降到 P=0.005 才稳。

---

## 已验证 / 未验证

**已验证**

- 协议编解码：MATLAB 与 Python 逐字节一致（6 个工况 + CRC 标准校验值 0x4B）
- 三场景闭环仿真可复现，稳态数字与手算吻合
- 失效安全超时在正确时刻（60.6s）触发

**未做 / 有边界**

- **开关级模型还没建**。当前功率级是平均化模型——系统级问题（SOC 掉 1% 占空比怎么变）  
  时间常数在百秒量级，逐开关仿真要 1e-7 步长跑几百秒，不现实。  
  但**拓扑与四路门极时序、死区**必须另有开关级验证，这一步还没做，  
  下一节给出现成路线。
- 电池是 OCV 查表 + 安时积分 + 内阻，没有 RC 极化环节，也没有温升。
- 协议在仿真里是**函数调用**，没有真的跑 CAN 报文（没有硬件在环）。
- 固件侧只交付了协议规格，没有改 `bms-node` 的代码，也没有编译验证  
  （本机无 gcc / MSVC，`make test` 跑不了）。

---

## 下一步：开关级验证

`refs/firmware/STM32CubeF3` 里的两个例程是现成的对照：

- `HRTIM_BuckBoost` / `HRTIM_BuckBoost_AN4449`：互补输出、死区配置、FAULT 引脚硬件关断
- `refs/firmware/stm32-dc-dc/Core/Src/dc_dc.c`：PI 实现与 ADC 触发跟 PWM 同步

开关级模型建议这样搭（本机已确认 `sps_lib` 下这些块可用）：

| 用途   | 实际块路径（探明，非猜测）                                                                           |
| ---- | --------------------------------------------------------------------------------------- |
| 直流源  | `sps_lib/Sources/DC Voltage Source`                                                     |
| 开关管  | `sps_lib/Power Electronics/Mosfet`                                                      |
| 无源件  | `sps_lib/Passives/Series RLC Branch`                                                    |
| 测量   | `sps_lib/Sensors and Measurements/Voltage Measurement`                                  |
| PWM  | `sps_lib/Power Electronics/Power Electronics Control/PWM Generator (DC-DC)`（参数 Fsw, Ts） |
| 求解配置 | `sps_lib/powergui`                                                                      |

建议 20kHz、步长 1e-7、跑 10~20ms 窗口看四路门极时序、死区与电感电流纹波，  
再与 `refs/simulink/bidirectional-dcdc-solar/bidirection_buck_boost.slx` 的波形对照。
