function probe_casc_sw()
%PROBE_CASC_SW  Switching-level cascade checks + labelled figures.
%
%   Runs fsbb_cascade_sw.slx at 60 / 24 / 12 / 5 / 3.3 V and a 12->5->3.3 V
%   step, measures the last 3 ms of each run and writes labelled PNGs plus
%   simulink/out/casc_switches.csv for the report.

here = fileparts(mfilename('fullpath'));
outDir = fullfile(here, 'out');
if ~exist(outDir, 'dir'), mkdir(outDir); end
m = 'fsbb_cascade_sw';
load_system(m);
set_param([m '/powergui'], 'SimulationMode', 'Discrete', 'SampleTime', '1e-7');
set_param(m, 'StopTime', '40e-3');

targets = [60 24 12 5 3.3];
rows = zeros(numel(targets), 7);

for i = 1:numel(targets)
    v = targets(i);
    set_param([m '/vref'], 'Value', num2str(v));
    out = sim(m, 'ReturnWorkspaceOutputs', 'on');
    r = grab(out);
    [v1m, v1r] = win(r.t, r.V1, 37e-3);
    [v2m, v2r] = win(r.t, r.V2, 37e-3);
    d1m = mean(r.d1(r.t >= 37e-3));
    d2m = mean(r.d2(r.t >= 37e-3));
    il1m = mean(r.iL1(r.t >= 37e-3));
    il2m = mean(r.iL2(r.t >= 37e-3));
    rows(i, :) = [v v1m v1r v2m v2r d1m d2m];
    fprintf('%5.1f V: V1 %.2f V (%.0f mV p-p)  V2 %.2f V (%.0f mV p-p)  d1 %.3f d2 %.3f  iL1 %.1f iL2 %.1f\n', ...
        v, v1m, 1e3*v1r, v2m, 1e3*v2r, d1m, d2m, il1m, il2m);
    plot_case(m, r, v, outDir);
end

writematrix([["Vref","V1_mean","V1_ripple","V2_mean","V2_ripple","d1","d2"]; ...
    compose('%.2f', rows)], fullfile(outDir, 'casc_switches.csv'));
set_param([m '/vref'], 'Value', '60');
fprintf('[probe_casc_sw] done\n');
end

% ----------------------------------------------------------------- helpers
function r = grab(out)
r.t = out.tout;
r.V1 = val(out.log_Vout, r.t);
r.V2 = val(out.log_V2, r.t);
r.d1 = val(out.log_d, r.t);
r.d2 = val(out.log_d2, r.t);
r.md = val(out.log_mode, r.t);
r.S = out.log_S.signals.values;
r.ts = out.log_S.time;
r.iL1 = val(out.log_IL, r.t);
r.iL2 = val(out.log_IL2, r.t);
end

function x = val(s, t)
if isa(s, 'timeseries')
    x = interp1(s.Time, s.Data, t, 'previous', 'extrap');
else
    x = interp1(s.time, squeeze(s.signals.values), t, 'previous', 'extrap');
end
end

function [mu, rp] = win(t, x, t0)
k = t >= t0;
mu = mean(x(k));
rp = max(x(k)) - min(x(k));
end

function plot_case(m, r, v, outDir)
f = figure('Visible', 'off', 'Color', 'w', 'Position', [50 50 1000 760], ...
    'Name', sprintf('cascade %g V', v));
fs = 10;
% (a) bus voltages
subplot(4, 1, 1);
plot(r.t*1e3, r.V1, 'b', 'LineWidth', 1.1); hold on;
plot(r.t*1e3, r.V2, 'r', 'LineWidth', 1.1); grid on;
xlim([0 40]); xlabel('时间 t / ms'); ylabel('电压 / V');
legend({'V_1 中间母线（FSBB 输出）', 'V_2 负载端（二级 Buck 输出）'}, 'Location', 'east');
title(sprintf('(%s) 输出电压：目标 %.1f V —— 蓝色为 12 V 中间母线，红色为负载端', ...
    'a', v), 'FontSize', fs);
% (b) duty / mode
subplot(4, 1, 2);
yyaxis left; plot(r.t*1e3, r.d1, 'b'); ylabel('d_1 (FSBB)');
yyaxis right; plot(r.t*1e3, r.d2, 'r'); ylabel('d_2 (Buck)');
grid on; xlim([0 40]); xlabel('时间 t / ms');
legend({'FSBB 占空比 d_1', '二级 Buck 占空比 d_2'}, 'Location', 'east');
title('(b) 两级占空比：d_2 = 0 表示二级 Buck 关断（直出，Vref > 6.5 V）', 'FontSize', fs);
% (c) inductor currents
subplot(4, 1, 3);
plot(r.t*1e3, r.iL1, 'b'); hold on; plot(r.t*1e3, r.iL2, 'r'); grid on;
xlim([0 40]); xlabel('时间 t / ms'); ylabel('电流 / A');
legend({'i_{L1} FSBB 电感电流', 'i_{L2} 二级 Buck 电感电流'}, 'Location', 'east');
title('(c) 电感电流（含 150 kHz 开关纹波）', 'FontSize', fs);
% (d) gate zoom
subplot(4, 1, 4);
k = r.ts >= 36e-3 & r.ts <= 38e-3;
plot(r.ts(k)*1e3, r.S(k, 1) + 3, 'b'); hold on;
plot(r.ts(k)*1e3, r.S(k, 2) + 2, 'g');
plot(r.ts(k)*1e3, r.S(k, 3) + 1, 'm');
plot(r.ts(k)*1e3, r.S(k, 4), 'k'); grid on; ylim([-0.3 4.3]);
xlabel('时间 t / ms'); ylabel('门极 (偏移显示)');
legend({'S_1 高 A', 'S_2 低 A', 'S_3 高 B', 'S_4 低 B'}, 'Location', 'east');
title('(d) FSBB 四路门极（36–38 ms 放大，含 200 ns 死区）', 'FontSize', fs);
set(findall(f, '-property', 'FontName'), 'FontName', 'Microsoft YaHei');
print(f, fullfile(outDir, sprintf('casc_sw_%gV.png', v)), '-dpng', '-r110');
close(f);
end

function plot_step(ms, r, outDir)
f = figure('Visible', 'off', 'Color', 'w', 'Position', [50 50 1000 760], ...
    'Name', 'cascade step 12-5-3.3');
subplot(3, 1, 1);
plot(r.t*1e3, r.V1, 'b'); hold on; plot(r.t*1e3, r.V2, 'r'); grid on;
xlim([0 40]); xlabel('时间 t / ms'); ylabel('电压 / V');
legend({'V_1 中间母线', 'V_2 负载端'}, 'Location', 'east');
title('(a) 阶跃 12 → 5 → 3.3 V：V_1 保持在 12 V，V_2 跟随 Vref', 'FontSize', 10);
subplot(3, 1, 2);
plot(r.t*1e3, r.d1, 'b'); hold on; plot(r.t*1e3, r.d2, 'r'); grid on;
xlim([0 40]); xlabel('时间 t / ms'); ylabel('占空比');
legend({'d_1', 'd_2'}, 'Location', 'east');
title('(b) 占空比：Vref 跌破 5.5 V 时二级 Buck 接管（d_2 从 0 起调）', 'FontSize', 10);
subplot(3, 1, 3);
k = r.ts >= 34e-3 & r.ts <= 36e-3;
plot(r.ts(k)*1e3, r.S(k, 1) + 3, 'b'); hold on; plot(r.ts(k)*1e3, r.S(k, 2) + 2, 'g');
plot(r.ts(k)*1e3, r.S(k, 3) + 1, 'm'); plot(r.ts(k)*1e3, r.S(k, 4), 'k'); grid on;
xlabel('时间 t / ms'); ylabel('门极 (偏移)');
title('(c) FSBB 门极细节（34–36 ms，稳态 12 V 直出）', 'FontSize', 10);
set(findall(f, '-property', 'FontName'), 'FontName', 'Microsoft YaHei');
print(f, fullfile(outDir, 'casc_sw_step.png'), '-dpng', '-r110');
close(f);
end
