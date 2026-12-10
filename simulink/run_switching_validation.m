function run_switching_validation()
%RUN_SWITCHING_VALIDATION  Steady-state + mode-transition checks on fsbb_switching.slx
%   Vin = 42 V, L = 100 uH, C = 100 uF, R = 18 ohm, 100 kHz, 200 ns dead time.
%   Writes out/switching_validation.csv and out/switching_validation.png.

here = fileparts(mfilename('fullpath'));
old  = pwd; cd(here);
cleanup = onCleanup(@() cd(old));
mdl  = 'fsbb_switching';
load_system(fullfile(here, [mdl '.slx']));
if ~exist(fullfile(here, 'out'), 'dir'), mkdir(fullfile(here, 'out')); end

Vin = 42;
Rl  = 18;
% name, mode, duty, expected Vout (V)
cases = { ...
    'buck_25V',  1, 0.600, Vin * 0.600; ...
    'buck_12V',  1, 0.286, Vin * 0.286; ...
    'boost_60V', 2, 0.300, Vin / 0.700; ...
    'mix_60V',   3, 0.588, Vin * 0.588 / 0.412; ...
    'mix_17V',   3, 0.286, Vin * 0.286 / 0.714};

Tend  = 1e-2;
tstep = 2e-3;
rows  = {};
fig   = figure('Visible', 'off', 'Position', [100 100 1000 800]);
for k = 1:size(cases, 1)
    name = cases{k, 1}; mode = cases{k, 2}; d = cases{k, 3}; vexp = cases{k, 4};
    assignin('base', 'duty_ts', timeseries([d d], [0 Tend]));
    assignin('base', 'mode_ts', timeseries([mode mode], [0 Tend]));
    % pre-charge C so the averaging window is already at the operating point
    set_param([mdl '/C'], 'Setx0', 'on', 'InitialVoltage', num2str(vexp));
    set_param(mdl, 'StopTime', num2str(Tend));
    out = sim(mdl);
    v = out.get('vout_t'); i = out.get('il_t'); g = out.get('gates');
    t = v.time; m = t > t(end) - 1e-3;
    vm = mean(v.signals.values(m));
    vr = max(v.signals.values(m)) - min(v.signals.values(m));
    im = mean(i.signals.values(m));
    ir = max(i.signals.values(m)) - min(i.signals.values(m));
    st = max([max(g.signals.values(:,1).*g.signals.values(:,2)), ...
              max(g.signals.values(:,3).*g.signals.values(:,4))]);
    err = 100 * (vm - vexp) / vexp;
    fprintf('%-9s mode=%d d=%.3f  Vout=%7.3f V (exp %6.2f, err %+5.2f%%)  ripple=%5.3f V  IL=%6.2f A (ripple %5.2f)  shoot=%g\n', ...
        name, mode, d, vm, vexp, err, vr, im, ir, st);
    rows(end+1, :) = {name, mode, d, vm, vexp, err, vr, im, ir, st}; %#ok<AGROW>
    if k <= 3
        subplot(3, 2, k); plot(t * 1e3, v.signals.values); grid on;
        title(sprintf('%s: %s', name, 'Vout')); xlabel('ms'); ylabel('V');
        subplot(3, 2, k + 3); plot(t * 1e3, i.signals.values); grid on;
        title(sprintf('%s: %s', name, 'IL')); xlabel('ms'); ylabel('A');
    end
end

T = cell2table(rows, 'VariableNames', {'case', 'mode', 'duty', 'Vout_V', 'Vexp_V', ...
    'err_pct', 'Vripple_V', 'IL_A', 'ILripple_A', 'shoot_through'});
writetable(T, fullfile(here, 'out', 'switching_validation.csv'));
saveas(fig, fullfile(here, 'out', 'switching_validation.png'));
close(fig);

% --- mode transition: 60 V boost -> 12 V buck at 2 ms ----------------------
assignin('base', 'duty_ts', timeseries([0.300 0.286], [0 tstep]));
assignin('base', 'mode_ts', timeseries([2 1], [0 tstep]));
set_param([mdl '/C'], 'Setx0', 'on', 'InitialVoltage', '60');
set_param(mdl, 'StopTime', '1.2e-2');
out = sim(mdl);
v = out.get('vout_t'); i = out.get('il_t');
t = v.time;
after = t > 1e-2;
fprintf('transition boost60->buck12: Vout(10-12ms)=%.3f V  IL=%.2f A  (expect 12 V)\n', ...
    mean(v.signals.values(after)), mean(i.signals.values(after)));
fig2 = figure('Visible', 'off', 'Position', [100 100 900 500]);
subplot(2, 1, 1); plot(t * 1e3, v.signals.values); grid on; ylabel('Vout (V)');
title('mode transition: boost 60 V -> buck 12 V at 2 ms'); xlabel('ms');
subplot(2, 1, 2); plot(t * 1e3, i.signals.values); grid on; ylabel('IL (A)'); xlabel('ms');
saveas(fig2, fullfile(here, 'out', 'switching_transition.png'));
close(fig2);
end