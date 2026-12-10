function build_fsbb_auto()
%BUILD_FSBB_AUTO  Copy FSBB.slx and replace the fixed-duty controller with
%   code-driven supervisor (Supervisor.m) + gate generator (GateGenFSBB.m).
%   Power stage, source, load, sensors, scopes and tags of FSBB.slx are kept
%   unchanged; only 'closedloop', 'pwm generator' and 'Constant1' are removed.
%   Saves fsbb_vref_auto.slx next to this file.

here = fileparts(mfilename('fullpath'));
addpath(here);
m    = 'fsbb_vref_auto';
src  = fullfile(here, '..', 'FSBB.slx');
dst  = fullfile(here, [m '.slx']);

if bdIsLoaded('FSBB'), close_system('FSBB', 0); end
load_system(src);
save_system('FSBB', dst);
close_system('FSBB', 0);
if bdIsLoaded(m), close_system(m, 0); end
load_system(dst);
pos = @(x, y, w, h) [x y x+w y+h];

% --- remove the old fixed-duty controller --------------------------------
for b = {'closedloop', 'pwm generator', 'Constant1'}
    blk = [m '/' b{1}];
    if ~isempty(find_system(m, 'SearchDepth', 1, 'Name', b{1}))
        delete_block(blk);
    end
end

% --- bus pre-charge: start from the 48 V nominal bus instead of 0 V ------
try
    set_param([m '/Series RLC Branch2'], 'InitialVoltage', '48');
catch
    warning('fsbb:build', 'could not set bus initial voltage');
end

% --- code controller ------------------------------------------------------
add_block('simulink/User-Defined Functions/MATLAB Function', [m '/Supervisor'], ...
    'Position', pos(120, 60, 220, 130));
set_mfcn_code([m '/Supervisor'], fileread(fullfile(here, 'fcn', 'Supervisor.m')));

add_block('simulink/User-Defined Functions/MATLAB Function', [m '/GateGenFSBB'], ...
    'Position', pos(300, 60, 400, 160));
set_mfcn_code([m '/GateGenFSBB'], fileread(fullfile(here, 'fcn', 'GateGenFSBB.m')));

add_block('simulink/Sources/Clock', [m '/Clock'], 'Position', pos(40, 200, 70, 230));
add_block('simulink/Sources/From Workspace', [m '/vref'], 'Position', pos(40, 120, 100, 150), ...
    'VariableName', 'vref_ts', 'SampleTime', '1e-6', 'Interpolate', 'off', ...
    'OutputAfterFinalValue', 'Holding final value');

% --- logging --------------------------------------------------------------
logv = {'log_Vout', 'From5'; 'log_IL', 'From15'; 'log_Vref', 'vref'};
for k = 1:size(logv, 1)
    add_block('simulink/Sinks/To Workspace', [m '/' logv{k,1}], ...
        'Position', pos(520, 60 + 40*(k-1), 600, 90 + 40*(k-1)), ...
        'VariableName', logv{k,1}, 'SaveFormat', 'Structure With Time', 'SampleTime', '1e-6');
end
add_block('simulink/Sinks/To Workspace', [m '/log_d'], 'Position', pos(520, 180, 600, 210), ...
    'VariableName', 'log_d', 'SaveFormat', 'Structure With Time', 'SampleTime', '1e-6');
add_block('simulink/Sinks/To Workspace', [m '/log_mode'], 'Position', pos(520, 220, 600, 250), ...
    'VariableName', 'log_mode', 'SaveFormat', 'Structure With Time', 'SampleTime', '1e-6');

add_block('simulink/Signal Routing/Mux', [m '/MuxGates'], 'Position', pos(440, 60, 445, 180), 'Inputs', '4');
add_block('simulink/Sinks/To Workspace', [m '/log_S'], 'Position', pos(520, 260, 600, 290), ...
    'VariableName', 'log_S', 'SaveFormat', 'Structure With Time', 'SampleTime', '1e-7');

% --- wiring ---------------------------------------------------------------
P  = @(b) get_param([m '/' b], 'PortHandles');
A  = @(h1, h2) add_line(m, h1, h2, 'autorouting', 'on');

A(P('From5').Outport(1),  P('Supervisor').Inport(1));      % Vout feedback
A(P('From15').Outport(1), P('Supervisor').Inport(4));      % inductor current
A(P('vref').Outport(1),   P('Supervisor').Inport(2));      % bus set-point
A(P('Clock').Outport(1),  P('Supervisor').Inport(3));      % time for 1 us grid
A(P('Supervisor').Outport(1), P('GateGenFSBB').Inport(2)); % d
A(P('Supervisor').Outport(2), P('GateGenFSBB').Inport(3)); % mode
A(P('Clock').Outport(1),  P('GateGenFSBB').Inport(1));     % time for 150 kHz
for k = 1:4
    lh = get_param(P(sprintf('Goto%d', k)).Inport(1), 'Line');
    if lh > 0, delete_line(lh); end
    A(P('GateGenFSBB').Outport(k), P(sprintf('Goto%d', k)).Inport(1));
end
for k = 1:size(logv, 1)
    A(P(logv{k,2}).Outport(1), P(logv{k,1}).Inport(1));
end
A(P('Supervisor').Outport(1), P('log_d').Inport(1));
A(P('Supervisor').Outport(2), P('log_mode').Inport(1));
for k = 1:4
    A(P('GateGenFSBB').Outport(k), P('MuxGates').Inport(k));
end
A(P('MuxGates').Outport(1), P('log_S').Inport(1));

% --- time step ------------------------------------------------------------
set_param(m, 'StopTime', '1.2e-2');
set_param([m '/powergui'], 'SimulationMode', 'Discrete', 'SampleTime', '1e-7');

% --- self-contained default: keep a copy of vref_ts inside the model
% workspace so the .slx opens and runs on its own.  Scripts that assign
% vref_ts in the base workspace still take precedence (base beats model ws).
hws = get_param(m, 'ModelWorkspace');
assignin(hws, 'vref_ts', timeseries([60 60], [0 0.2]));

save_system(m, dst);
fprintf('built %s\n', dst);
end

function set_mfcn_code(blk, code)
%SET_MFCN_CODE  Write the script of a MATLAB Function block.
charts = sfroot().find('-isa', 'Stateflow.EMChart', 'Path', blk);
assert(~isempty(charts), 'MATLAB Function block not found: %s', blk);
charts(1).Script = code;
end