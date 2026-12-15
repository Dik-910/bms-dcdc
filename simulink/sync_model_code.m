function sync_model_code(varargin)
%SYNC_MODEL_CODE  Copy fcn/*.m code into the MATLAB Function blocks of a model
%   without touching the block layout / wiring.  Use this after editing
%   fcn/Supervisor.m etc. when the model was hand-arranged (fsbb_cascade_sw.slx)
%   or when you do not want to rebuild from build_cascade_sw.
%
%   sync_model_code                % fsbb_vref_auto, fsbb_cascade_sw, bms_dcdc_joint
%   sync_model_code('fsbb_vref_auto')
here  = fileparts(mfilename('fullpath'));
fcns  = dir(fullfile(here, 'fcn', '*.m'));
if nargin == 0, models = {'fsbb_vref_auto', 'fsbb_cascade_sw', 'bms_dcdc_joint'}; else, models = varargin; end
rt = sfroot();
for i = 1:numel(models)
    m = models{i};
    load_system(fullfile(here, [m '.slx']));
    n = 0;
    for k = 1:numel(fcns)
        [~, fn] = fileparts(fcns(k).name);
        blk = [m '/' fn];
        if getSimulinkBlockHandle(blk) < 0, continue; end
        try
            ch = rt.find('-isa', 'Stateflow.EMChart', 'Path', blk);
            if isempty(ch), continue; end
            ch(1).Script = fileread(fullfile(here, 'fcn', fcns(k).name));
            n = n + 1;
        catch err
            fprintf('[sync] %s/%s skipped: %s\n', m, fn, err.message);
        end
    end
    save_system(m);
    fprintf('[sync] %s: %d MATLAB Function blocks updated\n', m, n);
end
end
