"""跨语言核对：读取 MATLAB 产出的帧，用 Python 参考实现解码后重新编码。

只要 Python 重编码的字节与 MATLAB 的原始字节完全一致，就说明两端的
字段布局、缩放因子、字节序、CRC 全部对齐。
"""

import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from can_codec import crc8_j1850, unpack_cmd, pack_cmd, hexs  # noqa: E402


def main(path: Path) -> int:
    print(f"读取 {path}")
    ok = bad = 0
    for line in path.read_text(encoding="utf-8").splitlines():
        line = line.strip()
        if not line:
            continue
        name, rest = line.split(None, 1)
        head = rest.split("|")[0].strip()

        if name == "crc_check":
            got = int(head, 16)
            status = "OK" if got == 0x4B else "FAIL"
            print(f"  {name:10s} CRC8('123456789')=0x{got:02X} {status}")
            ok += got == 0x4B
            bad += got != 0x4B
            continue

        frame = bytes(int(x, 16) for x in head.split())
        d = unpack_cmd(frame)
        if not d["ok"]:
            print(f"  {name:10s} {hexs(frame)}  <-- CRC 校验失败 ({d.get('reason')})")
            bad += 1
            continue

        # 用解出来的字段重新编码，必须逐字节还原
        again = pack_cmd(d["mode"], d["alive"], d["ilim_chg"],
                         d["ilim_dsg"], d["vref"], d["prot"])
        same = again == frame
        ok += same
        bad += not same
        flag = "OK" if same else f"FAIL 重编码={hexs(again)}"
        print(f"  {name:10s} {hexs(frame)}  mode={d['mode']} "
              f"chg={d['ilim_chg']:5.1f}A dsg={d['ilim_dsg']:5.1f}A "
              f"vref={d['vref']:5.1f}V prot=0x{d['prot']:02X}  {flag}")

    print(f"\n通过 {ok}，失败 {bad}")
    return 0 if bad == 0 else 1


if __name__ == "__main__":
    p = Path(sys.argv[1]) if len(sys.argv) > 1 else Path("simulink/out/frames.txt")
    raise SystemExit(main(p))
