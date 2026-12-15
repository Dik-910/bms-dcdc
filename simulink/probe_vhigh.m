function probe_vhigh()
%PROBE_VHIGH  Why do 9-11 V targets misbehave?  Vref 9..11 V with the fixed
%   3.3 ohm load exceed the 3.0 A buck peak-current trip (11 V -> 3.3 A,
%   10 V -> 3.0 A, 9 V -> 2.7 A + ripple peak), so the OCP hiccups.
m = 'fsbb_cascade_sw';
load_system(m);
set_param([m '/powergui'], 'SimulationMode', 'Discrete', 'SampleTime', '1e-7');
set_param(m, 'StopTime', '0.06');
cases = [11 3.3; 10 3.3; 9 3.3; 8 3.3; 6 3.3; 10 10; 9 10; 8 8; 5 3.3];
fprintf(' Vref  Rload   V1_mean V1_rip   V2_mean V2_rip  iL2max  mode2mean  ocp%%\n');
for k = 1:size(cases, 1)
    v = cases(k, 1); rl = cases(k, 2);
    set_param([m '/vref'], 'Value', num2str(v));
    set_param([m '/Rload'], 'Resistance', num2str(rl));
    out = sim(m, 'ReturnWorkspaceOutputs', 'on');
    t = out.tout;
    V1 = val(out.log_Vout, t); V2 = val(out.log_V2, t);
    iL2 = val(out.log_IL2, t); md = val(out.log_mode2, t);
    w = t >= 0.04;
    fprintf('%5.1f %6.1f  %7.2f %7.0f %9.2f %6.0f %7.2f %9.2f %6.1f\n', v, rl, ...
        mean(V1(w)), 1e3*(max(V1(w))-min(V1(w))), ...
        mean(V2(w)), 1e3*(max(V2(w))-min(V2(w))), max(iL2), mean(md(w)), ...
        100*mean(md(w) >= 1.5));
end
set_param([m '/vref'], 'Value', '60');
set_param([m '/Rload'], 'Resistance', '3.3');
end
function x = val(s, t)
if isa(s, 'timeseries')
    x = interp1(s.Time, s.Data, t, 'previous', 'extrap');
else
    x = interp1(s.time, squeeze(s.signals.values), t, 'previous', 'extrap');
end
end
