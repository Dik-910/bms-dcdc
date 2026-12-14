function [v1r, v2r, en2, mode1] = VrefSplit(vref, mode_can)
%VREFSPLIT  Split a requested bus voltage into the two stages.
%
%   The FSBB stage (stage 1) is best at 12..60 V.  Below ~12 V the required
%   duty is so small that a fixed 200 ns dead time and the discrete time step
%   eat most of the on-time (3.3 V at 48 V in = 6.9 % duty -> ~460 ns on).
%   So low targets are produced by a second buck stage fed from the 12 V
%   intermediate bus:
%
%       vref >= 12.5 V : stage 1 tracks vref, stage 2 off   (direct)
%       vref <  11.5 V : stage 1 regulates 12 V, stage 2 tracks vref
%
%   Hysteresis 11.5/12.5 V keeps the handover from chattering. The Stage-2
%   availability flag en2 is also the selector of the final bus voltage.
persistent en
if isempty(en)
    en = 0;
end
v2r = vref;
if vref > 12.5
    en = 0;
elseif vref < 11.5
    en = 1;
end
v1r = vref;
mode1 = mode_can;
if en
    v1r = 12;
    mode1 = 1;      % 12 V below the pack -> plain buck mode
end
en2 = en;
end
