function mdlPath = build_joint_model(outDir)
%BUILD_JOINT_MODEL 程序化构建「BMS + 四开关 DC-DC」联合仿真模型。
%
% 对应项目计划的第二步与第三步：
%   第二步 加闭环控制（PI + 占空比限幅 + 模式判断）
%   第三步 集成 BMS 逻辑（SOC 估算 → 保护 → 动态参考值）
% 另外把 CAN 命令帧的编解码放进回路，让"两块板子怎么对话"在仿真里可见。
%
% 为什么用脚本建模型而不是手工拖：
%   参数一改就要重画一遍是人力的浪费；脚本改一行即可重建，也能进版本库对比。

here = fileparts(mfilename('fullpath'));
if nargin < 1 || isempty(outDir)
    outDir = fullfile(here, 'out');
end
fcnDir = fullfile(here, 'fcn');
if ~isfolder(outDir)
    mkdir(outDir);
end

mdl = 'bms_dcdc_joint';
if bdIsLoaded(mdl)
    close_system(mdl, 0);
end
mdlPath = fullfile(here, [mdl '.slx']);
if isfile(mdlPath)
    delete(mdlPath);
end

new_system(mdl);

set_param(mdl, ...
    'InitFcn', ['if ~exist(''vref_cmd_ts'',''var''), ' ...
                'vref_cmd_ts = timeseries(60, [0 1e9]); end'], ...
    'SolverType', 'Fixed-step', ...
    'Solver', 'FixedStepDiscrete', ...
    'FixedStep', '1e-3', ...
    'StopTime', '300', ...
    'SaveTime', 'on', ...
    'TimeSaveName', 'tout', ...
    'ReturnWorkspaceOutputs', 'on', ...
    'Description', ['BMS(Master) + 四开关 Buck-Boost(Slave) 联合仿真。' ...
        'PowerStage=平均化拓扑+13S LFP 电池；BMSCore=保护/降额/动态参考值/CAN 帧打包；' ...
        'CanLink=100ms 帧周期+一帧延迟（可注入断链）；CanRx=解帧+alive 停走判 500ms 超时；' ...
        'CanSts/CanRxSts=反向状态帧；Ctrl=电压外环含前馈/增益调度与阻尼。' ...
        'VrefSplit=第二级降压：Vref<5.5V 时 FSBB 稳压 12V 中间总线，' ...
        '二级 Buck 前馈分压出 3.3/5V；Vref>6.5V 时 Buck 关断、直出（滞环 5.5/6.5V）。' ...
        '四个 Unit Delay 打断代数环，等价于本周期采样、下周期参与控制。']);

R = @(x, y, w, h) [x, y, x + w, y + h];

% ---------------------------------------------------------------- 输入源
add_block('simulink/Sources/Clock', [mdl '/Clock'], 'Position', R(40, 40, 30, 30));
add_block('simulink/Sources/Constant', [mdl '/Ts'], ...
    'Value', '1e-3', 'Position', R(40, 110, 55, 30));
add_block('simulink/Sources/Constant', [mdl '/Rload'], ...
    'Value', '18', 'Position', R(40, 175, 55, 30));
add_block('simulink/Sources/Constant', [mdl '/Icharger'], ...
    'Value', '0', 'Position', R(40, 240, 55, 30));
add_block('simulink/Sources/Step', [mdl '/BMS_alive'], ...
    'Time', '1e9', 'Before', '1', 'After', '0', ...
    'Position', R(40, 305, 55, 30));
% Upper-computer bus voltage request (CAN b5). run_joint_model() overwrites
% vref_cmd_ts before each scenario; this default keeps the model compilable
% when it is opened on its own.
if evalin('base', 'exist(''vref_cmd_ts'', ''var'')') == 0
    assignin('base', 'vref_cmd_ts', timeseries(60, [0 1e9]));
end
add_block('simulink/Sources/From Workspace', [mdl '/VrefCmd'], ...
    'VariableName', 'vref_cmd_ts', ...
    'SampleTime', '1e-3', ...
    'Interpolate', 'off', ...
    'OutputAfterFinalValue', 'Holding final value', ...
    'Position', R(40, 370, 90, 30));

% ---------------------------------------------------------------- 三个核心模块
add_mfcn(mdl, 'PowerStage', fullfile(fcnDir, 'PowerStage.m'), R(265, 140, 170, 130));
add_mfcn(mdl, 'BMSCore', fullfile(fcnDir, 'BMSCore.m'), R(530, 140, 160, 130));
add_mfcn(mdl, 'CanRx', fullfile(fcnDir, 'CanRx.m'), R(770, 140, 160, 130));

% ---------------------------------------------------------------- 电压外环
% 增益调度 + 前馈；取代原来固定 P=0.005/I=1.5 的 PI（只在 60V boost 附近合适）
add_mfcn(mdl, 'Ctrl', fullfile(fcnDir, 'Ctrl.m'), R(1000, 40, 120, 100));

% ------------------------------------------------- 第二级降压（低电压目标）
% Vref < 12 V 时，FSBB 不再跟踪 Vref，而是稳压 12 V 中间总线；二次 Buck
% 再把 12 V 降到 3.3/5 V。Vref >= 12 V 时 Buck 关断，最终母线 = FSBB 输出。
add_mfcn(mdl, 'VrefSplit', fullfile(fcnDir, 'VrefSplit.m'), R(900, 300, 90, 80));
% 二级 Buck：平均模型里 v2 = d2 * v1 是静态映射，d2 直接由前馈给出
% d2 = vref2 / max(v1, 0.5)，再限幅 [0.02 0.95]；不引入反馈环（反馈环在
% 低速采样的平均模型中会跨速率振荡，且这里是精确的除法，无需 PI）。
add_block('simulink/Math Operations/MinMax', [mdl '/BuckDen'], ...
    'Function', 'max', 'Inputs', '2', 'Position', R(1010, 370, 30, 30));
add_block('simulink/Sources/Constant', [mdl '/C_05'], ...
    'Value', '0.5', 'Position', R(960, 400, 40, 30));
add_block('simulink/Math Operations/Divide', [mdl '/BuckDiv'], ...
    'Inputs', '*/', 'Position', R(1050, 300, 30, 30));
add_block('simulink/Discontinuities/Saturation', [mdl '/BuckSat'], ...
    'UpperLimit', '0.95', 'LowerLimit', '0.02', ...
    'Position', R(1090, 300, 30, 30));
add_block('simulink/Math Operations/Product', [mdl '/BuckDuty'], ...
    'Inputs', '2', 'Position', R(1140, 300, 25, 25));
add_block('simulink/Math Operations/Product', [mdl '/BuckVout'], ...
    'Inputs', '2', 'Position', R(1190, 330, 25, 25));
add_block('simulink/Math Operations/Gain', [mdl '/BuckI2'], ...
    'Gain', '1/3.3', 'Position', R(1220, 380, 30, 30));
add_block('simulink/Sources/Constant', [mdl '/Rload2'], ...
    'Value', '3.3', 'Position', R(40, 370, 55, 30));
add_block('simulink/Signal Routing/Switch', [mdl '/BusSel'], ...
    'Criteria', 'u2 > Threshold', 'Threshold', '0.5', ...
    'Position', R(1250, 280, 40, 30));

% 停机时把占空比真正拉到 0，而不是让积分器保持上次的值
add_block('simulink/Math Operations/Product', [mdl '/Duty_gate'], ...
    'Inputs', '2', 'Position', R(1130, 60, 30, 30));

% ---------------------------------------------------------------- 一拍延迟（打断代数环）
% 物理含义就是"本周期采样、下周期参与计算"，真实固件里也是这个节拍。
add_block('simulink/Discrete/Unit Delay', [mdl '/Delay_SOC'], ...
    'InitialCondition', '0.12', 'Position', R(265, 400, 40, 30));
add_block('simulink/Discrete/Unit Delay', [mdl '/Delay_Vbat'], ...
    'InitialCondition', '41.2', 'Position', R(350, 400, 40, 30));
add_block('simulink/Discrete/Unit Delay', [mdl '/Delay_Enable'], ...
    'InitialCondition', '0', 'Position', R(435, 400, 40, 30));
add_block('simulink/Discrete/Unit Delay', [mdl '/Delay_Vbus'], ...
    'InitialCondition', '60', 'Position', R(520, 400, 40, 30));
% CAN 总线收发缓冲：显式把帧定为 uint8（总线上本来就是字节流）
add_block('simulink/Discrete/Unit Delay', [mdl '/Delay_Frame'], ...
    'InitialCondition', '0', 'Position', R(735, 320, 40, 30));
add_block('simulink/Signal Attributes/Data Type Conversion', [mdl '/FrameBuf'], ...
    'OutDataTypeStr', 'uint8', 'Position', R(795, 320, 50, 30));
% 参考值下一周期生效：等价于真实固件的控制节拍，同时断开通路上的代数环
add_block('simulink/Discrete/Unit Delay', [mdl '/Delay_Vref'], ...
    'InitialCondition', '60', 'Position', R(900, 100, 40, 30));
% 模式比 Vbat 晚一拍进入功率级，否则 BMSCore -> PowerStage -> BMSCore 成代数环
% 模式与 Vref 走同样的帧延迟：Vref 经 Delay_Frame+Delay_Vref 共两拍，
% 模式也用两拍，否则模式先到一拍会在 42->60V 切换处产生一个采样点的占空比凹陷
add_block('simulink/Discrete/Unit Delay', [mdl '/Delay_Mode'], ...
    'InitialCondition', '2', 'Position', R(600, 470, 40, 30));
add_block('simulink/Discrete/Unit Delay', [mdl '/Delay_Mode2'], ...
    'InitialCondition', '2', 'Position', R(660, 470, 40, 30));


% ---------------------------------------------------------------- CAN 链路模拟
% 命令帧 100 ms 周期 + 一帧传输延迟；drop_after > 0 时冻结 alive，用来测失效安全
add_mfcn(mdl, 'CanLink', fullfile(fcnDir, 'CanLink.m'), R(700, 320, 100, 80));
add_block('simulink/Sources/Constant', [mdl '/DropAfter'], ...
    'Value', '0', 'Position', R(700, 420, 60, 30));
% 反向状态帧：DCDC -> BMS，同样 100 ms 一帧
add_mfcn(mdl, 'CanSts', fullfile(fcnDir, 'CanSts.m'), R(450, 560, 110, 90));
add_mfcn(mdl, 'CanRxSts', fullfile(fcnDir, 'CanRxSts.m'), R(640, 560, 120, 140));
add_block('simulink/Signal Routing/Demux', [mdl '/FrameDemux'], ...
    'Outputs', '8', 'Position', R(560, 560, 10, 160));

% ---------------------------------------------------------------- 记录
names = {'SOC', 'Vbus', 'Vbat', 'Ibat', 'Duty', 'Vref', 'Prot', 'Timeout', 'Alive', ...
    'Mode', 'Kp', 'Ki', 'StsVbus', 'StsState', 'StsTimeout', ...
    'V1', 'V2', 'D2'};
for i = 1:numel(names)
    add_block('simulink/Sinks/To Workspace', [mdl '/log_' names{i}], ...
        'VariableName', names{i}, ...
        'SaveFormat', 'Timeseries', ...
        'MaxDataPoints', 'inf', ...
        'Position', R(1250, 160 + 34 * (i - 1), 90, 22));
end

% ---------------------------------------------------------------- 连线
add_line(mdl, 'Clock/1', 'BMSCore/4', 'autorouting', 'on');
add_line(mdl, 'Clock/1', 'CanRx/2', 'autorouting', 'on');

add_line(mdl, 'Ts/1', 'PowerStage/7', 'autorouting', 'on');
add_line(mdl, 'Ts/1', 'CanRx/3', 'autorouting', 'on');
add_line(mdl, 'Rload/1', 'PowerStage/6', 'autorouting', 'on');
add_line(mdl, 'Icharger/1', 'PowerStage/3', 'autorouting', 'on');
add_line(mdl, 'BMS_alive/1', 'BMSCore/5', 'autorouting', 'on');
add_line(mdl, 'VrefCmd/1', 'BMSCore/6', 'autorouting', 'on');

add_line(mdl, 'Delay_SOC/1', 'PowerStage/4', 'autorouting', 'on');
add_line(mdl, 'Delay_Vbat/1', 'PowerStage/5', 'autorouting', 'on');
add_line(mdl, 'Delay_Enable/1', 'PowerStage/2', 'autorouting', 'on');

add_line(mdl, 'PowerStage/1', 'Delay_Vbus/1', 'autorouting', 'on');
add_line(mdl, 'PowerStage/2', 'Delay_Vbat/1', 'autorouting', 'on');
add_line(mdl, 'PowerStage/4', 'Delay_SOC/1', 'autorouting', 'on');

add_line(mdl, 'BMSCore/6', 'CanLink/1', 'autorouting', 'on');
add_line(mdl, 'Clock/1', 'CanLink/2', 'autorouting', 'on');
add_line(mdl, 'DropAfter/1', 'CanLink/3', 'autorouting', 'on');
add_line(mdl, 'CanLink/1', 'Delay_Frame/1', 'autorouting', 'on');
% 模式必须从解出来的帧里取，不能直接拿 BMSCore 的输出——否则这条通路绕过 CAN
add_line(mdl, 'CanRx/2', 'Delay_Mode/1', 'autorouting', 'on');
add_line(mdl, 'Delay_Mode/1', 'Delay_Mode2/1', 'autorouting', 'on');
add_line(mdl, 'Delay_Mode2/1', 'PowerStage/10', 'autorouting', 'on');
add_line(mdl, 'Delay_Frame/1', 'FrameBuf/1', 'autorouting', 'on');
add_line(mdl, 'FrameBuf/1', 'CanRx/1', 'autorouting', 'on');
add_line(mdl, 'CanRx/1', 'Delay_Enable/1', 'autorouting', 'on');
% 电流限值也从解出来的帧里取，闭环回到功率级
add_line(mdl, 'CanRx/3', 'PowerStage/8', 'autorouting', 'on');
add_line(mdl, 'CanRx/4', 'PowerStage/9', 'autorouting', 'on');

add_line(mdl, 'CanRx/5', 'Delay_Vref/1', 'autorouting', 'on');
% 参考值先过 VrefSplit：低目标拆成“12V 中间总线 + 二次 Buck 目标”
add_line(mdl, 'Delay_Vref/1', 'VrefSplit/1', 'autorouting', 'on');
add_line(mdl, 'CanRx/2', 'VrefSplit/2', 'autorouting', 'on');
add_line(mdl, 'VrefSplit/1', 'Ctrl/1', 'autorouting', 'on');
add_line(mdl, 'Delay_Vbus/1', 'Ctrl/2', 'autorouting', 'on');
add_line(mdl, 'Delay_Vbat/1', 'Ctrl/3', 'autorouting', 'on');
add_line(mdl, 'VrefSplit/4', 'Ctrl/4', 'autorouting', 'on');
add_line(mdl, 'Ts/1', 'Ctrl/5', 'autorouting', 'on');
add_line(mdl, 'Ctrl/1', 'Duty_gate/1', 'autorouting', 'on');
add_line(mdl, 'Delay_Enable/1', 'Duty_gate/2', 'autorouting', 'on');
add_line(mdl, 'Duty_gate/1', 'PowerStage/1', 'autorouting', 'on');

% ---- 第二级 Buck：v2 = d2 * v1（前馈，精确） --------------------
add_line(mdl, 'VrefSplit/2', 'BuckDiv/1', 'autorouting', 'on');
add_line(mdl, 'Delay_Vbus/1', 'BuckDen/1', 'autorouting', 'on');
add_line(mdl, 'C_05/1', 'BuckDen/2', 'autorouting', 'on');
add_line(mdl, 'BuckDen/1', 'BuckDiv/2', 'autorouting', 'on');
add_line(mdl, 'BuckDiv/1', 'BuckSat/1', 'autorouting', 'on');
add_line(mdl, 'BuckSat/1', 'BuckDuty/1', 'autorouting', 'on');
add_line(mdl, 'VrefSplit/3', 'BuckDuty/2', 'autorouting', 'on');
add_line(mdl, 'BuckDuty/1', 'BuckVout/1', 'autorouting', 'on');
add_line(mdl, 'Delay_Vbus/1', 'BuckVout/2', 'autorouting', 'on');
% 最终母线：低目标选 Buck 输出，否则选 FSBB 输出
add_line(mdl, 'BuckVout/1', 'BuckI2/1', 'autorouting', 'on');
add_line(mdl, 'BuckVout/1', 'BusSel/1', 'autorouting', 'on');
add_line(mdl, 'VrefSplit/3', 'BusSel/2', 'autorouting', 'on');
add_line(mdl, 'PowerStage/1', 'BusSel/3', 'autorouting', 'on');

% BMS 模块吃当前拍采样值，不经延迟——保护判断要用最新数据
add_line(mdl, 'PowerStage/4', 'BMSCore/1', 'autorouting', 'on');
add_line(mdl, 'PowerStage/2', 'BMSCore/2', 'autorouting', 'on');
add_line(mdl, 'PowerStage/3', 'BMSCore/3', 'autorouting', 'on');

% 状态帧：DCDC 测量 -> 打包 -> 解析，BMS 侧记录
% 状态帧上报的是负载端电压（低目标时是二次 Buck 输出）
add_line(mdl, 'BusSel/1', 'CanSts/1', 'autorouting', 'on');
add_line(mdl, 'PowerStage/3', 'CanSts/2', 'autorouting', 'on');
add_line(mdl, 'PowerStage/6', 'CanSts/3', 'autorouting', 'on');
add_line(mdl, 'Clock/1', 'CanSts/4', 'autorouting', 'on');
add_line(mdl, 'CanSts/1', 'FrameDemux/1', 'autorouting', 'on');
for k = 1:8
    add_line(mdl, ['FrameDemux/' num2str(k)], ['CanRxSts/' num2str(k)], 'autorouting', 'on');
end
add_line(mdl, 'Clock/1', 'CanRxSts/9', 'autorouting', 'on');

add_line(mdl, 'PowerStage/4', 'log_SOC/1', 'autorouting', 'on');
add_line(mdl, 'BusSel/1', 'log_Vbus/1', 'autorouting', 'on');
add_line(mdl, 'PowerStage/1', 'log_V1/1', 'autorouting', 'on');
add_line(mdl, 'BuckVout/1', 'log_V2/1', 'autorouting', 'on');
add_line(mdl, 'BuckDuty/1', 'log_D2/1', 'autorouting', 'on');
add_line(mdl, 'PowerStage/2', 'log_Vbat/1', 'autorouting', 'on');
add_line(mdl, 'PowerStage/3', 'log_Ibat/1', 'autorouting', 'on');
add_line(mdl, 'PowerStage/6', 'log_Duty/1', 'autorouting', 'on');
add_line(mdl, 'CanRx/5', 'log_Vref/1', 'autorouting', 'on');
add_line(mdl, 'BMSCore/5', 'log_Prot/1', 'autorouting', 'on');
add_line(mdl, 'CanRx/7', 'log_Timeout/1', 'autorouting', 'on');
add_line(mdl, 'BMSCore/4', 'log_Alive/1', 'autorouting', 'on');
add_line(mdl, 'Delay_Mode2/1', 'log_Mode/1', 'autorouting', 'on');
add_line(mdl, 'Ctrl/2', 'log_Kp/1', 'autorouting', 'on');
add_line(mdl, 'Ctrl/3', 'log_Ki/1', 'autorouting', 'on');
add_line(mdl, 'CanRxSts/1', 'log_StsVbus/1', 'autorouting', 'on');
add_line(mdl, 'CanRxSts/4', 'log_StsState/1', 'autorouting', 'on');
add_line(mdl, 'CanRxSts/6', 'log_StsTimeout/1', 'autorouting', 'on');

% 编译一次，端口对不上就在构建时报出来，而不是等仿真跑一半
try
    set_param(mdl, 'SimulationCommand', 'update');
catch err
    warning('build:updateFailed', '模型编译检查未通过: %s', err.message);
end

save_system(mdl, mdlPath);
fprintf('[build] 模型已保存: %s\n', mdlPath);
end

% ====================================================================

function add_mfcn(mdl, name, mfile, pos)
%ADD_MFCN 加一个 MATLAB Function 模块，脚本取自 fcn/ 下的 .m 文件。
% 端口顺序由函数签名决定，调用方按 1..n 接线。
add_block('simulink/User-Defined Functions/MATLAB Function', ...
    [mdl '/' name], 'Position', pos);
sf = sfroot;
ch = sf.find('-isa', 'Stateflow.EMChart', '-and', 'Path', [mdl '/' name]);
if isempty(ch)
    error('build:chartNotFound', '找不到 %s 的 Stateflow 图表', name);
end
ch.Script = fileread(mfile);
end

function add_pid(mdl, fcnDir, name, pos)
%ADD_PID 优先用库里的 PID Controller 模块；参数不兼容时退回等价的 MATLAB 函数。
try
    add_block('simulink/Continuous/PID Controller', [mdl '/' name], ...
        'Position', pos, ...
        'TimeDomain', 'Discrete-time', ...
        'SampleTime', '1e-3', ...
        'P', '0.005', 'I', '1.5', 'D', '0', ...
        'LimitOutput', 'on', ...
        'UpperSaturationLimit', '0.9', ...
        'LowerSaturationLimit', '0', ...
        'AntiWindupMode', 'clamping');
    fprintf('[build] PI: 使用 PID Controller 模块（离散 1ms）\n');
catch err
    fprintf('[build] PI: PID 模块不可用（%s），退回 pi_ctrl 函数\n', err.message);
    add_mfcn(mdl, name, fullfile(fcnDir, 'PICtrl.m'), pos);
end
end

function close_if_loaded(mdl)
if bdIsLoaded(mdl)
    close_system(mdl, 0);
end
end
