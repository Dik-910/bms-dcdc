function probe_dyn()
%PROBE_DYN  12 -> 5 -> 3.3 V dynamic step on the switching cascade model.
%
%   Builds fsbb_casc_step.slx (vref from workspace), drives vref_ts, and
%   plots the transition.  Writes out/casc_sw_step.png.

here = fileparts(mfilename('fullpath'));
outDir = fullfile(here, 'out');
build_cascade_sw('step');
m = 'fsbb_casc_step';
set_param([m '/powergui'], 'SimulationMode', 'Discrete', 'SampleTime', '1e-7');
set_param(m, 'StopTime', '70e-3');
assignin('base', 'vref_ts', timeseries([12 12 5 5 3.3 3.3], ...
    [0 19.9e-3 20.1e-3 39.9e-3 40.1e-3 69e-3]));
out = sim(m, 'ReturnWorkspaceOutputs', 'on');

t = out.tout;
V1 = val(out.log_Vout, t); V2 = val(out.log_V2, t);
d1 = val(out.log_d, t); d2 = val(out.log_d2, t);
S = out.log_S.signals.values; ts = out.log_S.time;

for w = [17 37 57]
    k = t >= w*1e-3 & t < (w+2.5)*1e-3;
    fprintf('t≈%d ms: V1 %.2f V2 %.2f d2 %.3f\n', w, mean(V1(k)), mean(V2(k)), mean(d2(k)));
end

f = figure('Visible', 'off', 'Color', 'w', 'Position', [50 50 1000 700]);
subplot(3, 1, 1);
plot(t*1e3, V1, 'b'); hold on; plot(t*1e3, V2, 'r'); grid on; xlim([0 70]);
xlabel('时间 t / ms'); ylabel('电压 / V');
legend({'V_1 中间母线', 'V_2 负载端'}, 'Location', 'east');
title('(a) 动态切换 12 → 5 → 3.3 V：V_1 保持 12 V，V_2 跟随新目标', 'FontSize', 10);
subplot(3, 1, 2);
plot(t*1e3, d1, 'b'); hold on; plot(t*1e3, d2, 'r'); grid on; xlim([0 70]);
xlabel('时间 t / ms'); ylabel('占空比');
legend({'d_1 (FSBB)', 'd_2 (Buck)'}, 'Location', 'east');
title('(b) 占空比：20 ms 后二级 Buck 接管，d_2 随目标 5→3.3 V 增大', 'FontSize', 10);
subplot(3, 1, 3);
k = ts >= 55e-3 & ts <= 57e-3;
plot(ts(k)*1e3, S(k,1)+3, 'b'); hold on; plot(ts(k)*1e3, S(k,2)+2, 'g');
plot(ts(k)*1e3, S(k,3)+1, 'm'); plot(ts(k)*1e3, S(k,4), 'k'); grid on; ylim([-0.3 4.3]);
xlabel('时间 t / ms'); ylabel('门极 (偏移)');
legend({'S_1 高 A', 'S_2 低 A', 'S_3 高 B', 'S_4 低 B'}, 'Location', 'east');
title('(c) FSBB 门极细节（55–57 ms，稳态 12 V 中间母线）', 'FontSize', 10);
set(findall(f, '-property', 'FontName'), 'FontName', 'Microsoft YaHei');
print(f, fullfile(outDir, 'casc_sw_step.png'), '-dpng', '-r110');
close(f);
close_system(m, 0);
delete(fullfile(here, 'fsbb_casc_step.slx'));
fprintf('[probe_dyn] done\n');
end

function x = val(s, t)
if isa(s, 'timeseries')
    x = interp1(s.Time, s.Data, t, 'previous', 'extrap');
else
    x = interp1(s.time, squeeze(s.signals.values), t, 'previous', 'extrap');
end
end
