# csrc — 控制律的 C 版本

`fsbb_ctrl.c` 与 `simulink/fcn/Supervisor.m` + `GateGenFSBB.m` 是同一套逻辑：

- `fsbb_ctrl_step()`：按 `Vref` 与 `Vin` 的电压比判 BUCK/BOOST/MIX，PI + 前馈出占空比
- `fsbb_ctrl_gates()`：150 kHz、200 ns 死区，输出 4 路门极
- 分模式积分增益：BUCK/MIX 用 `Ki=8`，BOOST 用 `KiB=2.5`（RHP 零点）
- 电流限幅：`iL > 8 A` 时占空比回调，`vout < Vin-4` 先走 BUCK 防上电冲击

## 在主机上编译验证

```bash
export PATH="/d/dsy/Clion/CLion 2025.1/bin/mingw/bin:$PATH"
gcc -O2 -std=c99 -Wall -o tools/fsbb_ctrl_test.exe \
    simulink/csrc/fsbb_ctrl.c tools/fsbb_ctrl_test.c -Isimulink/csrc
./tools/fsbb_ctrl_test
```

`tools/fsbb_ctrl_test.c` 用一个简化的功率级（一阶 RC）跑 Vref 阶梯，
打印每一段的稳态电压、占空比、模式以及门极真值表。

## 上 MCU 前还要做的

1. 把 `fsbb_ctrl_step()` 的浮点版换成定点（Q15 或 IQmath），并核对 PI 饱和/回算。
2. 电流采样：现在用模型里的平均电感电流，真实固件需要 ADC 触发点与 PWM 中心对齐。
3. 保护：C 版只有电压环与占空比限幅，过流/过压/过温的硬件比较器关断尚未接。
