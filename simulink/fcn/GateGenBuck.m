function [s5, s6] = GateGenBuck(t, d2, en) %#codegen
% GateGenBuck  Two gates for the second-stage synchronous buck, 150 kHz.
%   Same clock/dead-time convention as GateGenFSBB (T = 6.7 us, 200 ns dead
%   time).  When en = 0 both gates are off (buck stage disconnected).
T  = 6.7e-6;
dd = 200e-9 / T;
d = d2;
if d < 0, d = 0; elseif d > 0.95, d = 0.95; end
ph = mod(t, T) / T;
if en < 0.5
    s5 = 0; s6 = 0;
    return
end
s5 = double(ph < d);                                   % high side PWM
s6 = double(ph > d + dd & ph < 1 - dd);                % low side complementary
end
