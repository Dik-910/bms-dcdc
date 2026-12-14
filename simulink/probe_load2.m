%PROBE_LOAD2  Load step 3.3 -> 1.65 ohm (1 A -> 2 A) at 30 ms, single run.
m = 'fsbb_casc_load';
build_cascade_sw('load');
load_system(m);
set_param([m '/vref'], 'Value', '3.3');
set_param(m, 'StopTime', '0.06', 'SaveTime', 'on', 'SignalLogging', 'off');
sim(m);
t = log_V2.Time; v2 = log_V2.Data; i2 = log_IL2.Data; d2 = log_d2.Data;
if isa(log_Vout, 'timeseries'), t1 = log_Vout.Time; v1 = log_Vout.Data;
else, t1 = log_Vout.time; v1 = log_Vout.signals.values; end
i1 = t1 >= 0.029 & t1 <= 0.031;
figure('Color', 'w');
subplot(2,1,1);
plot(t, v2*1e3, 'b-', 'LineWidth', 1.2); hold on; grid on;
xline(0.03, 'r--');
yline(3.3*1e3, 'k--'); yline(3.3*1e3*0.99, 'k:'); yline(3.3*1e3*1.01, 'k:');
xlabel('t [s]'); ylabel('V2 [mV]');
title('负载跳变：1 A → 2 A（3.3 \Omega → 1.65 \Omega）@ 30 ms');
subplot(2,1,2);
plot(t, i2, 'b-', 'LineWidth', 1.2); grid on; hold on; xline(0.03, 'r--');
xlabel('t [s]'); ylabel('iL2 [A]');
title(sprintf('二级电感电流（峰值 %.2f A）', max(i2)));
saveas(gcf, fullfile('out', 'casc_sw_loadstep.png'));
close(gcf);
vpost = v2(t >= 0.03);
dip = min(vpost);
rec = find(abs(vpost - 3.3) > 0.033, 1, 'last');
fprintf('[probe_load2] iL2 peak %.2f A\n', max(i2));
fprintf('[probe_load2] V1 min during step %.3f V (sag %.0f mV)\n', min(v1(i1)), (12-min(v1(i1)))*1e3);
fprintf('[probe_load2] before %.3f V, dip %.3f V (-%.0f mV), settle %.2f ms\n', ...
    mean(v2(t > 0.02 & t < 0.0299)), dip, (3.3 - dip)*1e3, ...
    (t(find(t >= 0.03, 1) + rec - 1) - 0.03)*1e3);
