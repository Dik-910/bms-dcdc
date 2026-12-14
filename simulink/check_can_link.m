function check_can_link()
%CHECK_CAN_LINK 帧级 CAN 链路的自检：alive 周期、断链 → 500 ms 超时停机。
%
% 正常场景下 alive 每 100 ms 加一；1.0 s 时把 DropAfter 置 1 模拟"总线断了"，
% 从机必须在 500 ms 内判超时、封锁 PWM（duty 归零、vref 清零）。
%
% 用法： matlab -batch "check_can_link"

here = fileparts(mfilename('fullpath'));
addpath(fullfile(here, 'fcn'));
mdl = 'bms_dcdc_joint';
build_joint_model;
set_param(mdl, 'StopTime', '3.5');
set_param([mdl '/DropAfter'], 'Value', '1.0');
out = sim(mdl);
close_system(mdl, 0);

t  = out.Alive.Time;
al = out.Alive.Data;
chg = find(diff(al) ~= 0);
fprintf('alive 变化 %d 次，平均间隔 %.3f s\n', numel(chg), mean(diff(t(chg))));

to = out.Timeout.Data;
tr = find(diff(to) ~= 0);
fprintf('timeout 跳变: %s s，末值 %.0f\n', mat2str(t(tr)', 3), to(end));
fprintf('duty 末值 %.4f，vbus 末值 %.2f V\n', out.Duty.Data(end), out.Vbus.Data(end));
fprintf('STS 通道 vbus %.2f V，timeout %.0f\n', out.StsVbus.Data(end), out.StsTimeout.Data(end));

assert(numel(chg) > 20, 'alive 没有按 100 ms 走');
assert(to(end) > 0.5, '断链后没有判超时');
assert(out.Duty.Data(end) < 1e-3, '超时后 PWM 没有封锁');
assert(abs(out.Vbus.Data(end)) < 1, '超时后母线没有降到安全值');
fprintf('CAN 链路自检通过\n');
end
