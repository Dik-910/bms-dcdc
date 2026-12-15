%PROBE_CASC_VSTEP  Vref auto-switch walk 12 -> 9 -> 6 -> 5 -> 3.3 -> 10 V (cascade, switch level).
% Checks the 6.5/5.5 V hand-over between direct FSBB (bypass closed) and
% FSBB 12 V + second-stage Buck (bypass open), both directions.
m = 'fsbb_casc_step';
build_cascade_sw('step');
set_param([m '/log_S'], 'SampleTime', '1e-6');   % decimate gate log to 1 MHz (1e-7 default would be 4x memory)
vrefs = [12 9 6 5 3.3 10];
edges = 0:0.05:0.25;   % 6 segments of 50 ms
Tend = 0.30;
vref_ts = timeseries(vrefs, edges);
assignin('base', 'vref_ts', vref_ts);
load_system(m);
set_param([m '/vref'], 'VariableName', 'vref_ts');
set_param(m, 'StopTime', num2str(Tend), 'SaveTime', 'on', 'SignalLogging', 'off');
sim(m);
[t1, v1] = tv(log_Vout); [t2, v2] = tv(log_V2); [t3, i2] = tv(log_IL2); [t4, i1] = tv(log_IL);
[t5, d2] = tv(log_d2); [t6, d1] = tv(log_d); [t7, md] = tv(log_mode);
fprintf(' seg  Vref    V1     V2   ripV1  ripV2  V2pk  err%%   iL2pk  d1    d2\n');
for k = 1:numel(vrefs)
    t0 = edges(k); t1e = min(edges(k)+0.05, Tend);
    w = t1 >= t1e - 0.005 & t1 < t1e;
    w2 = t2 >= t1e - 0.005 & t2 < t1e;
    peak = max(v2(t2 >= t0 & t2 < t1e));
    fprintf('  %d  %5.1f  %6.2f  %6.2f  %6.3f %6.3f  %5.2f  %5.2f  %5.2f  %.3f  %.3f\n', ...
        k, vrefs(k), mean(v1(w)), mean(v2(w2)), max(v1(w))-min(v1(w)), ...
        max(v2(w2))-min(v2(w2)), peak, 100*(mean(v2(w2))-vrefs(k))/vrefs(k), ...
        max(i2(t2 >= t0 & t2 < t1e)), mean(d1(w)), mean(d2(w2)));
end
fig = figure('Visible', 'off');
plot(t1*1e3, v1, 'b-', 'LineWidth', 1.1); hold on; grid on;
plot(t2*1e3, v2, 'r-', 'LineWidth', 1.1);
stairs([edges*1e3 Tend*1e3], [vrefs vrefs(end)], 'k--');
ylabel('V (V)'); xlabel('t (ms)'); legend('V1 (FSBB)', 'V2 (load node)', 'Vref', 'Location', 'best');
title('Vref 12->9->6->5->3.3->10 V：直出 / 级联 自动切换');
print(fig, fullfile('out', 'casc_sw_vstep.png'), '-dpng', '-r110'); close(fig);
i1i = interp1(t1, v1, t1, 'previous', 'extrap'); %#ok<NASGU>
v2f = interp1(t2, v2, t1, 'previous', 'extrap'); %#ok<NASGU>
i2f = interp1(t3, i2, t1, 'previous', 'extrap'); d2f = interp1(t5, d2, t1, 'previous', 'extrap');
writematrix([t1(:) v1(:) v2f(:) i2f(:) d2f(:)], fullfile('out', 'casc_sw_vstep.csv'));

function [tt, v] = tv(s)
if isa(s, 'timeseries'), tt = s.Time; v = s.Data;
else, tt = s.time; v = s.signals.values; end
tt = tt(:); v = v(:);
if numel(tt) ~= numel(v), n = min(numel(tt), size(v,1)); tt = tt(1:n); v = v(1:n); end
end
