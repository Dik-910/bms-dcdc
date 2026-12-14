%PROBE_LOAD  Load step on the cascade: 1 A -> 0.5 A (Rload 3.3 -> 6.6 ohm) at t=30 ms,
% using SimState so the step starts from the steady state.
m = 'fsbb_cascade_sw';
if ~bdIsLoaded(m), load_system(m); end
set_param([m '/vref'], 'Value', '3.3');
set_param(m, 'StopTime', '0.03');
set_param(m, 'SaveTime', 'on', 'TimeSaveName', 'tout');
set_param(m, 'SaveState', 'on', 'StateSaveName', 'xFinal');
set_param(m, 'LoadInitialState', 'off');
set_param(m, 'SignalLogging', 'off');
sim(m);
tn = log_V2.Time; v2n = log_V2.Data; i2n = log_IL2.Data;
% step to lighter load: keep states, change resistance
set_param([m '/Rload'], 'Resistance', '6.6');
set_param(m, 'LoadInitialState', 'on', 'InitialState', 'xFinal');
sim(m);
t = log_V2.Time + 0.03; v2s = log_V2.Data; i2s = log_IL2.Data;
set_param(m, 'LoadInitialState', 'off');
% restore
set_param([m '/Rload'], 'Resistance', '3.3');
set_param([m '/vref'], 'Value', '60');
set_param(m, 'SaveState', 'off');
figure('Color', 'w');
subplot(2,1,1);
plot([tn; t], [v2n; v2s]*1e3, 'b-', 'LineWidth', 1.2); hold on; grid on;
yline(3.3*1e3, 'k--'); yline(3.3*1e3*(1.01), 'k:'); yline(3.3*1e3*0.99, 'k:');
xline(0.03, 'r--');
xlabel('t [s]'); ylabel('V2 [mV]');
title('负载跳变：3.3 \Omega → 6.6 \Omega（1 A → 0.5 A）@ 30 ms');
subplot(2,1,2);
plot([tn; t], [i2n; i2s], 'b-', 'LineWidth', 1.2); hold on; grid on;
xline(0.03, 'r--'); xlabel('t [s]'); ylabel('iL2 [A]');
title('二级电感电流');
idx = find(t >= 0.03);
v = v2s(idx);
settle = find(abs(v - 3.3) > 0.033, 1, 'last');
fprintf('[probe_load] V2 before %.3f V, peak %.3f V, settle(±1%%) %.2f ms\n', ...
    mean(v2n(tn > 0.02)), max(v), (t(idx(settle))-0.03)*1e3);
saveas(gcf, fullfile('out', 'casc_sw_loadstep.png'));
close(gcf);
save(fullfile('out', 'casc_sw_loadstep.mat'), 'tn', 'v2n', 'i2n', 't', 'v2s', 'i2s');
