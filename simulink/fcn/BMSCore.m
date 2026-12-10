function [ilim_chg, ilim_dsg, vref, alive, prot, frame] = BMSCore(soc, vbat, ibat, t, alive_cmd)
%BMS_CORE BMS protection/derating -> dynamic Vref -> CAN command frame.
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
VREF_BUS      = 60;     % target bus voltage (V)
SOC_OV        = 0.95;   % over-charge trip
SOC_UV        = 0.10;   % over-discharge trip
SOC_DERATE    = 0.15;   % derating starts here
SOC_DERATE_LO = 0.11;   % derating floor reached here
I_DSG_FLOOR   = 4;      % floor (A): keeps SOC falling linearly so the 10% trip
                        % is actually reached instead of approached asymptotically
DIR_DEADBAND  = 0.5;    % A
SOC_HYST      = 0.01;   % trip release hysteresis

persistent alive_ctr dir_chg ov_lat uv_lat
if isempty(alive_ctr)
    alive_ctr = 0;
    dir_chg   = 0;      % 0 = discharging, 1 = charging
    ov_lat    = 0;
    uv_lat    = 0;
end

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

% ---- reference value: hold the bus target unless the active limit is zero ----
if dir_chg
    stop = (ilim_chg <= 0);
    mode = 1;                                % BUCK, charging
else
    stop = (ilim_dsg <= 0);
    mode = 2;                                % BOOST, discharging
end
if stop
    vref = 0;
    mode = 0;                                % STOP
else
    vref = VREF_BUS;
end

% ---- alive counter only advances while the BMS is alive ----
if alive_cmd > 0.5
    alive_ctr = mod(alive_ctr + 1, 16);
end
alive = alive_ctr;

% ---- pack 8 bytes ----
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
