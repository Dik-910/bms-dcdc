function [s1, s2, s3, s4] = GateGenFSBB(t, d, mode) %#codegen
% GateGenFSBB  4-switch gate pattern for FSBB.slx, 150 kHz, 200 ns dead time.
%   mode 1 = BUCK  : high/low leg A PWM at d, leg B static (high on)
%   mode 2 = BOOST : leg A high on, leg B PWM at d
%   mode 3 = MIX   : both legs PWM
%   mode 0 = STOP  : all off
%
%   Gate-tag mapping in FSBB.slx (verified with probe_gates on the original
%   model: Vds of the S1/S2 pair blocks 48 V, the S3/S4 pair blocks Vo;
%   From-tag S1/S3 drive the high sides, S2/S4 the low sides):
%       S1 -> high side leg A, S2 -> low side leg A
%       S3 -> high side leg B, S4 -> low side leg B
%   Keep this mapping; no tag swap.
T  = 6.7e-6;           % 67 x 100 ns: switching edges sit on the solver grid
                        % (1/150e3 = 6.6667 us gives a 66/67-sample beat)
dd = 200e-9 / T;       % dead time as a fraction of the period

if d < 0, d = 0; elseif d > 0.95, d = 0.95; end
ph = mod(t, T) / T;

if mode == 1
    hi = double(ph < d);
    lo = double(ph > d + dd & ph < 1 - dd);
    bh = 1; bl = 0;
elseif mode == 2
    hi = 1; lo = 0;
    dh = 1 - d - 2*dd;          % high-side on-time so that low-side is d
    bh = double(ph < dh);
    bl = double(ph > dh + dd & ph < 1 - dd);
elseif mode == 3
    hi = double(ph < d);
    lo = double(ph > d + dd & ph < 1 - dd);
    dh = 1 - d - 2*dd;
    bh = double(ph < dh);
    bl = double(ph > dh + dd & ph < 1 - dd);
else
    hi = 0; lo = 0; bh = 0; bl = 0;
end

s1 = hi; s2 = lo; s3 = bh; s4 = bl;
end