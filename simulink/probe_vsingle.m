function probe_vsingle()
%PROBE_VSINGLE  Single-stage FSBB (48 V in) at 9..12 V and 6..8 V, 3.3 ohm load.
m = 'fsbb_vref_auto';
if ~bdIsLoaded(m), load_system(m); end
set_param([m '/powergui'], 'SimulationMode', 'Discrete', 'SampleTime', '1e-7');
set_param(m, 'StopTime', '0.06');
set_param([m '/Series RLC Branch4'], 'Resistance', '3.3');   % heavy load: 3.3 ohm
fprintf(' Vref   Vout_mean  ripple  iL_mean  iL_max  mode\n');
for v = [5 4.5 4 3.3]
    set_param([m '/vref'], 'Value', num2str(v));
    out = sim(m, 'ReturnWorkspaceOutputs', 'on');
    t = out.tout;
    V = interp1(out.log_Vout.time, out.log_Vout.signals.values, t);
    IL = interp1(out.log_IL.time, out.log_IL.signals.values, t);
    md = interp1(out.log_mode.time, out.log_mode.signals.values, t);
    w = t >= 0.04;
    fprintf('%5.1f  %9.2f  %6.0f  %7.2f  %6.2f  %4.0f\n', v, mean(V(w)), ...
        1e3*(max(V(w))-min(V(w))), mean(IL(w)), max(IL(w)), mean(md(w)));
end
set_param([m '/vref'], 'Value', '60');
set_param([m '/Series RLC Branch4'], 'Resistance', '60');
end
