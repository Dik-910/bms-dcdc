function build_cascade_sw(mode)
%BUILD_CASCADE_SW  fsbb_vref_auto + second-stage synchronous buck (switching).
%
%   Starts from fsbb_vref_auto.slx (FSBB.slx + code PI/PWM, user layout) and
%   adds a synchronous buck fed from the FSBB output:
%
%       vref >= 12.5 V : FSBB tracks vref, buck gates off  (direct)
%       vref <  11.5 V : FSBB regulates 12 V, buck 12->5/3.3 V (cascade)
%
%   Result: fsbb_cascade_sw.slx (script generated, do not hand-edit).
%   Run fsbb_vref_auto first if it does not exist yet.

if nargin < 1, mode = 'const'; end
here = fileparts(mfilename('fullpath'));
fcnDir = fullfile(here, 'fcn');
src = fullfile(here, 'fsbb_vref_auto.slx');
if strcmp(mode, 'step'), name = 'fsbb_casc_step'; else, name = 'fsbb_cascade_sw'; end
dst = fullfile(here, [name '.slx']);
assert(isfile(src), 'fsbb_vref_auto.slx missing - run build_fsbb_auto first');
copyfile(src, dst);
if bdIsLoaded(name), close_system(name, 0); end
m = name;
load_system(dst);

% ------------------------------------------------ Vref -> split -> stage 1
ph = get_param([m '/vref'], 'PortHandles');
lh = get_param(ph.Outport(1), 'Line');
if lh > 0, delete_line(lh); end
if strcmp(mode, 'step')
    delete_block([m '/vref']);
    add_block('simulink/Sources/From Workspace', [m '/vref'], ...
        'VariableName', 'vref_ts', 'SampleTime', '0', 'Position', [60 320 120 350]);
end
add_block('simulink/User-Defined Functions/MATLAB Function', [m '/VrefSplit'], ...
    'Position', [60 300 170 380]);
set_mfcn_code([m '/VrefSplit'], fileread(fullfile(fcnDir, 'VrefSplit.m')));
add_block('simulink/Sources/Constant', [m '/C_mode'], 'Value', '0', ...
    'Position', [60 400 90 430]);
add_block('simulink/Signal Routing/Goto', [m '/G_vref'], 'GotoTag', 'VREFG', ...
    'Position', [60 250 90 280]);
add_line(m, 'vref/1', 'G_vref/1', 'autorouting', 'on');
add_block('simulink/Signal Routing/From', [m '/F_vref1'], 'GotoTag', 'VREFG', ...
    'Position', [60 320 90 340]);
add_block('simulink/Signal Routing/From', [m '/F_vref2'], 'GotoTag', 'VREFG', ...
    'Position', [60 440 90 460]);
add_line(m, 'F_vref1/1', 'VrefSplit/1', 'autorouting', 'on');
add_line(m, 'F_vref2/1', 'log_Vref/1', 'autorouting', 'on');
add_line(m, 'C_mode/1', 'VrefSplit/2', 'autorouting', 'on');
add_line(m, 'VrefSplit/1', 'Supervisor/2', 'autorouting', 'on');
add_block('simulink/Sinks/Terminator', [m '/Term_mode'], 'Position', [200 300 220 320]);
add_line(m, 'VrefSplit/4', 'Term_mode/1', 'autorouting', 'on');

% ------------------------------------------------ second-stage buck plant
add_block([m '/Mosfet'], [m '/Q5'], 'Position', [980 620 1030 660]);
add_block([m '/Mosfet2'], [m '/Q6'], 'Position', [980 690 1030 730]);
add_block([m '/Series RLC Branch'], [m '/L2'], 'Position', [1080 650 1110 690]);
set_param([m '/L2'], 'Inductance', '22e-6');
add_block([m '/Series RLC Branch2'], [m '/C2'], 'Position', [1160 650 1190 690]);
set_param([m '/C2'], 'Capacitance', '100e-6', 'Resistance', '0.01');
add_block([m '/Series RLC Branch4'], [m '/Rload'], 'Position', [1240 640 1270 680]);
set_param([m '/Rload'], 'Resistance', '3.3');
add_block([m '/Current Measurement'], [m '/CM2'], 'Position', [1050 650 1070 690]);
add_block([m '/Voltage Measurement'], [m '/VM2'], 'Position', [1240 700 1260 740]);

% electrical wiring:  V1 -> Q5 -> nodeC -> CM2 -> L2 -> V2 ; Q6 low side
add_line(m, 'Voltage Measurement/LConn1', 'Q5/LConn1', 'autorouting', 'on');
add_line(m, 'Q5/RConn1', 'Q6/LConn1', 'autorouting', 'on');
add_line(m, 'Q5/RConn1', 'CM2/LConn1', 'autorouting', 'on');
add_line(m, 'CM2/RConn1', 'L2/LConn1', 'autorouting', 'on');
add_line(m, 'L2/RConn1', 'C2/LConn1', 'autorouting', 'on');
add_line(m, 'L2/RConn1', 'VM2/LConn1', 'autorouting', 'on');
add_line(m, 'L2/RConn1', 'Rload/LConn1', 'autorouting', 'on');
add_line(m, 'Q6/RConn1', 'Voltage Measurement/LConn2', 'autorouting', 'on');
add_line(m, 'C2/RConn1', 'Voltage Measurement/LConn2', 'autorouting', 'on');
add_line(m, 'Rload/RConn1', 'Voltage Measurement/LConn2', 'autorouting', 'on');
add_line(m, 'VM2/LConn2', 'Voltage Measurement/LConn2', 'autorouting', 'on');

% ------------------------------------------------ buck control + gates
add_block('simulink/User-Defined Functions/MATLAB Function', [m '/BuckCtrl'], ...
    'Position', [760 900 880 980]);
set_mfcn_code([m '/BuckCtrl'], fileread(fullfile(fcnDir, 'BuckCtrl.m')));
add_block('simulink/User-Defined Functions/MATLAB Function', [m '/GateGenBuck'], ...
    'Position', [760 1040 880 1110]);
set_mfcn_code([m '/GateGenBuck'], fileread(fullfile(fcnDir, 'GateGenBuck.m')));

add_block('simulink/Sources/Clock', [m '/Clock2'], 'Position', [640 900 670 930]);
add_block('simulink/Sources/Clock', [m '/Clock3'], 'Position', [640 1050 670 1080]);

% signal fan-out via Goto/From (one line per port)
add_block('simulink/Signal Routing/Goto', [m '/G_V2'], 'GotoTag', 'V2m', ...
    'Position', [1300 700 1330 730]);
add_line(m, 'VM2/1', 'G_V2/1', 'autorouting', 'on');
add_block('simulink/Signal Routing/From', [m '/F_V2a'], 'GotoTag', 'V2m', ...
    'Position', [700 940 730 960]);
add_block('simulink/Signal Routing/From', [m '/F_V2b'], 'GotoTag', 'V2m', ...
    'Position', [700 1000 730 1020]);
add_line(m, 'F_V2a/1', 'BuckCtrl/2', 'autorouting', 'on');
add_block('simulink/Signal Routing/From', [m '/F_Vo'], 'GotoTag', 'Vo', ...
    'Position', [700 900 730 920]);
add_line(m, 'F_Vo/1', 'BuckCtrl/1', 'autorouting', 'on');
add_line(m, 'VrefSplit/2', 'BuckCtrl/3', 'autorouting', 'on');
add_line(m, 'Clock2/1', 'BuckCtrl/5', 'autorouting', 'on');

add_block('simulink/Signal Routing/Goto', [m '/G_d2'], 'GotoTag', 'D2G', ...
    'Position', [900 910 930 930]);
add_line(m, 'BuckCtrl/1', 'G_d2/1', 'autorouting', 'on');
add_block('simulink/Signal Routing/From', [m '/F_d2'], 'GotoTag', 'D2G', ...
    'Position', [700 1060 730 1080]);
add_line(m, 'F_d2/1', 'GateGenBuck/2', 'autorouting', 'on');

add_block('simulink/Signal Routing/Goto', [m '/G_en'], 'GotoTag', 'ENG', ...
    'Position', [300 400 330 420]);
add_line(m, 'VrefSplit/3', 'G_en/1', 'autorouting', 'on');
add_block('simulink/Signal Routing/From', [m '/F_en1'], 'GotoTag', 'ENG', ...
    'Position', [700 980 730 1000]);
add_line(m, 'F_en1/1', 'BuckCtrl/4', 'autorouting', 'on');
add_block('simulink/Signal Routing/From', [m '/F_en2'], 'GotoTag', 'ENG', ...
    'Position', [700 1100 730 1120]);
add_line(m, 'F_en2/1', 'GateGenBuck/3', 'autorouting', 'on');
add_line(m, 'Clock3/1', 'GateGenBuck/1', 'autorouting', 'on');

add_line(m, 'GateGenBuck/1', 'Q5/1', 'autorouting', 'on');
add_line(m, 'GateGenBuck/2', 'Q6/1', 'autorouting', 'on');

% ------------------------------------------------ logging
add_block('simulink/Sinks/To Workspace', [m '/log_V2'], 'VariableName', 'log_V2', ...
    'SaveFormat', 'Timeseries', 'MaxDataPoints', 'inf', 'Position', [1340 700 1420 730]);
add_line(m, 'F_V2b/1', 'log_V2/1', 'autorouting', 'on');
add_block('simulink/Sinks/To Workspace', [m '/log_d2'], 'VariableName', 'log_d2', ...
    'SaveFormat', 'Timeseries', 'MaxDataPoints', 'inf', 'Position', [1180 900 1260 930]);
add_block('simulink/Signal Routing/From', [m '/F_d2b'], 'GotoTag', 'D2G', ...
    'Position', [1120 900 1150 920]);
add_line(m, 'F_d2b/1', 'log_d2/1', 'autorouting', 'on');
add_block('simulink/Sinks/To Workspace', [m '/log_IL2'], 'VariableName', 'log_IL2', ...
    'SaveFormat', 'Timeseries', 'MaxDataPoints', 'inf', 'Position', [1050 760 1130 790]);
add_line(m, 'CM2/1', 'log_IL2/1', 'autorouting', 'on');
add_block('simulink/Signal Routing/Goto', [m '/G_IL2'], 'GotoTag', 'IL2', ...
    'Position', [990 520 1020 540]);
add_line(m, 'CM2/1', 'G_IL2/1', 'autorouting', 'on');
add_block('simulink/Signal Routing/From', [m '/F_IL2'], 'GotoTag', 'IL2', ...
    'Position', [700 520 730 540]);
add_line(m, 'F_IL2/1', 'BuckCtrl/6', 'autorouting', 'on');

save_system(m);
fprintf('[cascade] %s built (%s)\n', m, dst);
end

function set_mfcn_code(blk, code)
charts = sfroot().find('-isa', 'Stateflow.EMChart', 'Path', blk);
assert(~isempty(charts), 'MATLAB Function block not found: %s', blk);
charts(1).Script = code;
end
