function [vbus, vbat, ibat, soc, vcell_max, duty_app] = PowerStage(D, en, i_src, soc_in, vbat_s, rload, ts, ilim_chg, ilim_dsg, mode)
%POWER_STAGE Averaged four-switch buck-boost stage + 13S LFP pack.
%
% The stage follows the conversion mode reported by BMSCore/Ctrl:
%   mode 1 BUCK   Vbus = Voc * D          (bus below the pack)
%   mode 2 BOOST  Vbus = Voc / (1 - D)    (bus above the pack)
%   mode 3 MIX    Vbus = Voc * D / (1-D)  (four-switch transition band)
%   mode 0 STOP   both bridges off, Vbus = 0
% This is what makes Vref = 24 V or 12 V reachable at all. The first version
% was boost-only (Vbus = Voc/(1-D)); commanding anything below the pack
% voltage saturated the loop at D = 0 and the bus stayed at ~42 V.
%
% Current limiting is applied by CLAMPING DUTY, not by shrinking Vref.
% Shrinking Vref below the pack voltage is unreachable in a boost stage: the PI
% saturates at D = 0 and the bus just sits at pack voltage while still feeding
% the load. Limiting power (Pmax = Ilim*Voc -> Vbus_lim -> D_lim) is what a real
% current-mode controller does, and it degrades gracefully. D_lim is derived
% per mode from the same Vbus_lim so the trip behaviour is unchanged.
%
% Averaged rather than per-switch: the system-level question is how duty moves
% while SOC falls over hundreds of seconds. Gate timing is validated separately
% in fsbb_switching.slx over a millisecond window.
%
% Sign convention: ibat > 0 means discharging; i_src > 0 means the charger
% pushes current into the pack. Keep this file ASCII-only (see BMSCore.m header).

N_CELL = 13;
Q_AS   = 20 * 3600;       % 20 Ah
R_INT  = 0.02;            % pack internal resistance (Ohm)
D_MAX  = 0.95;

soc_ax  = [0 .05 .10 .20 .30 .40 .50 .60 .70 .80 .90 .95 1.00];
cell_mV = [2500 3000 3150 3220 3260 3280 3295 3310 3325 3340 3360 3400 3650];

soc_c = min(max(soc_in, 0), 1);
ocv   = N_CELL * interp1(soc_ax, cell_mV, soc_c, 'linear') / 1000;
m     = round(mode);

% Direction decides which BMS limit applies
if i_src > 0
    ilim = ilim_chg;
else
    ilim = ilim_dsg;
end
ilim = max(ilim, 0);

% Current limit -> bus voltage ceiling: Pmax = ilim*Voc, Vbus_lim = sqrt(Pmax*R)
pmax     = ilim * ocv;
vbus_lim = sqrt(max(pmax * rload, 0));
if ilim <= 0
    d_lim = 0;
else
    switch m
        case 1
            d_lim = vbus_lim / max(ocv, 1);                  % buck
        case 2
            d_lim = 1 - ocv / max(vbus_lim, ocv);            % boost
        case 3
            d_lim = vbus_lim / max(vbus_lim + ocv, 1);       % mix
        otherwise
            d_lim = 0;
    end
end
d_lim = min(max(d_lim, 0), D_MAX);

Dc = min(max(D, 0), d_lim);
if en <= 0.5 || m == 0
    Dc = 0;               % blocked: duty actually applied is zero
end
duty_app = Dc;

if en > 0.5 && m ~= 0
    switch m
        case 1
            vbus = ocv * Dc;
        case 2
            vbus = ocv / max(1 - Dc, 1e-3);
        case 3
            vbus = ocv * Dc / max(1 - Dc, 1e-3);
        otherwise
            vbus = 0;
    end
else
    vbus = 0;             % PWM blocked, output isolated
end

p_out = vbus * (vbus / rload - i_src);
ibat  = p_out / max(vbat_s, 1);
if en <= 0.5
    ibat = 0;
end

vbat = ocv - ibat * R_INT;
soc  = min(max(soc_c - ibat * ts / Q_AS, 0), 1);
vcell_max = vbat / N_CELL;
end