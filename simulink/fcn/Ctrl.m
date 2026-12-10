function [d, kp, ki] = Ctrl(vref, vbus, vbat, mode, ts)
%CTRL Scheduled voltage-loop controller for the four-switch stage.
%
% Replaces the single fixed PI that only worked around 60 V boost. The plant
% small-signal gain dVbus/dD depends on where the converter operates:
%   buck  : g = Vbat                       (Vbus = Vbat*D)
%   boost : g = Vref^2 / Vbat              (Vbus = Vbat/(1-D), 1-D = Vbat/Vref)
%   mix   : g = (Vbat+Vref)^2 / Vbat       (Vbus = Vbat*D/(1-D))
% The proportional gain is normalized as kp = KLOOP/g, so the loop crossover
% stays put when Vref steps 60 -> 24 -> 12 -> 42 V. A PI zero at KZERO rad/s
% keeps the integrator slow relative to the 1 kHz sample rate. This is the
% analytic form of the Kp/Ki lookup table in the plan: same scheduling law,
% no interpolation table to tune or extrapolate.
%
% Feedforward dff removes the operating-point error, so the PI only trims the
% residual (pack resistance, dead time, quantization). The integrator is reset
% on a mode change and clamped on saturation (anti-windup).
%
% NOTE: keep this file ASCII-only (see BMSCore.m header).

D_MAX = 0.95;
KLOOP = 0.42;      % dimensionless proportional loop gain
KZERO = 300;       % PI zero, rad/s

persistent integ last_mode
if isempty(integ)
    integ     = 0;
    last_mode = -1;
end

m = round(mode);
if m ~= last_mode
    integ     = 0;         % do not carry boost windup into buck
    last_mode = m;
end

% BMS stop request (Vref = 0) or STOP mode: hold the bridge off. Without
% this, a zero Vref in BOOST makes the scheduled gain blow up (vref^2 = 0).
if m == 0 || vref <= 0.5
    integ = 0;
    d     = 0;
    kp    = 0;
    ki    = 0;
    return;
end

e = vref - vbus;

switch m
    case 1                                  % BUCK
        dff = vref / max(vbat, 1);
        g   = max(vbat, 1);
    case 2                                  % BOOST
        dff = 1 - vbat / max(vref, 1);
        g   = max(vref, 1)^2 / max(vbat, 1);
    case 3                                  % MIX
        dff = vref / max(vbat + vref, 1);
        g   = max(vbat + vref, 1)^2 / max(vbat, 1);
    otherwise                               % STOP
        dff = 0;
        g   = max(vbat, 1);
end
dff = min(max(dff, 0), D_MAX);

kp = min(max(KLOOP / g, 1e-4), 0.2);
ki = KZERO * kp;

integ = integ + ki * e * ts;
d = dff + kp * e + integ;

if d > D_MAX
    d     = D_MAX;
    integ = D_MAX - dff - kp * e;           % back-calculation
elseif d < 0
    d     = 0;
    integ = -dff - kp * e;
end
integ = min(max(integ, -1), 1);
end