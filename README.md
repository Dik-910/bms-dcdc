# BMS + 双向四开关 Buck-Boost 协同控制系统

[![CI](https://github.com/Dik-910/bms-dcdc/actions/workflows/ci.yml/badge.svg)](https://github.com/Dik-910/bms-dcdc/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/Dik-910/bms-dcdc?display_name=tag)](https://github.com/Dik-910/bms-dcdc/releases)

一个 BMS 与双向四开关 Buck-Boost（FSBB）DC-DC 的联合控制工程：BMS 通过 CAN 下发电压/电流包络，DC-DC 自主完成模式选择、闭环控制与 PWM 生成，并在通信失效时安全停机。

覆盖从系统仿真到可移植固件的完整链路：

- **系统级联调**：平均值模型联合仿真，验证 BMS 限流、CAN 帧级通信、充放电与动态母线场景
- **开关级仿真**：在四开关模型上以代码实现 PI + PWM，支持 Vref 自动模式切换
- **两级降压**：3.3 V / 5 V 采用 12 V 中间母线 + 二级同步 Buck，6–11 V 仍由 FSBB 直出
- **固件实现**：主机可测的 C 控制律（单级 + 两级），附 STM32F334 HRTIM/ADC/CAN 参考端口
- **工程保障**：Python 协议逐字节校验、GitHub Actions 持续集成、带源码包的正式 Release

## 系统架构

```
┌──────────────┐    CAN 2.0B, 100 ms      ┌─────────────────────────┐
│   BMS 节点   │ ──────────────────────▶ │   DC-DC 控制器           │
│ 采样/SOC/保护 │  0x18FF0020 命令帧       │ 模式选择 + PI + PWM      │
│              │ ◀────────────────────── │ 四开关半桥驱动           │
└──────────────┘  0x18FF1020 状态帧        └───────────┬─────────────┘
                                                       │
                                            ┌──────────▼───────────┐
                                            │ 四开关 Buck-Boost    │
                                            │ 48 V 侧 ↔ 12–60 V 侧 │
                                            │ + 二级同步 Buck      │
                                            └──────────────────────┘
```

BMS 只负责下发包络（目标母线电压、充放电限流、保护位），具体工作在 Buck、Boost 还是混合模式由 DC-DC 侧根据目标电压 `Vref` 自主决定。

## 快速开始

环境：MATLAB R2024b + Simulink、Python 3、可选 MinGW gcc（编译 C 测试）。

### 1. 系统级联合仿真

```matlab
cd simulink
run_joint_model      % 跑 A/B/C/D/E 五场景，出图并导出 CSV
```

产物位于 `simulink/out/`：`A_discharge`、`B_charge`、`C_hb_loss`、`D_vref_step`、`E_cascade` 的 CSV 与 PNG。

### 2. 协议一致性

```matlab
cd simulink
verify_protocol      % 生成 out/frames.txt
```

```bash
python tools/check_protocol.py simulink/out/frames.txt
# 通过 10，失败 0
```

### 3. 开关级模型

```matlab
cd simulink
build_fsbb_auto      % 单级：从 FSBB.slx 生成 fsbb_vref_auto.slx
probe_steps          % Vref 阶梯 60→24→12→42→60 V

build_cascade_sw     % 级联：生成 fsbb_cascade_sw.slx
probe_casc_sw        % 60/24/12/5/3.3 V 五点验证
probe_casc_vstep     % 12→9→6→5→3.3→10 V 自动切换
```

打开 `fsbb_vref_auto.slx` 或 `fsbb_cascade_sw.slx`，双击 `vref` 常数块修改目标电压（12–60 V），点 Run 即可。`fsbb_cascade_sw.slx` 已手工排版，默认不要重建；改过 `simulink/fcn/*.m` 后用 `sync_model_code` 同步代码。

### 4. 固件主机自测

```bash
cd firmware
make test                    # 单级 + 两级：闭环、心跳失效、旁路、OCP、CAN
make arm CUBEF3=/path/to/STM32CubeF3   # 交叉编译到 STM32F334，需 ARM 工具链
```

Windows 下若无 `make`，可用 `mingw32-make test`，并确保 gcc 所在目录在 `PATH` 中。

### 5. C 控制律自测

```bash
gcc -O2 -std=c99 -Wall -o tools/fsbb_ctrl_test.exe \
    simulink/csrc/fsbb_ctrl.c tools/fsbb_ctrl_test.c -Isimulink/csrc
./tools/fsbb_ctrl_test
```

## 仓库结构

```
bms-dcdc/
├── docs/                 协议、调参指南与技术说明
├── tools/                协议编解码、BMS CAN 模拟器、C 控制律测试
├── simulink/             系统级/开关级 Simulink 模型与验证脚本
│   ├── fcn/              模式选择、PI、门极与二级 Buck 控制律
│   ├── csrc/             控制律 C 实现
│   └── out/              仿真波形与数据
├── firmware/             可移植 C 固件
│   ├── core/             单级/两级控制律、调度与旁路状态机
│   ├── port/host/        主机开关级对象与虚拟 CAN
│   ├── port/stm32f334/   HRTIM + ADC + bxCAN 参考端口
│   └── test/             主机测试
└── .github/workflows/    CI 与 Release 自动化
```

## 文档

- [技术说明](docs/技术说明.md)：三层联调方式、控制设计、验证结果与失效安全
- [CAN 协议规范](docs/can_protocol.md) 与 [DBC 文件](docs/bms_dcdc.dbc)
- [调参指南](docs/调参指南.md)：参数位置、PI/PWM 整定、模式切换与选型说明
- [固件说明](firmware/README.md) 与 [STM32F334 端口说明](firmware/port/stm32f334/README.md)

## 版本发布

[Releases](https://github.com/Dik-910/bms-dcdc/releases) 中的 `vX.Y.Z` 是项目对外发布的正式版本包。推送 `v*` 标签会触发 Release 工作流，自动运行固件测试、打包源码并附加测试日志与校验文件：

```bash
git tag -a v0.6.0 -m "release: ..."
git push origin v0.6.0
```

小修改和文档更新直接提交 `main`；控制律、模型接口或固件行为有较大更新时再打标签发版。

## 参考与致谢

- [TI SLYT765: Multimode control for a four-switch buck-boost converter](https://www.ti.com/cn/lit/an/slyt765/slyt765.pdf)
  —— Buck/Boost/Buck-Boost 三模式与边界平滑切换
- [TI PMP23421](https://www.ti.com.cn/tool/zh-cn/PMP23421) —— GaN 四开关、峰值电流模式
- [IEEE: Dual-Peak Current Control for Four-Switch Buck-Boost](https://xplorestaging.ieee.org/ielx8/8782709/10366862/10717453.pdf?arnumber=10717453)
- [TI US9088211](https://patentimages.storage.googleapis.com/dd/89/92/481971b47ccd46/US9088211.pdf) —— 电感充放电时间超限的过渡切换
- `gemesa/stm32-dc-dc`、`Anmol-G-K/bidirectional-dcdc-solar`、
  `mohammadrezwankhan/matlab-simulink-energy-lab` —— 建模与固件写法参考
