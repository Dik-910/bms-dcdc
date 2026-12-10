function [d] = PICtrl(vref, vbus, ts)
%PI_CTRL Voltage-loop PI with anti-windup. Fallback when the PID block is
% unavailable; the same control law as gemesa/stm32-dc-dc vDcDcControl.
%
%   e = vref - vbus
%   i = i + I*e*ts        (frozen while output saturates = clamping)
%   d = P*e + i, limited to [0, 0.9]
%
% Plant gain: Vbus = OCV/(1-D), so dVbus/dD ~ OCV/(1-D)^2 ~ 84 V per unit duty.
% A proportional gain near 1/84 puts the loop gain at about unity, which is why
% the P=0.01 figure quoted in the project plan is in the right ballpark.
%
% NOTE: keep this file ASCII-only (see bms_core.m header).

P     = 0.005;
I     = 1.5;
D_MAX = 0.9;

persistent integ
if isempty(integ)
    integ = 0;
end

e = vref - vbus;
integ = integ + I * e * ts;
integ = min(max(integ, 0), D_MAX);

d = P * e + integ;
if d > D_MAX
    d = D_MAX;
    integ = D_MAX - P * e;
elseif d < 0
    d = 0;
    integ = -P * e;
end
end
