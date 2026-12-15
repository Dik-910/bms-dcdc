function g = BypassGate(vref, en2, v1) %#codegen
%BYPASSGATE  Output relay: feed the load node directly from V1 (FSBB output)
%   when the second stage is off and the target is in the direct low range.
%   For targets above 12.5 V the 3.3 ohm bench load is not connected
%   (V1 = 24/60 V would overload it); the bypass only closes once V1 has
%   come down to the target, so a 60 -> 10 V step cannot dump 60 V into the
%   3.3 ohm load, and a 3.3 -> 10 V step does not expose the load to the
%   12 V intermediate bus before V1 has fallen to 10 V.
persistent closed
if isempty(closed), closed = 0; end
% hysteresis by history: stay closed through direct->direct Vref steps so the
% load is never dumped alive; only wait for V1 to reach the target when coming
% from a high direct target (60->10 V) or from the cascade (3.3->10 V).
if (en2 >= 0.5) || (vref > 12.5)
    closed = 0;
elseif ~closed
    if v1 <= vref + 0.5
        closed = 1;
    end
end
g = double(closed);
end
