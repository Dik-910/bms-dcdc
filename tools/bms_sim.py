#!/usr/bin/env python3
"""BMS 侧 CAN 模拟器：按 `DC_CMD` 发命令，收 `DC_STS` 并解码。

这个脚本存在的意义是把「BMS 逻辑」和「DCDC 固件」拆到两台进程里，用真实
CAN 帧对话，而不是像 Simulink 联合仿真那样在同一个模型里直连信号。

三种用法：

    # 1. 不接硬件，只验证编解码与 CRC
    python tools/bms_sim.py --self-test

    # 2. 接 USB-CAN（先装 python-can：pip install python-can）
    python tools/bms_sim.py --interface pcan --channel PCAN_USBBUS1

    # 3. Linux 上用 vcan0 做纯软件的端到端
    sudo modprobe vcan && sudo ip link add dev vcan0 type vcan && sudo ip link set up vcan0
    python tools/bms_sim.py --interface socketcan --channel vcan0

DBC 文件是 docs/bms_dcdc.dbc，可以直接给 can-studio / PCAN-View / candump 用。
"""

import argparse
import csv
import sys
import threading
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from can_codec import (ID_CMD, ID_STS, crc8_j1850, pack_cmd, pack_sts,  # noqa: E402
                       unpack_cmd, unpack_sts)

# 与 firmware/core/fsbb_ctrl.h 一致，避免两边各写一套常量
MODE_STOP, MODE_BUCK, MODE_BOOST, MODE_MIX = 0, 1, 2, 3
ENTER_H, EXIT_H = 1.5, 3.0


class ModeLatch:
    """Vref/Vbat 回差判决，和 BMSCore.m / fsbb_ctrl.c 同一套规则。"""

    def __init__(self, vbat):
        self.vbat = vbat
        self.mode = MODE_MIX

    def update(self, vref):
        vbat = self.vbat
        if self.mode == MODE_BUCK:
            self.mode = MODE_MIX if vref > vbat - EXIT_H else MODE_BUCK
        elif self.mode == MODE_BOOST:
            self.mode = MODE_MIX if vref < vbat + EXIT_H else MODE_BOOST
        else:
            if vref < vbat - ENTER_H:
                self.mode = MODE_BUCK
            elif vref > vbat + ENTER_H:
                self.mode = MODE_BOOST
        return self.mode


def parse_profile(text):
    """`60:1,24:1,12:0.5` -> [(vref, seconds), ...]；最后一个点持续到结束。"""
    out = []
    for item in text.split(","):
        vref, secs = item.split(":")
        out.append((float(vref), float(secs)))
    return out


def cmd_frame(latch, vref, alive, ilim_a=8.0):
    mode = latch.update(vref)
    return pack_cmd(mode, alive & 0xF, ilim_a, ilim_a, vref, 0x00), mode


def self_test():
    latch = ModeLatch(48.0)
    frame, mode = cmd_frame(latch, 60.0, 5)
    assert len(frame) == 8
    assert crc8_j1850(frame[:7]) == frame[7]
    print(f"DC_CMD vref=60 mode={mode}: {frame.hex(' ')}  crc=0x{frame[7]:02X}")
    sts = bytes([0x21, 0x02, 0x57, 0x00, 0x21, 0x7D, 0x00, 0x00])
    sts = sts[:7] + bytes([crc8_j1850(sts[:7])])
    d = unpack_sts(sts)
    print("DC_STS decoded:", d)
    assert d["ok"] and abs(d["vbus"] - 59.9) < 0.01 and d["state"] == 2
    print("self-test OK")


class DemoPeer(threading.Thread):
    """同进程的假 DCDC：只用于 `--demo-peer`，让整条链路不接硬件也能跑通。"""

    daemon = True

    def __init__(self, interface, channel, bitrate):
        super().__init__()
        import can
        self.bus = can.interface.Bus(interface=interface, channel=channel, bitrate=bitrate)
        self.alive = 0

    def run(self):
        import can
        while True:
            msg = self.bus.recv(timeout=0.2)
            if msg is None or msg.arbitration_id != ID_CMD:
                continue
            d = unpack_cmd(bytes(msg.data))
            if not d["ok"]:
                continue
            vbus = d["vref"] * 0.99          # 假装跟得很好，便于核对解码
            sts = pack_sts(2, self.alive, vbus, 3.3, 50.0, 0x00)
            self.bus.send(can.Message(arbitration_id=ID_STS, data=sts,
                                      is_extended_id=True))
            self.alive = (self.alive + 1) & 0xF


class BusRunner:
    def __init__(self, args):
        import can  # 只有真正接总线时才要求 python-can

        self.args = args
        self.bus = can.interface.Bus(
            interface=args.interface, channel=args.channel, bitrate=args.bitrate
        )
        self.period = args.period
        self.alive = 0
        self.vbat = args.vbat
        self.latch = ModeLatch(args.vbat)
        self.stats = {"sent": 0, "sts": 0, "crc_bad": 0, "last_sts": None,
                      "alive_freeze": 0, "last_sts_alive": None, "rows": []}

    def run(self):
        profile = parse_profile(self.args.profile)
        t0 = time.monotonic()
        deadline = t0 + self.args.duration
        # 按 profile 预生成 (start_time, vref)
        steps, acc = [], 0.0
        for vref, secs in profile:
            steps.append((acc, vref))
            acc += secs
        next_send = t0
        last_report = 0.0
        while time.monotonic() < deadline:
            now = time.monotonic()
            t = now - t0
            idx = 0
            for i, (start, _) in enumerate(steps):
                if t >= start:
                    idx = i
            vref = steps[idx][1]
            mode = self.latch.mode
            if now >= next_send:
                frame, mode = cmd_frame(self.latch, vref, self.alive)
                self.bus.send(_msg(frame))
                self.stats["sent"] += 1
                if self.args.verbose:
                    print(f"{t:7.3f}s TX vref={vref:5.1f} mode={mode} alive={self.alive}")
                self.alive = (self.alive + 1) & 0xF
                next_send += self.period
            msg = self.bus.recv(timeout=max(0.0, min(0.02, next_send - now)))
            if msg is not None and (msg.arbitration_id & 0x1FFFFFFF) == ID_STS:
                self._on_sts(msg, t)
            if now - last_report >= 1.0:
                self._report(t, vref, mode)
                last_report = now
        self._finish()

    def _on_sts(self, msg, t):
        d = unpack_sts(bytes(msg.data))
        self.stats["sts"] += 1
        if not d["ok"]:
            self.stats["crc_bad"] += 1
            return
        if self.stats["last_sts_alive"] == d["alive"] and d["alive"] != 0:
            self.stats["alive_freeze"] += 1
        self.stats["last_sts_alive"] = d["alive"]
        self.stats["last_sts"] = (t, d)
        self.stats["rows"].append((round(t, 3), d["state"], d["vbus"], d["ibus"],
                                   d["duty"], d["fault"], d["alive"]))
        if self.args.verbose:
            print(f"{t:7.3f}s RX state={d['state']} vbus={d['vbus']:6.2f} "
                  f"ibus={d['ibus']:6.2f} duty={d['duty']:5.1f}% fault=0x{d['fault']:02X}")

    def _report(self, t, vref, mode):
        last = self.stats["last_sts"]
        if last is None:
            print(f"{t:7.1f}s vref={vref:5.1f} mode={mode}  no DC_STS yet "
                  f"(sent={self.stats['sent']})")
            return
        td, d = last
        age = t - td
        flag = " TIMEOUT" if age > 0.5 else ""
        print(f"{t:7.1f}s vref={vref:5.1f} mode={mode}  sts: state={d['state']} "
              f"vbus={d['vbus']:6.2f} ibus={d['ibus']:6.2f} "
              f"duty={d['duty']:5.1f}% age={age*1000:4.0f}ms{flag}")

    def _finish(self):
        s = self.stats
        print(f"\nsent={s['sent']} sts={s['sts']} crc_bad={s['crc_bad']} "
              f"alive_freeze={s['alive_freeze']}")
        if self.args.csv and s["rows"]:
            with open(self.args.csv, "w", newline="", encoding="utf-8") as f:
                w = csv.writer(f)
                w.writerow(["t", "state", "vbus_v", "ibus_a", "duty_pct", "fault", "alive"])
                w.writerows(s["rows"])
            print("csv:", self.args.csv)
        self.bus.shutdown()


def _msg(frame, is_extended=True):
    import can
    return can.Message(arbitration_id=ID_CMD, data=frame, is_extended_id=is_extended)


def main():
    p = argparse.ArgumentParser(description="BMS side DC_CMD simulator / DC_STS decoder")
    p.add_argument("--self-test", action="store_true", help="只验证编解码，不需要 CAN 硬件")
    p.add_argument("--interface", default="socketcan",
                   help="python-can 接口名：socketcan / pcan / vector / virtual ...")
    p.add_argument("--channel", default="vcan0")
    p.add_argument("--bitrate", type=int, default=500000)
    p.add_argument("--vbat", type=float, default=48.0)
    p.add_argument("--period", type=float, default=0.1, help="DC_CMD 周期，协议 100 ms")
    p.add_argument("--duration", type=float, default=10.0)
    p.add_argument("--profile", default="60:1,24:1,12:1,42:1,60:1",
                   help="vref:秒 列表，例如 60:1,24:1,12:1,42:1,60:1")
    p.add_argument("--csv", help="把收到的状态帧写成 CSV")
    p.add_argument("--demo-peer", action="store_true",
                   help="同进程起一个假 DCDC，便于没有硬件时演示（virtual 接口）")
    p.add_argument("--verbose", action="store_true")
    args = p.parse_args()

    if args.self_test:
        self_test()
        return
    if args.demo_peer:
        DemoPeer(args.interface, args.channel, args.bitrate).start()
        time.sleep(0.2)   # 让 peer 先挂到总线上
    BusRunner(args).run()


if __name__ == "__main__":
    main()
