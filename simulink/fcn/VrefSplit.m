function [v1r, v2r, en2, mode1] = VrefSplit(vref, mode_can)
%VREFSPLIT  Split a requested bus voltage into the two stages.
%
%   The FSBB stage (stage 1) covers 6..60 V itself.  Only very low targets
%   (<= 5 V) use the second buck stage fed from the 12 V intermediate bus;
%   there the FSBB duty would be tiny (3.3 V at 48 V in = 6.9 % -> ~460 ns
%   on-time) and the buck is the cleaner regulator.  Routing 9..11 V
%   through the 12 V bus would need 0.75..0.92 buck duty and leave no
%   current-limit / control headroom, which is why the split sits at 5.5 V:
%
%       vref >  6.5 V : stage 1 tracks vref, stage 2 off, bypass closed
%       vref <  5.5 V : stage 1 regulates 12 V, stage 2 tracks vref
%
%   The second stage is only used where its duty is comfortable (<= 0.46
%   at 5.5 V).  Above that the FSBB itself produces the output directly:
%   using a 12 V intermediate bus for 9-11 V would need 0.75-0.92 duty and
%   leave no control/current-limit headroom.  Hysteresis 5.5/6.5 V keeps
%   the handover from chattering.
persistent en
if isempty(en)
    en = 0;
end
v2r = vref;
if vref > 6.5
    en = 0;
elseif vref < 5.5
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
