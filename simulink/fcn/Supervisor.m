function [d, mode] = Supervisor(vout, vref, t, iL) %#codegen
% Supervisor  Vref-driven mode selector + PI voltage regulator (code-only).
%
%   Feeds GateGenFSBB.  Plant: FSBB.slx, Vin = 48 V, 150 kHz, Vout 12..60 V.
%   The PI runs on a fixed 1 us grid; feed-forward picks the operating duty
%   from the requested Vref and the PI only trims around it.  A soft-start
%   ramp (20 V/ms up, immediate down) limits the LC overshoot on big steps.
%
%   mode 1 = BUCK  (Vref below Vin)     : leg A PWM, leg B high-side on
%   mode 2 = BOOST (Vref above Vin)     : leg A high-side on, leg B PWM
%   mode 3 = MIX   (Vref near Vin)      : both legs PWM
%   mode 0 = STOP  (Vref out of range)
%
%   iL is the inductor current from the plant (Goto tag IL); the peak current
%   limit backs the duty off during start-up / large steps.

Vin  = 48;
H    = 3;           % hysteresis band around Vin [V]
Kp   = 0.0005;
Ki   = 8;           % buck integral gain (boost uses KiB: RHP zero)
KiB  = 6.0;         % boost integral gain
Kdamp = 0.05;      % inductor-current damping [1/A]: virtual series R = Kdamp*Vin
                   %   output LC has Q~40 at 1.07 kHz, PI alone leaves it ringing.
                   %   0.10 (4.8 ohm) left only ~0.1 duty headroom at 10 V/3 A and
                   %   produced an 81 mV low-frequency oscillation; 0.05 (2.4 ohm)
                   %   still damps the LC while keeping headroom.
Ts   = 1e-6;        % regulator grid
slew = 20e6;        % soft-start ramp [V/s]
dmin = 0.02; dmax = 0.98;
ilim = 8;          % peak inductor current limit [A]
fc_i = 40000;      % iL low-pass corner [Hz]: rejects 150 kHz switching ripple
                   %   from the damping term (a hardware peak-current loop sees
                   %   the midpoint value, not the instantaneous ripple)
alpha_i = 1 - exp(-2 * pi * fc_i * Ts);

persistent tnext integ pmode dhold vr ilf
if isempty(tnext)
    tnext = 0; integ = 0; pmode = 0; dhold = 0; vr = 0; ilf = 0;
end

mode = 0; d = dhold;
if vref <= 1
    integ = 0; pmode = 0; dhold = 0; d = 0; vr = 0; ilf = 0;
    tnext = ceil(t/Ts) * Ts;
    return
end

if vref > Vin + H
    nmode = 2;
elseif vref < Vin - H
    nmode = 1;
else
    nmode = 3;
end
if pmode == 1 && vref < Vin + H - 0.5
    nmode = 1;
elseif pmode == 2 && vref > Vin - H + 0.5
    nmode = 2;
end
% do not run boost while the bus is still being established: the boost leg
% would tie the source straight across the LC.  Ramp up in buck first.
if nmode == 2 && vout < Vin - 4
    nmode = 1;
end
pmode = nmode;
mode = nmode;

if t < tnext
    return
end
tnext = tnext + Ts;
if tnext < t + 5 * Ts, tnext = ceil(t/Ts) * Ts + Ts; end

if vref > vr
    vr = min(vref, vr + slew * Ts);
else
    vr = vref;
end
if mode == 2 && vr < Vin
    vr = Vin;        % boost needs Vout above Vin; start the ramp there
end

if mode == 1
    dff = vr / Vin;
elseif mode == 2
    dff = 1 - Vin / max(vr, 5);
else
    dff = 0.5;
end

if mode == 2
    KiNow = KiB;
else
    KiNow = Ki;
end
e = vr - vout;
ilf = ilf + alpha_i * (iL - ilf);        % filtered iL for damping
d = dff + Kp * e + integ - Kdamp * ilf;  % -Kdamp*ilf: active damping
% conditional integration (no wind-up while the duty is saturated)
if (e > 0 && d < dmax) || (e < 0 && d > dmin)
    integ = integ + KiNow * Ts * e;
    integ = max(-0.45, min(0.45, integ));
end
d = dff + Kp * e + integ - Kdamp * ilf;

% peak-current limit: bleed the duty off while the inductor runs hot
if iL > ilim
    d = d - 0.05 * (iL - ilim);
    integ = max(-0.12, integ - 0.01 * (iL - ilim));
end
if d < dmin, d = dmin; elseif d > dmax, d = dmax; end
dhold = d;
end