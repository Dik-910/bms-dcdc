function results = run_joint_model()
%RUN_JOINT_MODEL 跑四个场景，出图、导 CSV、打印关键事件。
%
% 场景 A 放电到欠压：SOC 从 12% 掉到 10%，降额 → 限流 → 停机，占空比归零
% 场景 B 充电到过充：SOC 从 94% 升到 95%，充电限流归零 → 停机
% 场景 C 心跳丢失  ：BMS 在 60s 卡死，从机 500ms 后自行封锁 PWM（失效安全）
% 场景 D 动态母线  ：60 → 24 → 12 → 42 → 60 V，每 10s 一步。
%                    D 同时走 BUCK / BOOST / MIX 三种模式，是验证自动模式
%                    切换和 Kp/Ki 调度的主场景（项目规划第二步）。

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
    'name',   {'A_discharge', 'B_charge', 'C_hb_loss', 'D_vref_step', 'E_cascade'}, ...
    'title',  {'放电到欠压：SOC 12% -> 10%', '充电到过充：SOC 94% -> 95%', ...
               '心跳丢失：BMS 卡死 500ms 后停机', '动态母线：60->24->12->42->60V', ...
               '两级降压：12V 中间总线 -> 5V/3.5V'}, ...
    'soc0',   {0.120, 0.940, 0.600, 0.600, 0.600}, ...
    'trip',   {10, 95, 10, 0, 0}, ...
    'isrc',   {0, 6, 0, 0, 0}, ...
    'tstop',  {450, 320, 100, 55, 55}, ...
    'step_t', {1e9, 1e9, 60, 1e9, 1e9});

% 每个场景的上位机 Vref 指令（CAN b5）。From Workspace 关闭插值 = 阶跃。
vrefs = { ...
    timeseries(60, [0 1e9]), ...
    timeseries(60, [0 1e9]), ...
    timeseries(60, [0 1e9]), ...
    timeseries([60 24 12 42 60], [0 10 20 30 40]), ...
    timeseries([60 24 12 5 3.5], [0 10 20 30 40])};

results = struct('name', {}, 't', {}, 'soc', {}, 'vbus', {}, 'vref', {}, ...
    'ibat', {}, 'duty', {}, 'prot', {}, 'timeout', {}, 'mode', {}, 'kp', {}, 'ki', {}, ...
    'v1', {}, 'v2', {}, 'd2', {});

for i = 1:numel(scenarios)
    s = scenarios(i);
    assignin('base', 'vref_cmd_ts', vrefs{i});
    set_param(mdl, 'StopTime', num2str(s.tstop));
    set_param([mdl '/Delay_SOC'], 'InitialCondition', num2str(s.soc0));
    set_param([mdl '/Delay_Vbat'], 'InitialCondition', num2str(pack_ocv(s.soc0)));
    set_param([mdl '/Icharger'], 'Value', num2str(s.isrc));
    set_param([mdl '/BMS_alive'], 'Time', num2str(s.step_t));
    set_param([mdl '/Delay_Vref'], 'InitialCondition', num2str(vrefs{i}.Data(1)));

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
    r.mode    = out.Mode.Data;
    r.kp      = out.Kp.Data;
    r.ki      = out.Ki.Data;
    r.v1      = out.V1.Data;
    r.v2      = out.V2.Data;
    r.d2      = out.D2.Data;
    results(end + 1) = r; %#ok<AGROW>

    plot_scenario(r, s, outDir);
    % 降采样到 10Hz，避免几十万行的 CSV
    idx = 1:100:numel(r.t);
    writetable(table(r.t(idx), r.soc(idx) * 100, r.vbus(idx), r.vref(idx), ...
        r.ibat(idx), r.duty(idx) * 100, r.prot(idx), r.timeout(idx), ...
        r.mode(idx), r.kp(idx), r.ki(idx), r.v1(idx), r.v2(idx), r.d2(idx), ...
        'VariableNames', {'t_s', 'soc_pct', 'vbus_V', 'vref_V', 'ibat_A', ...
        'duty_pct', 'prot', 'timeout', 'mode', 'kp', 'ki', 'v1_V', 'v2_V', 'd2'}), ...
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

% 首拍 enable=0、末拍可能已停机；取"起动后"和"停机前"两个有效点
i0 = find(r.t >= 1, 1);
if isempty(i0)
    i0 = 1;
end
% 只有持续 200ms 以上的占空比归零才算停机，避免模式切换单点凹陷误判
zero = r.duty < 0.005 & r.t > 1;
w = movsum(double(zero), 201, 'Endpoints', 'shrink');
k0 = find(w == 201, 1);
if isempty(k0)
    kz = [];
else
    kz = max(k0 - 200, 1);
end
if isempty(kz)
    i1 = numel(r.t);
else
    i1 = max(kz - 1, i0);
end

fprintf('  SOC   %5.2f%% -> %5.2f%%\n', r.soc(1) * 100, r.soc(end) * 100);
fprintf('  Vbus  %5.1fV -> %5.1fV (末段目标 %.1fV)\n', r.vbus(i0), r.vbus(i1), r.vref(i1));
fprintf('  Ibat  %5.2fA -> %5.2fA\n', r.ibat(i0), r.ibat(i1));
fprintf('  占空比 %5.1f%% -> %5.1f%%\n', r.duty(i0) * 100, r.duty(i1) * 100);
fprintf('  Kp    %.4f -> %.4f   Ki %.2f -> %.2f\n', r.kp(i0), r.kp(i1), r.ki(i0), r.ki(i1));
fprintf('  模式  %s\n', mode_name(r.mode));

if any(strcmp(s.name, {'D_vref_step', 'E_cascade'}))
    edges = [0 10 20 30 40 55];
    for k = 1:5
        idx = r.t >= edges(k) & r.t < edges(k + 1);
        if any(idx)
            fprintf('  %2.0f-%2.0f s: Vref %4.1fV  Vbus 平均 %5.2fV  V1 %5.2fV  V2 %5.2fV  mode=%d\n', ...
                edges(k), edges(k + 1), mean(r.vref(idx)), mean(r.vbus(idx)), ...
                mean(r.v1(idx)), mean(r.v2(idx)), round(median(r.mode(idx))));
        end
    end
end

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

function s = mode_name(mode)
% 把模式序列压缩成 "2(BOOST) -> 1(BUCK)" 这样的事件串
names = {'STOP', 'BUCK', 'BOOST', 'MIX'};
mode = round(mode(:)');
d = [1, find(diff(mode) ~= 0) + 1];
parts = cell(1, numel(d));
for i = 1:numel(d)
    m = mode(d(i)) + 1;
    if m < 1 || m > 4
        m = 1;
    end
    parts{i} = sprintf('%d(%s)', mode(d(i)), names{m});
end
s = strjoin(parts, ' -> ');
end

function plot_scenario(r, s, outDir)
f = figure('Visible', 'off', 'Position', [100 100 900 760], 'Color', 'w');
tl = tiledlayout(f, 4, 1, 'TileSpacing', 'compact', 'Padding', 'compact');
title(tl, s.title, 'FontName', 'Microsoft YaHei', 'FontSize', 13);

nexttile;
plot(r.t, r.soc * 100, 'LineWidth', 1.6, 'Color', [0.00 0.45 0.74]); hold on;
if s.trip > 0
    yline(s.trip, 'r--', sprintf('限值 %d%%', s.trip), 'FontName', 'Microsoft YaHei');
end
ylabel('SOC (%)', 'FontName', 'Microsoft YaHei'); grid on;

nexttile;
plot(r.t, r.vbus, 'LineWidth', 1.6, 'Color', [0.85 0.33 0.10]); hold on;
plot(r.t, r.vref, 'k--', 'LineWidth', 1.0);
if max(abs(r.v1 - r.vbus)) > 0.3
    plot(r.t, r.v1, ':', 'LineWidth', 1.4, 'Color', [0.00 0.45 0.74]);
end
ylabel('母线电压 (V)', 'FontName', 'Microsoft YaHei');
if max(abs(r.v1 - r.vbus)) > 0.3
    legend({'实测 Vbus', '参考值 Vref', 'V1 (中间总线)'}, 'Location', 'best', 'FontName', 'Microsoft YaHei');
else
    legend({'实测 Vbus', '参考值 Vref'}, 'Location', 'best', 'FontName', 'Microsoft YaHei');
end
grid on;

nexttile;
yyaxis left;
plot(r.t, r.ibat, 'LineWidth', 1.6, 'Color', [0.47 0.67 0.19]);
ylabel('电池电流 (A)', 'FontName', 'Microsoft YaHei');
yyaxis right;
plot(r.t, r.duty * 100, 'LineWidth', 1.6, 'Color', [0.49 0.18 0.56]);
ylabel('占空比 (%)', 'FontName', 'Microsoft YaHei');
grid on;

nexttile;
yyaxis left;
plot(r.t, r.kp, 'LineWidth', 1.6, 'Color', [0.00 0.45 0.74]);
ylabel('Kp', 'FontName', 'Microsoft YaHei');
yyaxis right;
plot(r.t, r.ki, 'LineWidth', 1.6, 'Color', [0.64 0.08 0.18]);
ylabel('Ki', 'FontName', 'Microsoft YaHei');
xlabel('时间 (s)', 'FontName', 'Microsoft YaHei');
grid on;

if s.step_t < 1e8
    xline(s.step_t, 'r-', 'BMS 卡死', 'FontName', 'Microsoft YaHei');
end

exportgraphics(f, fullfile(outDir, [s.name '.png']), 'Resolution', 130);
close(f);
end