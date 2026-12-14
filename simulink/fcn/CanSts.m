function frame = CanSts(vbus, ibus, duty, t)
%CAN_STS DC-DC 侧状态帧发送：10 Hz，8 字节，布局见 docs/can_protocol.md 第 4 节。
%
% 与 tools/can_codec.py:pack_sts 逐字节一致：
%   b0 state(高4) + alive(低4)
%   b1..b2 vbus  uint16 大端，0.1 V/LSB
%   b3..b4 ibus  int16  大端，0.1 A/LSB（正 = 输出）
%   b5     duty  uint8，0.4 %/LSB
%   b6     fault 位掩码
%   b7     CRC-8/SAE-J1850（覆盖 b0..b6）

STS_RUN = 2;
DUTY_LSB = 0.4;

persistent next_t alive f
if isempty(next_t)
    next_t = t;
    alive  = 0;
    f      = zeros(8, 1, 'uint8');
end

if t >= next_t - 1e-9
    alive = mod(alive + 1, 16);

    vb = uint16(round(min(max(vbus, 0), 6553.5) * 10));
    ib = typecast(int16(round(min(max(ibus, -3276.8), 3276.7) * 10)), 'uint16');
    du = uint8(min(max(round(duty / DUTY_LSB), 0), 255));

    f = zeros(8, 1, 'uint8');
    f(1) = bitor(bitshift(uint8(STS_RUN), 4), uint8(alive));
    f(2) = uint8(bitshift(vb, -8));
    f(3) = uint8(bitand(vb, uint16(255)));
    f(4) = uint8(bitshift(ib, -8));
    f(5) = uint8(bitand(ib, uint16(255)));
    f(6) = du;
    f(7) = uint8(0);
    f(8) = crc8_pack(f(1:7));

    next_t = next_t + 0.1;
end

frame = reshape(f, 8, 1);
end

function c = crc8_pack(bytes)
c = uint8(255);
for i = 1:numel(bytes)
    c = bitxor(c, bytes(i));
    for k = 1:8
        if bitand(c, uint8(128)) ~= 0
            c = bitxor(bitshift(c, 1), uint8(29));
        else
            c = bitshift(c, 1);
        end
    end
end
c = bitxor(c, uint8(255));
end
