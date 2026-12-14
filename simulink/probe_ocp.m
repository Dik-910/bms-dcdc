%PROBE_OCP  Short-circuit / over-current test at V2 = 5 V (Rload 0.33 ohm, 10x).
m = 'fsbb_cascade_sw';
if ~bdIsLoaded(m), load_system(m); end
set_param([m '/vref'], 'Value', '5');
set_param(m, 'StopTime', '0.04');
set_param(m, 'SaveTime', 'on', 'TimeSaveName', 'tout');
set_param(m, 'SaveState', 'off');
set_param(m, 'SignalLogging', 'off');
sim(m);
tn = log_V2.Time; v2n = log_V2.Data;
tin = log_IL2.Time; i2n = log_IL2.Data;
set_param([m '/Rload'], 'Resistance', '0.33');
sim(m);
t = log_V2.Time; v2s = log_V2.Data;
t1 = log_IL2.Time; i2s = log_IL2.Data;
subplot(2,1,1);
plot(tn, v2n*1e3, 'b-', 'LineWidth', 1.2); hold on; grid on;
plot(t, v2s*1e3, 'r-', 'LineWidth', 1.2);
ylabel('V2 [mV]'); legend('正常 3.3\Omega', '短路 0.33\Omega', 'Location', 'best');
title('二级 Buck 输出：短路（0.33 \Omega）与正常对比');
subplot(2,1,2);
plot(tin, i2n, 'b-', 'LineWidth', 1.2); hold on; grid on;
plot(t1, i2s, 'r-', 'LineWidth', 1.2);
ylabel('iL2 [A]'); xlabel('t [s]'); legend('正常', '短路');
title(sprintf('二级电感电流：短路峰值 %.2f A（限流 3.0 A）', max(i2s)));
% restore
set_param([m '/Rload'], 'Resistance', '3.3');
set_param([m '/vref'], 'Value', '60');
saveas(gcf, fullfile('out', 'casc_sw_short.png'));
lim = i2s(t1 > 0.005);
fprintf('[probe_ocp] normal V2 %.2f V, short V2 %.2f V, iL2 max %.2f A, mean(>5ms) %.2f A\n', ...
    max(v2n(tn > 0.005)), max(v2s(t > 0.005)), max(i2s), mean(lim));
close(gcf);
