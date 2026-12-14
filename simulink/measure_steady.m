% measure_steady.m -- steady-state quality of the Vref regulator
% Runs long enough (40 ms) that the ~1 kHz LC ringing from start-up has
% decayed (tau ~ 12 ms), then reports the last 3 ms.
base = fileparts(mfilename('fullpath'));
m = 'fsbb_vref_auto';
load_system(fullfile(base, [m '.slx']));
set_param(m, 'StopTime', '0.040');
fprintf(' Vref  meanV   err%%   p2p    std    dmean  dp2p  modes  |dd|max\n');
for V = [12 24 42 60]
    set_param([m '/vref'], 'Value', num2str(V));
    sim(m);
    t = log_Vout.time; v = log_Vout.signals.values(:);
    d = log_d.signals.values(:); md = log_mode.signals.values(:);
    w = t >= t(end) - 3e-3;
    vv = v(w); dd = d(w); mm = md(w);
    dv = abs(diff(dd));
    fprintf(' %4d  %6.2f  %5.2f  %6.3f  %5.3f  %5.3f  %5.3f  %s  %.4f\n', ...
        V, mean(vv), 100*(mean(vv)-V)/V, max(vv)-min(vv), std(vv), mean(dd), ...
        max(dd)-min(dd), mat2str(unique(mm)'), max(dv));
end
% zoomed waveform at 60 V for the report figure
set_param([m '/vref'], 'Value', '60');
sim(m);
t = log_Vout.time; v = log_Vout.signals.values(:);
fig = figure('Visible', 'off');
subplot(2,1,1); plot(t*1e3, v, 'b'); grid on; ylabel('Vout (V)'); xlim([30 40]);
title('steady 60 V: full trace (30-40 ms)');
subplot(2,1,2); n = numel(t); idx = find(t >= 38e-3, 1); j = idx:min(n, idx+300);
plot(t(j)*1e3, v(j), 'b'); grid on; xlabel('t (ms)'); ylabel('Vout (V)');
title('zoom 0.3 ms: switching ripple');
print(fig, fullfile(base, 'out', 'fsbb_steady_zoom.png'), '-dpng', '-r110'); close(fig);
close_system(m, 0);
