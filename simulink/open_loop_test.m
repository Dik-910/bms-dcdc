% open_loop_test.m -- plant with a frozen duty: is the 1 kHz wobble the plant/solver?
base = fileparts(mfilename('fullpath'));
m = 'fsbb_vref_auto';
tmp = 'fsbb_openloop';
copyfile(fullfile(base, [m '.slx']), fullfile(base, [tmp '.slx']));
load_system([base filesep tmp]);
set_param(tmp, 'StopTime', '0.03');
% feed GateGenFSBB.d from a Constant, keep mode from Supervisor
delete_line(tmp, 'Supervisor/1', 'GateGenFSBB/2');
add_block('simulink/Sources/Constant', [tmp '/dtest'], ...
    'Value', '0.492', 'Position', [40 300 70 320]);
add_line(tmp, 'dtest/1', 'GateGenFSBB/2', 'autorouting', 'on');
set_param([tmp '/vref'], 'Value', '24');
sim(tmp);
t = log_Vout.time; v = log_Vout.signals.values(:);
w = t >= 0.025;
fprintf('frozen d=0.492: mean %.2f V, p2p %.3f V over last 5 ms\n', mean(v(w)), max(v(w))-min(v(w)));
close_system(tmp, 0); delete(fullfile(base, [tmp '.slx']));
