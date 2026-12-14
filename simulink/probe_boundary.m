% probe_boundary.m -- mode-boundary and mixed-mode region around Vin=48 V
% The closed loop switches modes with a 3 V hysteresis (Vref ~ Vin); this
% sweep checks 44..52 V so the 45..51 V band is not left unverified.
m = 'fsbb_vref_auto';
load_system(m);
set_param(m, 'StopTime', '40e-3');
vrefs = [44 45 46 47 48 49 50 51 52];
fprintf('%-5s %8s %8s %8s %6s %7s %6s %6s\n', ...
        'Vref', 'Vout', 'err%', 'ripple', 'd', 'IL', 'mode', 'sw');
for v = vrefs
    set_param([m '/vref'], 'Value', num2str(v));
    sim(m);
    V = evalin('base', 'log_Vout');
    d = evalin('base', 'log_d');
    IL = evalin('base', 'log_IL');
    mode = evalin('base', 'log_mode');
    t = V.time; vv = V.signals.values; dv = d.signals.values;
    il = IL.signals.values; md = mode.signals.values;
    w = t >= t(end) - 5e-3;
    mw = md(w);
    fprintf('%-5g %8.3f %8.2f %8.4f %6.3f %7.3f %6.0f %6d\n', v, mean(vv(w)), ...
        (mean(vv(w)) / v - 1) * 100, max(vv(w)) - min(vv(w)), mean(dv(w)), ...
        mean(il(w)), mw(end), sum(abs(diff(mw))));
end
close_system(m, 0);
