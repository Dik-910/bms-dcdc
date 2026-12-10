function [s1, s2, s3, s4] = GateGen(t, d, mode)
% GateGen  4-switch gate pattern with 200 ns dead time, 100 kHz.
%   mode 1 = BUCK  : S1/S2 leg PWM at d, S3 on, S4 off
%   mode 2 = BOOST : S1 on, S2 off, S3/S4 leg PWM at 1-d
%   mode 3 = MIX   : both legs PWM at d and 1-d
%   mode 0 = STOP  : all off
%   Dead time is a gap between the turn-off of one switch and the turn-on of
%   its complement, so the commanded on-time is not shortened.
T   = 1e-5;            % 100 kHz
dd  = 200e-9 / T;      % dead time as a fraction of the period

if d < 0, d = 0; elseif d > 0.95, d = 0.95; end
ph = mod(t, T) / T;
dh = 1 - d;

if mode == 1
    s1 = double(ph < d);
    s2 = double(ph > d + dd & ph < 1 - dd);
    s3 = 1; s4 = 0;
elseif mode == 2
    s1 = 1; s2 = 0;
    dh = 1 - d - 2*dd;      % S3 on-time so that S4 on-time is exactly d
    s3 = double(ph < dh);
    s4 = double(ph > dh + dd & ph < 1 - dd);
elseif mode == 3
    s1 = double(ph < d);
    s2 = double(ph > d + dd & ph < 1 - dd);
    dh = 1 - d - 2*dd;
    s3 = double(ph < dh);
    s4 = double(ph > dh + dd & ph < 1 - dd);
else
    s1 = 0; s2 = 0; s3 = 0; s4 = 0;
end
end