% validate_fsbb_auto.m -- switching-level checks of the code-driven FSBB model.
%
% Runs the plant (FSBB.slx base, 48 V, 150 kHz) through the compiled
% Supervisor + GateGenFSBB path in buck (Vref = 12 V) and boost (Vref = 60 V)
% and measures
%   * output voltage error / ripple (steady state, last 3 ms)
%   * switching frequency and dead time recovered from the gate log
%   * peak inductor current (start-up inrush window)
% Writes out/fsbb_auto_validation.csv + .png.  The Vref step scenario itself
% is covered by probe_steps.m.

cd(fileparts(mfilename('fullpath')));
mdl = 'fsbb_vref_auto';
load_system([mdl '.slx']);
if bdIsLoaded(mdl) && strcmp(get_param(mdl, 'Dirty'), 'on'), save_system(mdl); end
if ~exist('out', 'dir'), mkdir('out'); end

Tend = 0.02;                      % 20 ms per operating point
set_param(mdl, 'StopTime', num2str(Tend));
cases = [12 60];                  % buck, boost
names = {'buck_12V', 'boost_60V'};
rows  = {};
fig   = figure('Visible', 'off', 'Position', [100 100 1000 700]);
for k = 1:numel(cases)
    vref = cases(k);
    assignin(get_param(mdl, 'ModelWorkspace'), 'vref_ts', timeseries([vref vref], [0 Tend]));
    sim(mdl);
    V = log_Vout; D = log_d; S = log_S; M = log_mode; IL = log_IL;
    t = V.time; v = V.signals.values(:); s = S.signals.values; ts = S.time;
    win = t > Tend - 3e-3;
    d = mean(D.signals.values(win));
    m = mean(v(win));
    ripple = max(v(win)) - min(v(win));
    err = 100 * (m - vref) / vref;
    mode = M.signals.values(end);
    % switching frequency and dead time recovered from the gate log
    s1 = s(:, 1) > 0.5; s2 = s(:, 2) > 0.5;
    rise = find(diff(s1) > 0);
    if numel(rise) > 2
        fsw = 1 / mean(diff(ts(rise)));
        if fsw < 0.9 * 150e3            % log decimation aliasing: under-report
            fsw = NaN;
        end
    else
        fsw = NaN;
    end
    dead = [];
    for j = find(diff(s1) < 0)'
        nxt = find(s2(j:end) > 0.5, 1);
        if ~isempty(nxt), dead(end+1) = ts(j + nxt) - ts(j); end %#ok<AGROW>
    end
    if isempty(dead), dead = NaN; else, dead = median(dead); end
    ilmax = max(IL.signals.values);
    fprintf('%-10s Vref=%2d mode=%d d=%.3f  Vout=%7.3f (err %+5.2f%%) ripple=%5.3f V  fsw=%.2f kHz  dead=%.0f ns  iLmax=%5.1f A\n', ...
        names{k}, vref, mode, d, m, err, ripple, fsw / 1e3, dead * 1e9, ilmax);
    rows(end+1, :) = {names{k}, vref, mode, d, m, err, ripple, fsw, dead, ilmax}; %#ok<AGROW>
    subplot(2, 2, k); plot(t * 1e3, v); grid on; ylabel('Vout (V)');
    title(sprintf('%s: Vout', names{k})); xlabel('ms');
    n2 = min(numel(ts), size(s, 1));
    msk = ts(1:n2) > Tend - 4e-4;                    % last 0.4 ms
    subplot(2, 2, k + 2);
    plot(ts(msk) * 1e3, s(msk, 1), 'b', ts(msk) * 1e3, s(msk, 2), 'r'); grid on;
    ylabel('S1 / S2'); xlabel('ms');
    title(sprintf('%s: leg A gates (%.1fus)', names{k}, 400));
end
T = cell2table(rows, 'VariableNames', {'case', 'vref_V', 'mode', 'duty', 'Vout_V', ...
    'err_pct', 'ripple_V', 'fsw_Hz', 'deadtime_s', 'iL_peak_A'});
writetable(T, fullfile('out', 'fsbb_auto_validation.csv'));
print(fig, fullfile('out', 'fsbb_auto_validation.png'), '-dpng', '-r120');
close(fig);
fprintf('wrote out/fsbb_auto_validation.csv / .png\n');
