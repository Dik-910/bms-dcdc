function build_cascade_sw(mode)
%BUILD_CASCADE_SW  fsbb_vref_auto + second-stage synchronous buck (switching).
%
%   Starts from fsbb_vref_auto.slx (FSBB.slx + code PI/PWM, user layout) and
%   adds a synchronous buck fed from the FSBB output:
%
%       vref >  6.5 V : FSBB tracks vref directly, buck off (bypass closed
%                       for vref <= 12.5 V so the 3.3 ohm bench load is fed)
%       vref <  5.5 V : FSBB regulates 12 V, buck 12->5/3.3 V (cascade)
%
%   Result: fsbb_cascade_sw.slx / fsbb_casc_step.slx / fsbb_casc_load.slx.
%   fsbb_cascade_sw.slx has been hand-arranged: build_cascade_sw without an
%   argument refuses to overwrite it; use 'force' to rebuild from scratch or
%   'step'/'load' for the experimental variants.
%   Run fsbb_vref_auto first if it does not exist yet.

if nargin < 1, mode = 'const'; end
here = fileparts(mfilename('fullpath'));
fcnDir = fullfile(here, 'fcn');
src = fullfile(here, 'fsbb_vref_auto.slx');
if strcmp(mode, 'step'), name = 'fsbb_casc_step';
elseif strcmp(mode, 'load'), name = 'fsbb_casc_load';
elseif strcmp(mode, 'force'), name = 'fsbb_cascade_sw';
else
    % fsbb_cascade_sw.slx was hand-arranged by the user: never overwrite it
    % silently.  Its code-only blocks are updated in place by
    % sync_model_code('fsbb_cascade_sw').
    error(['build_cascade_sw: refusing to overwrite hand-arranged fsbb_cascade_sw.slx. ' ...
           'Use build_cascade_sw(''step'')/(''load'') for test variants, ' ...
           'or build_cascade_sw(''force'') to regenerate from scratch.']);
end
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
        'VariableName', 'vref_ts', 'SampleTime', '0', 'Interpolate', 'off', ...
        'OutputAfterFinalValue', 'Holding final value', ...
        'Position', [60 320 120 350]);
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
set_param([m '/C2'], 'Capacitance', '330e-6', 'Resistance', '0.01');   % bigger cap: load-step dip
set_param([m '/Series RLC Branch2'], 'Capacitance', '330e-6');       % stage-1 cap: V1 sag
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
add_block('powerlib/Elements/Series RLC Branch', [m '/Rshunt'], 'Position', [1280 700 1300 740]);
set_param([m '/Rshunt'], 'BranchType', 'R', 'Resistance', '0.01');
add_block('powerlib/Measurements/Voltage Measurement', [m '/VM_shunt'], 'Position', [1320 700 1340 740]);
add_line(m, 'Rload/RConn1', 'Rshunt/LConn1', 'autorouting', 'on');
add_line(m, 'Rshunt/RConn1', 'Voltage Measurement/LConn2', 'autorouting', 'on');
add_line(m, 'Rshunt/LConn1', 'VM_shunt/LConn1', 'autorouting', 'on');
add_line(m, 'Rshunt/RConn1', 'VM_shunt/LConn2', 'autorouting', 'on');
add_line(m, 'VM2/LConn2', 'Voltage Measurement/LConn2', 'autorouting', 'on');

if strcmp(mode, 'load')
    % extra 3.3 ohm load switched in at 30 ms by a breaker (external control):
    % 1 A -> 2 A load step for the transient test
    add_block([m '/Series RLC Branch4'], [m '/Rload2'], 'Position', [1240 760 1270 800]);
    set_param([m '/Rload2'], 'Resistance', '3.3');
    add_block('powerlib/Elements/Breaker', [m '/LoadSW'], ...
        'External', 'on', 'Position', [1310 780 1360 820]);
    add_block('simulink/Sources/Step', [m '/LoadStep'], ...
        'Time', '0.03', 'Before', '0', 'After', '1', 'Position', [1200 860 1240 890]);
    add_line(m, 'L2/RConn1', 'Rload2/LConn1', 'autorouting', 'on');
    add_line(m, 'Rload2/RConn1', 'LoadSW/LConn1', 'autorouting', 'on');
    add_line(m, 'LoadSW/RConn1', 'Rshunt/LConn1', 'autorouting', 'on');
    add_line(m, 'LoadStep/1', 'LoadSW/1', 'autorouting', 'on');
end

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
% output bypass relay: direct mode feeds the load node V2 from V1
add_block('powerlib/Elements/Breaker', [m '/Bypass'], ...
    'External', 'on', 'BreakerResistance', '0.001', 'Position', [1400 780 1450 830]);
add_block('simulink/User-Defined Functions/MATLAB Function', [m '/BypassGate'], ...
    'Position', [1400 800 1500 880]);
charts = sfroot().find('-isa', 'Stateflow.EMChart', 'Path', [m '/BypassGate']);
charts(1).Script = fileread(fullfile(fcnDir, 'BypassGate.m'));
add_block('simulink/Signal Routing/From', [m '/F_vref3'], 'GotoTag', 'VREFG', ...
    'Position', [1300 800 1330 820]);
add_line(m, 'F_vref3/1', 'BypassGate/1', 'autorouting', 'on');
add_line(m, 'F_en2/1', 'BypassGate/2', 'autorouting', 'on');
add_line(m, 'F_Vo/1', 'BypassGate/3', 'autorouting', 'on');
add_line(m, 'BypassGate/1', 'Bypass/1', 'autorouting', 'on');
add_line(m, 'Bypass/LConn1', 'Q5/LConn1', 'autorouting', 'on');
add_line(m, 'Bypass/RConn1', 'C2/LConn1', 'autorouting', 'on');
add_block('simulink/Sinks/Terminator', [m '/Term_Q5m'], 'Position', [1060 600 1080 620]);
add_block('simulink/Sinks/Terminator', [m '/Term_Q6m'], 'Position', [1060 780 1080 800]);
add_line(m, 'Q5/1', 'Term_Q5m/1', 'autorouting', 'on');
add_line(m, 'Q6/1', 'Term_Q6m/1', 'autorouting', 'on');
add_block('simulink/Signal Routing/Goto', [m '/G_mode2'], 'GotoTag', 'MODE2G', ...
    'Position', [1140 660 1170 680]);
add_line(m, 'BuckCtrl/2', 'G_mode2/1', 'autorouting', 'on');
add_block('simulink/Signal Routing/From', [m '/F_mode2'], 'GotoTag', 'MODE2G', ...
    'Position', [1500 960 1530 980]);
add_block('simulink/Sinks/To Workspace', [m '/log_mode2'], 'VariableName', 'log_mode2', ...
    'SaveFormat', 'Timeseries', 'MaxDataPoints', 'inf', 'Position', [1560 960 1640 990]);
add_line(m, 'F_mode2/1', 'log_mode2/1', 'autorouting', 'on');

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
add_block('simulink/Math Operations/Gain', [m '/G_IOUT'], 'Gain', '100', ...
    'Position', [1360 790 1390 830]);
add_line(m, 'VM_shunt/1', 'G_IOUT/1', 'autorouting', 'on');
add_line(m, 'G_IOUT/1', 'BuckCtrl/7', 'autorouting', 'on');

decorate(m);
save_system(m);
fprintf('[cascade] %s built (%s)\n', m, dst);
end

function decorate(m)
%DECORATE  user-facing scopes, tidy cluster layout, annotations.
try
    add_block('simulink/Signal Routing/Mux', [m '/Mux_V'], 'Inputs', '2', ...
        'Position', [1900 300 1905 345]);
    add_block('simulink/Signal Routing/From', [m '/F_V1s'], 'GotoTag', 'Vo', ...
        'Position', [1820 305 1850 325]);
    add_block('simulink/Signal Routing/From', [m '/F_V2s'], 'GotoTag', 'V2m', ...
        'Position', [1820 345 1850 365]);
    add_line(m, 'F_V1s/1', 'Mux_V/1', 'autorouting', 'on');
    add_line(m, 'F_V2s/1', 'Mux_V/2', 'autorouting', 'on');
    add_block('simulink/Sinks/Scope', [m '/Scope_V1V2'], 'Position', [1970 290 2010 355]);
    set_param([m '/Scope_V1V2'], 'ShowLegend', 'on');
    add_line(m, 'Mux_V/1', 'Scope_V1V2/1', 'autorouting', 'on');
    add_block('simulink/Sinks/Display', [m '/Disp_V2'], 'Position', [1970 420 2030 450]);
    add_block('simulink/Signal Routing/From', [m '/F_V2d'], 'GotoTag', 'V2m', ...
        'Position', [1900 425 1930 445]);
    add_line(m, 'F_V2d/1', 'Disp_V2/1', 'autorouting', 'on');
catch err
    warning('decorate:scopes', '%s', err.message);
end

pos = { ...
 'G_vref',            [880 300 910 320];
 'F_vref1',           [880 340 910 360];
 'F_vref2',           [880 380 910 400];
 'VrefSplit',         [960 300 1080 400];
 'C_mode',            [960 430 990 460];
 'Term_mode',         [1120 440 1140 460];
 'BuckCtrl',          [1000 610 1120 700];
 'Clock2',            [900 650 930 680];
 'F_Vo',              [900 600 930 620];
 'F_V2a',             [900 690 930 710];
 'F_en1',             [900 720 930 740];
 'F_IL2',             [900 750 930 770];
 'GateGenBuck',       [1000 900 1120 980];
 'Clock3',            [900 900 930 930];
 'F_d2',              [900 960 930 980];
 'F_en2',             [900 990 930 1010];
 'Q5',                [1350 590 1400 640];
 'Q6',                [1350 700 1400 750];
 'CM2',               [1280 650 1300 700];
 'L2',                [1470 600 1500 650];
 'C2',                [1560 800 1600 850];
 'Rload',             [1680 600 1710 650];
 'VM2',               [1780 790 1800 840];
 'G_V2',              [1720 760 1750 780];
 'F_V2b',             [1780 760 1810 780];
 'log_V2',            [1860 760 1940 790];
 'G_d2',              [1130 830 1160 850];
 'F_d2b',             [1190 850 1220 870];
 'log_d2',            [1270 850 1350 880];
 'G_IL2',             [1480 540 1510 560];
 'F_IL2b',            [1540 540 1570 560];
 'log_IL2',           [1610 540 1690 570]};
for i = 1:size(pos, 1)
    b = [m '/' pos{i, 1}];
    try, set_param(b, 'Position', pos{i, 2}); catch, end
end
try
    set_param([m '/log_IL2'], 'Position', [1610 540 1690 570]);
catch
end

notes = { ...
 '① 目标电压：改左侧 vref 常数块（3.3–60 V），点 Run', [880 250];
 '② V1 = FSBB 输出（中间母线）', [880 470];
 '   直出/级联：Vref > 6.5 V 第一级直出；Vref < 5.5 V 第一级稳 12 V + 二级 Buck', [880 500];
 '③ V2 = 二级 Buck 输出（5 V / 3.3 V）→ 看右侧 Scope_V1V2（红色）与 Disp_V2', [1760 240];
 '二级 Buck 功率级：Q5/Q6、L2=22 uH、C2=100 uF、Rload=3.3 Ω', [1300 1050]};
for i = 1:size(notes, 1)
    try
        a = Simulink.Annotation(m, notes{i, 1});
        a.Position = [notes{i, 2} 420 30];
        a.FontSize = 11;
    catch
    end
end
end

function set_mfcn_code(blk, code)
charts = sfroot().find('-isa', 'Stateflow.EMChart', 'Path', blk);
assert(~isempty(charts), 'MATLAB Function block not found: %s', blk);
charts(1).Script = code;
end
