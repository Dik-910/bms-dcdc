% probe_vrefs.m -- steady-state check of fsbb_vref_auto for several Vref
m = 'fsbb_vref_auto';
load_system(m);
set_param(m, 'StopTime', '20e-3');
vrefs = [24 12 60 42];
fprintf('%-5s %8s %8s %8s %6s %8s %8s\n', 'Vref', 'Vout_end', 'mean_1ms', 'ripple', 'd', 'IL_mean', 'mode');
for v = vrefs
    assignin(get_param('fsbb_vref_auto', 'ModelWorkspace'), 'vref_ts', timeseries(v, [0 1]));
    sim(m);
    V = evalin('base', 'log_Vout'); d = evalin('base', 'log_d'); IL = evalin('base', 'log_IL');
    mode = evalin('base', 'log_mode');
    t = V.time; vv = V.signals.values; dv = d.signals.values; il = IL.signals.values;
    w = t >= t(end) - 1e-3;
    fprintf('%-5g %8.3f %8.3f %8.3f %6.3f %8.3f %6.0f\n', v, vv(end), mean(vv(w)), max(vv(w))-min(vv(w)), ...
        mean(dv(w)), mean(il(w)), mode.signals.values(end));
    fprintf('   peaks: Vout max %.2f min %.2f, IL max %.2f min %.2f\n', max(vv), min(vv), max(il), min(il));
end
close_system(m, 0);