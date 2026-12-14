function [d2, mode2] = BuckCtrl(v1, v2, v2r, en, t, iL2, iout) %#codegen
%BuckCtrl  Second-stage synchronous buck regulator (12 V -> 5/3.3 V).
%
%   Runs only when en = 1 (Vref <= 11.5 V, see VrefSplit); otherwise d2 = 0
%   and both buck gates are held off.
%
%   The buck LC (L2 = 22 uH, C2 = 330 uF, Q ~= 7 with a 3.3 ohm load) rings at
%   3.3 kHz.  With pure feed-forward (v2r/v1) that ring is undamped and shows
%   up as ~0.6 V p-p on V2.  A virtual resistance term on the inductor current
%   damps it:  d = v2r/v1 - Rd*(iL2 - v2/R2)/v1.
%
%   v1   : FSBB output = buck input voltage [V]
%   v2   : buck output voltage [V]
%   v2r  : requested buck output (Vref) [V]
%   en   : 1 = cascade active
%   t    : simulation time [s]
%   iL2  : buck inductor current [A]
%   iout : load current [A] from the 10 mOhm shunt + INA240 (gain 100 here);
%          fed forward so a load step moves the duty immediately, before the
%          PI has time to react.

Ts   = 1e-6;      % regulator grid
Kp   = 0.10;      % PI trim: faster load transient
Ki   = 600;
Rd   = 1.0;       % virtual resistance [ohm] for LC damping
R2   = 3.3;       % load at the schematic [ohm]
Rsum = 0.15;      % load-path conduction drop (2 FETs + L + shunt) [ohm]
fc_i = 20000;     % shunt/INA240 filter corner [Hz]
Iff  = 1.5;       % feed-forward fades out near the OCP trip [A]
dmin = 0.02; dmax = 0.95;

persistent tnext integ dhold over ioutf
alpha = 1 - exp(-2*pi*fc_i*Ts);
if isempty(tnext)
    tnext = 0; integ = 0; dhold = 0; ioutf = 0; over = false;
end

d2 = dhold; mode2 = 0;

if en < 0.5
    integ = 0; dhold = 0; d2 = 0; mode2 = 0; ioutf = 0;
    tnext = t;
    return
end

% time grid: tolerate solver restarts
if t < tnext - 1.5*Ts
    tnext = t;
end
if t < tnext
    d2 = dhold;
    mode2 = 1;
    return
end
tnext = tnext + Ts;
if tnext < t - 2*Ts
    tnext = t + Ts;
end

% over-current protection: hysteretic peak limit (3.0 A trip / 2.0 A reset)
if isempty(over)
    over = false;
end
if iL2 > 3.0
    over = true;
end
if over && iL2 < 2.0
    over = false;
end
if over
    integ = 0.95 * integ;
    dhold = 0;
    d2 = 0; mode2 = 2;
    return
end

v1s = max(v1, 0.5);
ioutf = ioutf + alpha * (iout - ioutf);   % 20 kHz sensor/INA240 filter
% high-current soft limit: keep some feed-forward for ordinary load steps but
% stop it from pushing the duty (and the peak current) up into the OCP trip
ffw = 1 / (1 + max(ioutf, 0) / Iff);
dff = min(max((v2r + ioutf * Rsum * ffw) / v1s, dmin), dmax);
err = v2r - v2;

integ = integ + Ki * err * Ts;
integ = min(max(integ, -0.45), 0.45);

damp = Rd * (iL2 - ioutf) / v1s;         % virtual resistance, in duty units

d = dff + integ - damp;
d2 = min(max(d, dmin), dmax);
mode2 = 1;
dhold = d2;
end
