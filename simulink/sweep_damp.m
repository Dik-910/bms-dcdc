% sweep_damp.m -- steady ripple vs damping gain and iL filter corner
base = fileparts(mfilename('fullpath'));
mdl = 'fsbb_vref_auto';
load_system(fullfile(base, [mdl '.slx']));
ch = sfroot().find('-isa', 'Stateflow.EMChart', '-and', 'Path', [mdl '/Supervisor']);
src = fileread(fullfile(base, 'fcn', 'Supervisor.m'));
vs = [12 24 42 60];
fcs = [40e3];
kds = [0.10 0.20 0.40 0.60];
fprintf('%8s %5s | %7s %7s %7s %7s\n', 'fc', 'Kd', vs);
for fc = fcs
    for kd = kds
        code = strrep(src, 'fc_i = 12000;', sprintf('fc_i = %g;', fc));
        code = strrep(code, 'Kdamp = 0.10;', sprintf('Kdamp = %.2f;', kd));
        ch(1).Script = code;
        r = zeros(1, 4);
        for k = 1:4
            set_param([mdl '/vref'], 'Value', num2str(vs(k)));
            set_param(mdl, 'StopTime', '0.040');
            sim(mdl);
            t = log_Vout.time; v = log_Vout.signals.values(:);
            w = t >= 0.037;
            r(k) = max(v(w)) - min(v(w));
        end
        fprintf('%8.0f %5.2f | %7.3f %7.3f %7.3f %7.3f\n', fc, kd, r);
    end
end
close_system(mdl, 0);
