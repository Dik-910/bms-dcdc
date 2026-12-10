function build_fsbb_switching()
%BUILD_FSBB_SWITCHING  Programmatic four-switch buck-boost switching model.
%   Vin = 42 V (13S LFP nominal), L = 100 uH, C = 100 uF, R = 18 ohm (200 W @ 60 V),
%   fsw = 100 kHz, dead time 200 ns, fixed step 100 ns.
%   duty_cmd / mode_cmd are read from the base workspace at run time.
%   Saves fsbb_switching.slx next to this file.

here = fileparts(mfilename('fullpath'));
m    = 'fsbb_switching';
if bdIsLoaded(m), close_system(m, 0); end
if exist(fullfile(here, [m '.slx']), 'file'), delete(fullfile(here, [m '.slx'])); end
new_system(m);
load_system('sps_lib');
pos = @(x, y, w, h) [x y x+w y+h];

% --- power stage -----------------------------------------------------------
add_block('sps_lib/powergui', [m '/powergui'], 'Position', pos(20, 20, 70, 70));
add_block('sps_lib/Sources/DC Voltage Source', [m '/Vdc'], 'Position', pos(80, 100, 120, 170), 'Amplitude', '42');
for k = 1:4
    add_block('sps_lib/Power Electronics/Mosfet', sprintf('%s/Q%d', m, k), ...
        'Position', pos(160 + 180*mod(k-1,2), 100 + 180*floor((k-1)/2), 30, 60), ...
        'Orientation', 'right', 'Ron', '0.01');
end
add_block('sps_lib/Passives/Series RLC Branch', [m '/L'], 'Position', pos(330, 180, 370, 240), ...
    'BranchType', 'L', 'Inductance', '100e-6');
add_block('sps_lib/Passives/Series RLC Branch', [m '/C'], 'Position', pos(520, 300, 560, 360), ...
    'BranchType', 'C', 'Capacitance', '100e-6');
add_block('sps_lib/Passives/Series RLC Branch', [m '/Rload'], 'Position', pos(620, 300, 660, 360), ...
    'BranchType', 'R', 'Resistance', '18');
add_block('sps_lib/Sensors and Measurements/Current Measurement', [m '/IL'], ...
    'Position', pos(250, 180, 290, 220), 'Orientation', 'right');
add_block('sps_lib/Sensors and Measurements/Voltage Measurement', [m '/Vmeas'], ...
    'Position', pos(700, 300, 740, 340), 'Orientation', 'right');
for k = 1:6
    add_block('sps_lib/Utilities/Ground', sprintf('%s/G%d', m, k), 'Position', pos(80 + 120*(k-1), 400, 20, 20));
end

% --- gate generator --------------------------------------------------------
add_block('simulink/Sources/Clock', [m '/Clock'], 'Position', pos(80, 250, 110, 280));
add_block('simulink/Sources/From Workspace', [m '/duty'], 'Position', pos(80, 300, 130, 330), ...
    'VariableName', 'duty_ts', 'SampleTime', '1e-7', 'Interpolate', 'off', 'OutputAfterFinalValue', 'Holding final value');
add_block('simulink/Sources/From Workspace', [m '/mode'], 'Position', pos(80, 350, 130, 380), ...
    'VariableName', 'mode_ts', 'SampleTime', '1e-7', 'Interpolate', 'off', 'OutputAfterFinalValue', 'Holding final value');
add_block('simulink/User-Defined Functions/MATLAB Function', [m '/GateGen'], 'Position', pos(160, 250, 240, 380));
gcode = fileread(fullfile(here, 'fcn', 'GateGen.m'));
set_mfcn_code([m '/GateGen'], gcode);

% --- power connections -----------------------------------------------------
P  = @(b) get_param([m '/' b], 'PortHandles');
ln = @(a, ap, b, bp) add_line(m, P(a).(ap)(1), P(b).(bp)(1));
% terminal facts (measured): DC source LConn = -, RConn = +;
% MOSFET LConn = drain, RConn = source (body diode S->D).
ln('Vdc', 'RConn', 'Q1', 'LConn');          % Vin+ -> Q1 drain
ln('Q1', 'RConn', 'Q2', 'LConn');           % node A  -> Q2 drain
ln('Q2', 'RConn', 'G1', 'LConn');           % Q2 source -> 0
ln('Vdc', 'LConn', 'G2', 'LConn');          % Vin- -> 0
ln('Q1', 'RConn', 'IL', 'LConn');           % node A -> IL
ln('IL', 'RConn', 'L', 'LConn');            % IL -> L
ln('L', 'RConn', 'Q3', 'RConn');            % L -> node B (Q3 source)
ln('L', 'RConn', 'Q4', 'LConn');            % node B -> Q4 drain
ln('Q4', 'RConn', 'G3', 'LConn');           % Q4 source -> 0
ln('Q3', 'LConn', 'C', 'LConn');            % Vout+ -> C
ln('C', 'RConn', 'G4', 'LConn');
ln('Q3', 'LConn', 'Rload', 'LConn');
ln('Rload', 'RConn', 'G5', 'LConn');
add_line(m, P('Q3').LConn(1), P('Vmeas').LConn(1));
add_line(m, P('Vmeas').LConn(2), P('G6').LConn(1));
for k = 1:4
    add_line(m, sprintf('GateGen/%d', k), sprintf('Q%d/1', k));
end

% --- logging ---------------------------------------------------------------
add_block('simulink/Signal Routing/Mux', [m '/MuxGates'], 'Position', pos(280, 250, 285, 400), 'Inputs', '4');
for k = 1:4
    add_line(m, sprintf('GateGen/%d', k), sprintf('MuxGates/%d', k));
end
add_block('simulink/Sinks/To Workspace', [m '/logGates'], 'Position', pos(360, 250, 420, 290), ...
    'VariableName', 'gates', 'SaveFormat', 'Structure With Time', 'SampleTime', '1e-7');
add_line(m, 'MuxGates/1', 'logGates/1');
add_block('simulink/Sinks/To Workspace', [m '/logVout'], 'Position', pos(800, 300, 860, 340), ...
    'VariableName', 'vout_t', 'SaveFormat', 'Structure With Time', 'SampleTime', '1e-7');
add_line(m, 'Vmeas/1', 'logVout/1');
add_block('simulink/Sinks/To Workspace', [m '/logIL'], 'Position', pos(400, 180, 460, 220), ...
    'VariableName', 'il_t', 'SaveFormat', 'Structure With Time', 'SampleTime', '1e-7');
add_line(m, 'IL/1', 'logIL/1');

% --- clock -> GateGen ------------------------------------------------------
add_line(m, 'Clock/1', 'GateGen/1');
add_line(m, 'duty/1', 'GateGen/2');
add_line(m, 'mode/1', 'GateGen/3');

% --- solver / plant --------------------------------------------------------
set_param(m, 'Solver', 'FixedStepDiscrete', 'FixedStep', '1e-7', 'StopTime', '4e-3');
set_param([m '/powergui'], 'SimulationMode', 'Discrete', 'SampleTime', '1e-7');
set_param(m, 'SaveTime', 'on', 'TimeSaveName', 't_out');
save_system(m, fullfile(here, [m '.slx']));
fprintf('built %s\n', fullfile(here, [m '.slx']));
end

function set_mfcn_code(blk, code)
%SET_MFCN_CODE  Write the script of a MATLAB Function block.
charts = sfroot().find('-isa', 'Stateflow.EMChart', 'Path', blk);
assert(~isempty(charts), 'MATLAB Function block not found: %s', blk);
charts(1).Script = code;
end