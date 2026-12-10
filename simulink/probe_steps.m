% probe_steps.m -- Vref step scenario 60 -> 24 -> 12 -> 42 -> 60 on fsbb_vref_auto
base = fileparts(mfilename('fullpath'));
m = 'fsbb_vref_auto';
load_system(m);
Tend = 0.100;
set_param(m, 'StopTime', num2str(Tend));
edges = [0 0.020 0.040 0.060 0.080];   % value holds from edges(k) to edges(k+1)/(end)
vrefs = [60 24 12 42 60];
assignin(get_param('fsbb_vref_auto', 'ModelWorkspace'), 'vref_ts', timeseries(vrefs, edges));
sim(m);
V = evalin('base', 'log_Vout'); d = evalin('base', 'log_d');
IL = evalin('base', 'log_IL'); R = evalin('base', 'log_Vref');
md = evalin('base', 'log_mode');
t = V.time; v = V.signals.values; dv = d.signals.values;
il = IL.signals.values; rv = R.signals.values; mv = md.signals.values;

fprintf(' seg  Vref   final   err%%  ripple    d   mode\n');
for k = 1:numel(vrefs)
    t0 = edges(k); t1 = min(edges(min(k+1, numel(edges))) + (k == numel(edges))*Tend, Tend);
    if k == numel(vrefs), t1 = Tend; end
    w = t >= t1 - 3e-3 & t < t1;
    vv = v(w); vv = vv(:);
    fprintf('  %d   %3g  %7.2f  %6.2f  %6.3f  %5.3f  %d\n', k, vrefs(k), vv(end), ...
        100*(vv(end)-vrefs(k))/vrefs(k), max(vv)-min(vv), mean(dv(w)), mv(find(w,1,'last')));
end
fprintf('overall Vout max %.2f @ %.2f ms, min %.2f, IL max %.2f min %.2f\n', max(v), 1e3*t(find(v==max(v),1)), min(v), max(il), min(il));
% per-step settling: overshoot and 2% settle time
k0 = find(t >= 1e-3, 1, 'last');
for k = 2:numel(vrefs)
    hi = edges(min(k+1, numel(edges))) + (k == numel(vrefs)) * Tend;
    idx = t >= edges(k) & t < hi;
    vv = v(idx); tt = t(idx);
    vf = vv(end); target = vrefs(k);
    cross = find(sign(vv - target) ~= sign(vv(1) - target), 1);
    if isempty(cross), cross = 1; end
    seg2 = vv(cross:end);
    over = 100 * max(abs(seg2 - target)) / target;
    settle = tt(find(abs(vv - target) > 0.02 * target, 1, 'last'));
    if isempty(settle), settle = edges(k); end
    fprintf('  step %d -> %g V: overshoot/dev %.1f%%, settle(2%%) %.1f ms\n', k-1, target, over, 1e3*(settle - edges(k)));
end
save(fullfile(base, 'out', 'fsbb_vref_steps.mat'), 't', 'v', 'rv', 'dv', 'mv', 'il');

f = figure('Visible', 'off', 'Position', [0 0 1200 800]);
subplot(3,1,1);
v = v(:); rv = rv(:); t = t(:);
n = min(numel(t), numel(rv));
plot(t(1:n)*1e3, v(1:n), 'b', 'LineWidth', 1.2); hold on; grid on;
plot(t(1:n)*1e3, rv(1:n), 'r--', 'LineWidth', 1.0);
ylabel('V_{out} / V_{ref} [V]'); legend('V_{out}', 'V_{ref}');
title('FSBB code-driven PI/PWM: Vref 60-24-12-42-60 V');
subplot(3,1,2); plot(t*1e3, dv, 'LineWidth', 1.2); grid on; ylabel('duty d');
subplot(3,1,3); plot(t*1e3, il, 'LineWidth', 1.0); grid on; ylabel('i_L [A]'); xlabel('t [ms]');
if ~exist(fullfile(base,'out'),'dir'), mkdir(fullfile(base,'out')); end
print(f, fullfile(base, 'out', 'fsbb_vref_steps.png'), '-dpng', '-r120'); close(f);

T = table(t, v, rv, dv, mv, il, 'VariableNames', {'t_s','vout_V','vref_V','duty','mode','iL_A'});
writetable(T, fullfile(base, 'out', 'fsbb_vref_steps.csv'));
close_system(m, 0);