%PROBE_BIGSTEP  60 V -> 3.3 V large-signal step through the cascade (switch level).
m = 'fsbb_casc_step';
build_cascade_sw('step');
vref_ts = timeseries([60 60 3.3 3.3], [0 0.0199 0.0201 0.06]);
assignin('base', 'vref_ts', vref_ts);
load_system(m);
set_param([m '/vref'], 'VariableName', 'vref_ts');
set_param(m, 'StopTime', '0.06', 'SaveTime', 'on', 'SignalLogging', 'off');
sim(m);
[t1, v1] = tv(log_Vout); [t2, v2] = tv(log_V2); [t3, d2] = tv(log_d2); [t4, i2] = tv(log_IL2);
figure('Color', 'w');
subplot(2,1,1);
plot(t1, v1, 'b-', 'LineWidth', 1.2); hold on; grid on;
plot(t2, v2, 'r-', 'LineWidth', 1.2);
yline(60, 'k:'); yline(12, 'k--'); yline(3.3, 'k--');
xline(0.02, 'r--');
ylabel('电压 [V]'); xlabel('t [s]');
legend('V1 (FSBB)', 'V2 (Buck)', 'Location', 'east');
title('60 V → 3.3 V 大信号阶跃（20 ms）');
subplot(2,1,2);
plot(t3, d2, 'k-', 'LineWidth', 1.2); grid on;
ylabel('d2'); xlabel('t [s]'); xline(0.02, 'r--');
title('二级占空比');
saveas(gcf, fullfile('out', 'casc_sw_bigstep.png'));
close(gcf);
fprintf('[probe_bigstep] V1 min %.2f V, V2 30ms %.2f V, V2 peak %.2f V, iL2 max %.2f A\n', ...
    min(v1(t1 > 0.021)), mean(v2(t2 > 0.055)), max(v2(t2 > 0.021 & t2 < 0.05)), max(i2));

function [tt, v] = tv(s)
if isa(s, 'timeseries')
    tt = s.Time; v = s.Data;
else
    tt = s.time; v = s.signals.values;
end
tt = tt(:); v = v(:);
end
