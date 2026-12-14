function probe_lowv()
% PROBE_LOWV  Single-stage FSBB at low Vref: how bad is 5 V / 3.3 V?
m = 'fsbb_vref_auto';
if ~bdIsLoaded(m), load_system(m); end
set_param([m '/powergui'], 'SimulationMode', 'Discrete', 'SampleTime', '1e-7');
set_param(m, 'StopTime', '6e-3');
fprintf(' vref   mean   ripple   duty  mode  on_ns\n');
for v = [12 5 3.3]
    set_param([m '/vref'], 'Value', num2str(v));
    set_param(m, 'StopTime', '6e-3');
    out = sim(m, 'ReturnWorkspaceOutputs', 'on');
    t = out.tout;
    V = out.log_Vout;
    V = interp1(V.time, V.signals.values, t);
    d = interp1(out.log_d.time, out.log_d.signals.values, t);
    md = interp1(out.log_mode.time, out.log_mode.signals.values, t);
    S = out.log_S;
    tS = S.time; S = S.signals.values;
    i0 = find(t >= 4e-3, 1);
    Vh = V(i0:end);
    Dh = d(i0:end);
    dt = tS(2) - tS(1);
    % S1 on-pulse width in samples at 4.0 ms
    k0 = find(tS >= 4.0e-3, 1);
    w = 0;
    while k0 + w <= numel(S) && S(k0 + w, 1) > 0.5, w = w + 1; end
    fprintf('%5.1f %7.3f %8.3f %6.3f %5.0f %6.0f\n', v, mean(Vh), ...
            max(Vh) - min(Vh), mean(Dh), md(end), w * dt * 1e9);
end
close_system(m, 0);
end
