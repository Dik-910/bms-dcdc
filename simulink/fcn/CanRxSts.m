function [vbus, ibus, duty, state, fault, timeout] = CanRxSts(b0, b1, b2, b3, b4, b5, b6, b7, t)
%CAN_RX_STS BMS 侧解析状态帧 + 链路新鲜度判断。
%
% 从机 100 ms 发一帧；BMS 这边用"alive 是否还在动"判断从机是否还活着，
% 而不是只看"有没有收到帧"——从机 CAN 外设挂死但邮箱还在重发时，
% 后者会误判为正常。
%
% 输入是拆开的 8 个字节（模型里用 Demux 拆），不是向量：MATLAB Function
% 模块对"向量输入 + reshape"的尺寸推断不稳定，拆成标量最省事。

HB_TIMEOUT = 0.5;

persistent last_ctr last_change seen
if isempty(last_ctr)
    last_ctr    = -1;
    last_change = -1e9;
    seen        = false;
end

vbus  = 0;
ibus  = 0;
duty  = 0;
state = 0;
fault = 0;

crc_ok = crc8_pack([b0 b1 b2 b3 b4 b5 b6]) == b7;
if crc_ok
    ctr   = double(bitand(b0, uint8(15)));
    state = double(idivide(b0, uint8(16)));

    vb = bitor(bitshift(uint16(b1), 8), uint16(b2));
    vbus = double(vb) / 10;

    ib = double(bitor(bitshift(uint16(b3), 8), uint16(b4)));
    if ib >= 32768
        ib = ib - 65536;
    end
    ibus = ib / 10;

    duty  = double(b5) * 0.4;
    fault = double(b6);

    if ~seen || ctr ~= last_ctr
        last_ctr    = ctr;
        last_change = t;
        seen        = true;
    end
end

if ~seen
    timeout = true;
else
    timeout = (t - last_change) > HB_TIMEOUT;
end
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
