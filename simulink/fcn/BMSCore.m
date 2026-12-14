function [ilim_chg, ilim_dsg, vref, alive, prot, frame, mode] = BMSCore(soc, vbat, ibat, t, alive_cmd, vref_cmd)
%BMS_CORE BMS protection/derating -> dynamic Vref -> CAN command frame.
%
% vref_cmd is the bus voltage requested by the upper computer (CAN byte b5).
% The BMS does not pick the converter's internal PI or mode by itself; it
% clamps the request into the pack's safe envelope and reports the conversion
% mode implied by Vref vs Vbat. The DC-DC slave still owns the local mode
% decision and the PI gains (see Ctrl.m).
%
% Mode is VOLTAGE-RATIO based, not power-direction based:
%   BUCK  Vref < Vbat - hyst   (bus below pack)
%   BOOST Vref > Vbat + hyst   (bus above pack)
%   MIX   |Vref - Vbat| <= hyst (four-switch transition band)
% A 42 V pack on a 60 V bus is BOOST both when discharging and when the
% charger pushes current backwards through the same stage. Charging at 12 V
% would be BOOST too (12 -> 42). Tying the mode to charge/discharge direction,
% as the first version did, cannot express a bus below the pack voltage.
%
% Byte layout identical to docs/can_protocol.md section 3 and to
% tools/can_codec.py:pack_cmd, verified by tools/check_protocol.py.
%
% Two design points that are easy to get wrong, and both bit me during bring-up:
%
% 1) Power direction must be LATCHED WITH A DEADBAND, not read from the sign of
%    ibat. When the converter stops, ibat crosses zero; reading its sign flips the
%    direction, which selects the other branch's limit, which restarts the
%    converter -> a sustained limit cycle. A 0.5 A deadband with a latched flag
%    is stable, and it is what the firmware does too.
%
% 2) Over-charge / over-discharge trips need HYSTERESIS. Without it, SOC hovering
%    on the threshold chatters the command between RUN and STOP.
%
% NOTE: keep this file ASCII-only (see note in PowerStage.m).

N_CELL        = 13;     % 13 series cells
VC_OV         = 3.65;   % cell over-voltage threshold (V)
I_CHG_MAX     = 10;     % full-scale charge limit (A)
I_DSG_MAX     = 20;     % full-scale discharge limit (A)
VREF_MAX      = 127.5;  % b5 is uint8 at 0.5 V/LSB
MODE_HYST     = 1.5;    % V, BUCK/BOOST -> MIX boundary
MODE_HYST_W   = 3.0;    % V, MIX -> BUCK/BOOST release (wider = no chatter)
SOC_OV        = 0.95;   % over-charge trip
SOC_UV        = 0.10;   % over-discharge trip
SOC_DERATE    = 0.15;   % derating starts here
SOC_DERATE_LO = 0.11;   % derating floor reached here
I_DSG_FLOOR   = 4;      % floor (A): keeps SOC falling linearly so the 10% trip
                        % is actually reached instead of approached asymptotically
DIR_DEADBAND  = 0.5;    % A
SOC_HYST      = 0.01;   % trip release hysteresis

persistent alive_ctr dir_chg ov_lat uv_lat mode_lat
if isempty(alive_ctr)
    alive_ctr = 0;
    dir_chg   = 0;      % 0 = discharging, 1 = charging
    ov_lat    = 0;
    uv_lat    = 0;
    mode_lat  = 0;      % 0 = not chosen yet
end

% ---- requested bus voltage, quantized to the CAN b5 resolution ----
vref_q = min(max(vref_cmd, 0), VREF_MAX);
vref_q = round(vref_q * 2) / 2;

vcell = vbat / N_CELL;

% ---- power direction, latched with a deadband ----
if ibat < -DIR_DEADBAND
    dir_chg = 1;
elseif ibat > DIR_DEADBAND
    dir_chg = 0;
end

% ---- protection latches with hysteresis ----
% Release requires BOTH SOC and cell voltage back in range. Releasing on SOC
% alone clears a latch that the cell voltage just set, which silently disables
% over-charge protection at high SOC/low temperature.
if soc >= SOC_OV || vcell >= VC_OV
    ov_lat = 1;
end
if soc < SOC_OV - SOC_HYST && vcell < VC_OV - 0.02
    ov_lat = 0;
end
if soc <= SOC_UV
    uv_lat = 1;
end
if soc > SOC_UV + 2 * SOC_HYST
    uv_lat = 0;
end

prot = uint8(0);
if ov_lat
    prot = bitor(prot, uint8(1));            % OV
end
if uv_lat
    prot = bitor(prot, uint8(2));            % UV
end

% ---- charge side ----
if ov_lat
    ilim_chg = 0;
else
    ilim_chg = I_CHG_MAX;
end

% ---- discharge side: derating curve with a floor ----
if uv_lat
    ilim_dsg = 0;
elseif soc < SOC_DERATE_LO
    ilim_dsg = I_DSG_FLOOR;
    prot = bitor(prot, uint8(2));            % derated, flag it
elseif soc < SOC_DERATE
    ilim_dsg = I_DSG_FLOOR + (I_DSG_MAX - I_DSG_FLOOR) * ...
        (soc - SOC_DERATE_LO) / (SOC_DERATE - SOC_DERATE_LO);
    prot = bitor(prot, uint8(2));
else
    ilim_dsg = I_DSG_MAX;
end

% ---- conversion mode: Vref vs measured pack voltage, with hysteresis ----
% A wide-range bus can be below the pack (BUCK), above it (BOOST), or so
% close that both bridges must switch (MIX). Power direction does not select
% the mode: the same BOOST stage carries charge current backwards in
% regenerative/charger operation.
if mode_lat == 0
    if vref_q < vbat - MODE_HYST
        mode_lat = 1;
    elseif vref_q > vbat + MODE_HYST
        mode_lat = 2;
    else
        mode_lat = 3;
    end
elseif mode_lat == 3
    if vref_q > vbat + MODE_HYST_W
        mode_lat = 2;
    elseif vref_q < vbat - MODE_HYST_W
        mode_lat = 1;
    end
else
    if vref_q > vbat + MODE_HYST
        mode_lat = 2;
    elseif vref_q < vbat - MODE_HYST
        mode_lat = 1;
    elseif abs(vref_q - vbat) <= MODE_HYST
        mode_lat = 3;
    end
end

% ---- reference value: hold the requested target unless the active limit is zero ----
if dir_chg
    stop = (ilim_chg <= 0);
else
    stop = (ilim_dsg <= 0);
end
if stop
    vref = 0;
    mode = 0;                                % STOP
else
    vref = vref_q;
    mode = mode_lat;                         % 1 BUCK / 2 BOOST / 3 MIX
end

% ---- CAN producer: one frame per 100 ms, not one per base step ----
% The alive counter must advance at the protocol period (100 ms). If it moved
% every 1 ms, the receiver would see it change constantly and the "counter
% stalled" fail-safe could never fire -- the exact bug this model exists to
% catch. While the BMS application is hung (alive_cmd = 0) the last frame is
% simply repeated (TX mailbox keeps resending), so the counter freezes.
persistent next_tx frame_hold
if isempty(next_tx)
    next_tx    = t;
    frame_hold = zeros(8, 1, 'uint8');
end

if alive_cmd > 0.5 && t >= next_tx - 1e-9
    alive_ctr = mod(alive_ctr + 1, 16);
    frame_hold = pack_frame(mode, alive_ctr, ilim_chg, ilim_dsg, vref, prot);
    while t >= next_tx - 1e-9
        next_tx = next_tx + 0.1;
    end
end

alive = alive_ctr;
frame = frame_hold;
end

function frame = pack_frame(mode, alive, ilim_chg, ilim_dsg, vref, prot)
%PACK_FRAME docs/can_protocol.md section 3, byte-for-byte with can_codec.py.
frame = zeros(8, 1, 'uint8');
frame(1) = bitor(bitshift(uint8(mode), 4), uint8(alive));
chg = uint16(round(min(ilim_chg, 6553.5) * 10));
dsg = uint16(round(min(ilim_dsg, 6553.5) * 10));
frame(2) = uint8(bitshift(chg, -8));
frame(3) = uint8(bitand(chg, uint16(255)));
frame(4) = uint8(bitshift(dsg, -8));
frame(5) = uint8(bitand(dsg, uint16(255)));
frame(6) = uint8(round(min(max(vref, 0), 127.5) * 2));
frame(7) = prot;
frame(8) = crc8_pack(frame(1:7));
end

function c = crc8_pack(bytes)
%CRC8 poly 0x1D, init 0xFF, no reflection, final XOR 0xFF.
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
