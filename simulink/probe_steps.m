% probe_steps.m -- Vref step scenario 60 -> 24 -> 12 -> 42 -> 60 on fsbb_vref_auto
% The model itself has a Constant "vref"; for the step test this script runs a
% throw-away copy in which that Constant is replaced by a From Workspace block,
% so the user-facing model stays editable in the GUI.
base = fileparts(mfilename('fullpath'));
m    = 'fsbb_vref_auto';
tmp  = 'fsbb_probe_steps';
copyfile(fullfile(base, [m '.slx']), fullfile(base, [tmp '.slx']));
load_system([base filesep tmp]);
p0 = get_param([tmp '/vref'], 'Position');
delete_line(tmp, 'vref/1', 'Supervisor/2');
delete_block([tmp '/vref']);
add_block('simulink/Sources/From Workspace', [tmp '/vref'], 'Position', p0, ...
    'VariableName', 'vref_ts', 'SampleTime', '1e-6', 'Interpolate', 'off', ...
    'OutputAfterFinalValue', 'Holding final value');
add_line(tmp, 'vref/1', 'Supervisor/2', 'autorouting', 'on');

Tend = 0.150;   % 30 ms per segment: the 1 kHz LC ring has decayed before the window
set_param(tmp, 'StopTime', num2str(Tend));
edges = [0 0.030 0.060 0.090 0.120];   % value holds from edges(k) to edges(k+1)/(end)
vrefs = [60 24 12 42 60];
assignin('base', 'vref_ts', timeseries(vrefs, edges));
fprintf('blocktype=%s hasWS=%d\n', get_param([tmp '/vref'],'BlockType'), get_param(tmp,'ModelWorkspace').hasVariable('vref_ts'));
sim(tmp);
R0 = log_Vref.signals.values; fprintf('rv size=%d min=%.1f max=%.1f\n', numel(R0), min(R0), max(R0));
V = log_Vout; d = log_d; IL = log_IL; R = log_Vref; md = log_mode;
t = V.time; v = V.signals.values; dv = d.signals.values;
il = IL.signals.values; rv = R.signals.values; mv = md.signals.values;

fprintf(' seg  Vref   final   err%%  ripple    d   mode\n');
for k = 1:numel(vrefs)
    if k == numel(vrefs), t1 = Tend; else, t1 = edges(k+1); end
    t0 = max(t1 - 2e-3, 5e-3);          % last 2 ms of the segment = settled
    w = t >= t0 & t < t1;
    vv = v(w);
    fprintf('  %d   %3g  %7.2f  %6.2f  %6.3f  %5.3f  %d\n', k, vrefs(k), vv(end), ...
        100*(vv(end)-vrefs(k))/vrefs(k), max(vv)-min(vv), mean(dv(w)), mv(find(w, 1, 'last')));
end

fig = figure('Visible', 'off');
n = min([numel(t) numel(v) numel(rv)]); t = t(1:n); v = v(1:n); rv = rv(1:n);
subplot(3,1,1); plot(t(:)*1e3, v(:), 'b', t(:)*1e3, rv(:), 'r--'); grid on; ylabel('Vout / Vref (V)');
legend('Vout', 'Vref', 'Location', 'best'); title('Vref 60->24->12->42->60 V (FSBB plant, 48 V, 150 kHz)');
subplot(3,1,2); plot(t(:)*1e3, dv(1:n)); grid on; ylabel('duty d');
subplot(3,1,3); plot(t(:)*1e3, mv(1:n)); grid on; ylabel('mode'); xlabel('t (ms)');
print(fig, fullfile(base, 'out', 'fsbb_vref_steps.png'), '-dpng', '-r110'); close(fig);
T = table(vrefs(:), t(1:numel(vrefs))*0, 'VariableNames', {'vref', 'pad'});
writematrix([t(:) v(:) dv(:) mv(:) rv(:) il(:)], fullfile(base, 'out', 'fsbb_vref_steps.csv'));
fprintf('overall Vout max %.2f @ %.2f ms, min %.2f, IL max %.2f min %.2f\n', ...
    max(v), t(find(v == max(v), 1))*1e3, min(v), max(il), min(il));
fprintf('wrote out/fsbb_vref_steps.png / .csv\n');

try, set_param(tmp,'Dirty','off'); end
close_system(tmp, 0);
delete(fullfile(base, [tmp '.slx']));
save(fullfile(base, 'out', 'fsbb_vref_steps.mat'), 't', 'v', 'dv', 'il', 'rv', 'mv', 'vrefs', 'edges');