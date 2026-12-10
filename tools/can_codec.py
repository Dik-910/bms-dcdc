"""BMS <-> 四开关 DC-DC 的 CAN 编解码参考实现。

这份 Python 是**基准**：MATLAB 仿真与固件 C 实现都必须与它逐字节一致。
规格见 docs/can_protocol.md。
"""

from __future__ import annotations

# ---------------------------------------------------------------- CRC-8/SAE-J1850

def crc8_j1850(data: bytes) -> int:
    crc = 0xFF
    for b in data:
        crc ^= b
        for _ in range(8):
            if crc & 0x80:
                crc = ((crc << 1) ^ 0x1D) & 0xFF
            else:
                crc = (crc << 1) & 0xFF
    return crc ^ 0xFF


# ---------------------------------------------------------------- 命令帧 BMS -> DC-DC

ID_CMD = 0x18FF0020      # 目标 DC-DC (SA=0x20)
ID_STS = 0x18FF0010      # 目标 BMS    (SA=0x10)

MODE_STOP, MODE_BUCK, MODE_BOOST, MODE_MIX = 0, 1, 2, 3


def pack_cmd(mode: int, alive: int, ilim_chg_a: float, ilim_dsg_a: float,
             vref_v: float, prot: int) -> bytes:
    """打包 8 字节命令帧。返回的最后一字节是 CRC。"""
    b = bytearray(8)
    b[0] = ((mode & 0x0F) << 4) | (alive & 0x0F)
    chg = int(round(ilim_chg_a * 10))
    dsg = int(round(ilim_dsg_a * 10))
    b[1] = (chg >> 8) & 0xFF
    b[2] = chg & 0xFF
    b[3] = (dsg >> 8) & 0xFF
    b[4] = dsg & 0xFF
    b[5] = int(round(vref_v * 2)) & 0xFF
    b[6] = prot & 0xFF
    b[7] = crc8_j1850(bytes(b[:7]))
    return bytes(b)


def unpack_cmd(frame: bytes) -> dict:
    """解析命令帧；CRC 错返回 {'ok': False}。"""
    if len(frame) != 8:
        return {"ok": False, "reason": "dlc"}
    if crc8_j1850(frame[:7]) != frame[7]:
        return {"ok": False, "reason": "crc"}
    chg = (frame[1] << 8) | frame[2]
    dsg = (frame[3] << 8) | frame[4]
    return {
        "ok": True,
        "mode": (frame[0] >> 4) & 0x0F,
        "alive": frame[0] & 0x0F,
        "ilim_chg": chg / 10.0,
        "ilim_dsg": dsg / 10.0,
        "vref": frame[5] / 2.0,
        "prot": frame[6],
    }


# ---------------------------------------------------------------- 状态帧 DC-DC -> BMS

def pack_sts(state: int, alive: int, vbus_v: float, ibus_a: float,
             duty_pct: float, fault: int) -> bytes:
    b = bytearray(8)
    b[0] = ((state & 0x0F) << 4) | (alive & 0x0F)
    vb = int(round(vbus_v * 10))
    b[1] = (vb >> 8) & 0xFF
    b[2] = vb & 0xFF
    ib = int(round(ibus_a * 10))
    if ib < 0:
        ib += 1 << 16
    b[3] = (ib >> 8) & 0xFF
    b[4] = ib & 0xFF
    b[5] = int(round(duty_pct / 0.4)) & 0xFF
    b[6] = fault & 0xFF
    b[7] = crc8_j1850(bytes(b[:7]))
    return bytes(b)


def unpack_sts(frame: bytes) -> dict:
    if len(frame) != 8:
        return {"ok": False, "reason": "dlc"}
    if crc8_j1850(frame[:7]) != frame[7]:
        return {"ok": False, "reason": "crc"}
    vb = (frame[1] << 8) | frame[2]
    ib = (frame[3] << 8) | frame[4]
    if ib >= 1 << 15:
        ib -= 1 << 16
    return {
        "ok": True,
        "state": (frame[0] >> 4) & 0x0F,
        "alive": frame[0] & 0x0F,
        "vbus": vb / 10.0,
        "ibus": ib / 10.0,
        "duty": frame[5] * 0.4,
        "fault": frame[6],
    }


def hexs(b: bytes) -> str:
    return " ".join(f"{x:02X}" for x in b)


if __name__ == "__main__":
    # 自检：用 CRC-8/SAE-J1850 的标准校验值核对算法本身
    check = crc8_j1850(b"123456789")
    print(f"CRC8('123456789') = 0x{check:02X}  (标准校验值 0x4B)")
    assert check == 0x4B, "CRC 算法与标准不符"
    print(f"CRC8([0]*7)       = 0x{crc8_j1850(bytes(7)):02X}")

    f = pack_cmd(MODE_BOOST, 5, 100.0, 200.0, 60.0, 0x02)
    print("CMD  :", hexs(f))
    print("   ->", unpack_cmd(f))

    s = pack_sts(2, 1, 60.1, 3.3, 27.5, 0x00)
    print("STS  :", hexs(s))
    print("   ->", unpack_sts(s))

    # CRC 必须能抓住单比特错误
    bad = bytearray(f)
    bad[2] ^= 0x01
    assert not unpack_cmd(bytes(bad))["ok"]
    print("单比特翻转被拒绝: OK")
