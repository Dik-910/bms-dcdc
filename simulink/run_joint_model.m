function results = run_joint_model()
%RUN_JOINT_MODEL 跑三个场景，出图、导 CSV、打印关键事件。
%
% 场景 A 放电到欠压：SOC 从 12% 掉到 10%，降额 → 限流 → 停机，占空比归零
% 场景 B 充电到过充：SOC 从 94% 升到 95%，充电限流归零 → 停机
% 场景 C 心跳丢失  ：BMS 在 60s 卡死，从机 500ms 后自行封锁 PWM（失效安全）

here = fileparts(mfilename('fullpath'));
fcnDir = fullfile(here, 'fcn');
outDir = fullfile(here, 'out');
if ~isfolder(outDir)
    mkdir(outDir);
end
addpath(fcnDir);

mdl = 'bms_dcdc_joint';
if ~bdIsLoaded(mdl)
    build_joint_model(outDir);
end
load_system(mdl);

scenarios = struct( ...
    'name',   {'A_discharge', 'B_charge', 'C_hb_loss'}, ...
    'title',  {'放电到欠压：SOC 12% -> 10%', '充电到过充：SOC 94% -> 95%', '心跳丢失：BMS 卡死 500ms 后停机'}, ...
    'soc0',   {0.120, 0.940, 0.600}, ...
    'trip',   {10, 95, 10}, ...
    'isrc',   {0, 6, 0}, ...
    'tstop',  {450, 320, 100}, ...
    'step_t', {1e9, 1e9, 60});

results = struct('name', {}, 't', {}, 'soc', {}, 'vbus', {}, 'vref', {}, ...
    'ibat', {}, 'duty', {}, 'prot', {}, 'timeout', {});

for i = 1:numel(scenarios)
    s = scenarios(i);
    set_param(mdl, 'StopTime', num2str(s.tstop));
    set_param([mdl '/Delay_SOC'], 'InitialCondition', num2str(s.soc0));
    set_param([mdl '/Delay_Vbat'], 'InitialCondition', num2str(pack_ocv(s.soc0)));
    set_param([mdl '/Icharger'], 'Value', num2str(s.isrc));
    set_param([mdl '/BMS_alive'], 'Time', num2str(s.step_t));

    out = sim(mdl);
    r = struct();
    r.name    = s.name;
    r.t       = out.tout;
    r.soc     = out.SOC.Data;
    r.vbus    = out.Vbus.Data;
    r.vref    = out.Vref.Data;
    r.ibat    = out.Ibat.Data;
    r.duty    = out.Duty.Data;
    r.prot    = out.Prot.Data;
    r.timeout = out.Timeout.Data;
    results(end + 1) = r; %#ok<AGROW>

    plot_scenario(r, s, outDir);
    % 降采样到 10Hz，避免几十万行的 CSV
    idx = 1:100:numel(r.t);
    writetable(table(r.t(idx), r.soc(idx) * 100, r.vbus(idx), r.vref(idx), ...
        r.ibat(idx), r.duty(idx) * 100, r.prot(idx), r.timeout(idx), ...
        'VariableNames', {'t_s', 'soc_pct', 'vbus_V', 'vref_V', 'ibat_A', 'duty_pct', 'prot', 'timeout'}), ...
        fullfile(outDir, [s.name '.csv']));

    report(s, r);
end
end

% ------------------------------------------------------------------
function ocv = pack_ocv(soc)
soc_ax  = [0 .05 .10 .20 .30 .40 .50 .60 .70 .80 .90 .95 1.00];
cell_mV = [2500 3000 3150 3220 3260 3280 3295 3310 3325 3340 3360 3400 3650];
ocv = 13 * interp1(soc_ax, cell_mV, min(max(soc, 0), 1), 'linear') / 1000;
end

function report(s, r)
fprintf('\n===== %s =====\n', s.title);
fprintf('  SOC   %5.2f%% -> %5.2f%%\n', r.soc(1) * 100, r.soc(end) * 100);
fprintf('  Vbus  %5.1fV -> %5.1fV (目标 %.0fV)\n', r.vbus(1), r.vbus(end), 60);
fprintf('  Ibat  %5.2fA -> %5.2fA\n', r.ibat(1), r.ibat(end));
fprintf('  占空比 %5.1f%% -> %5.1f%%\n', r.duty(1) * 100, r.duty(end) * 100);

% 占空比首次掉到 0 的时刻
k = find(r.duty < 0.005 & r.t > 1, 1);
if ~isempty(k)
    fprintf('  占空比首次归零: t = %.2fs, 此时 SOC = %.2f%%\n', r.t(k), r.soc(k) * 100);
end
k = find(r.timeout > 0.5 & r.t > 1, 1);
if ~isempty(k)
    fprintf('  从机判定命令超时: t = %.2fs\n', r.t(k));
end
end

function plot_scenario(r, s, outDir)
f = figure('Visible', 'off', 'Position', [100 100 900 620], 'Color', 'w');
tl = tiledlayout(f, 3, 1, 'TileSpacing', 'compact', 'Padding', 'compact');
title(tl, s.title, 'FontName', 'Microsoft YaHei', 'FontSize', 13);

nexttile;
plot(r.t, r.soc * 100, 'LineWidth', 1.6, 'Color', [0.00 0.45 0.74]); hold on;
yline(s.trip, 'r--', sprintf('限值 %d%%', s.trip), 'FontName', 'Microsoft YaHei');
ylabel('SOC (%)', 'FontName', 'Microsoft YaHei'); grid on;

nexttile;
plot(r.t, r.vbus, 'LineWidth', 1.6, 'Color', [0.85 0.33 0.10]); hold on;
plot(r.t, r.vref, 'k--', 'LineWidth', 1.0);
ylabel('母线电压 (V)', 'FontName', 'Microsoft YaHei');
legend({'实测 Vbus', '参考值 Vref'}, 'Location', 'best', 'FontName', 'Microsoft YaHei');
grid on;

nexttile;
yyaxis left;
plot(r.t, r.ibat, 'LineWidth', 1.6, 'Color', [0.47 0.67 0.19]);
ylabel('电池电流 (A)', 'FontName', 'Microsoft YaHei');
yyaxis right;
plot(r.t, r.duty * 100, 'LineWidth', 1.6, 'Color', [0.49 0.18 0.56]);
ylabel('占空比 (%)', 'FontName', 'Microsoft YaHei');
xlabel('时间 (s)', 'FontName', 'Microsoft YaHei');
grid on;

if s.step_t < 1e8
    xline(s.step_t, 'r-', 'BMS 卡死', 'FontName', 'Microsoft YaHei');
end

exportgraphics(f, fullfile(outDir, [s.name '.png']), 'Resolution', 130);
close(f);
end
