function [en, mode, ilim_chg, ilim_dsg, vref, alive, timeout] = CanRx(frame, t, ts)
%CAN_RX DC-DC slave side: parse command frame + command-freshness watchdog.
%
% Fail-safe design point (the "what if the BMS hangs" question):
%   Freshness is NOT "did a frame arrive", it is "is the alive counter still
%   moving". If the BMS application hangs while its CAN TX interrupt keeps
%   running, frames still arrive and a plain receive-timeout never fires.
%   Watching the counter stall is what actually catches it.
%
% Matches docs/can_protocol.md section 5 and tools/can_codec.py:unpack_cmd.
%
% NOTE: keep this file ASCII-only (see bms_core.m header).

HB_TIMEOUT = 0.5;         % 500 ms, tolerates 4 lost frames at 100 ms period

persistent last_ctr last_change seen
if isempty(last_ctr)
    last_ctr    = -1;
    last_change = -1e9;
    seen        = false;
end

mode     = 0;
ilim_chg = 0;
ilim_dsg = 0;
vref     = 0;

crc_ok = crc8_unpack(frame(1:7)) == frame(8);
if crc_ok
    b0       = frame(1);
    ctr      = double(bitand(b0, uint8(15)));
    mode     = double(bitshift(b0, -4));
    ilim_chg = double(bitor(bitshift(uint16(frame(2)), 8), uint16(frame(3)))) / 10;
    ilim_dsg = double(bitor(bitshift(uint16(frame(4)), 8), uint16(frame(5)))) / 10;
    vref     = double(frame(6)) / 2;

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

alive = last_ctr;

% Timeout forces shutdown; a commanded STOP also shuts down.
if timeout || mode == 0
    en   = 0;
    vref = 0;
else
    en = 1;
end
end

function c = crc8_unpack(bytes)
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
