function frame_out = CanLink(frame_in, t, drop_after)
%CAN_LINK 命令帧的"总线"：100 ms 周期 + 一帧传输延迟 + 可注入断链。
%
% 仿真里原来 BMSCore 每个基步都重打包一帧，CanRx 立刻就能看到 alive 加一，
% 于是"计数停走"的失效安全永远触发不了——那是信号直连，不是 CAN。
% 这个模块把命令帧按 100 ms 网格搬运：
%   - 每个 100 ms 才把当前帧推上"总线"，接收端看到的总是上一帧（≈100 ms 延迟）
%   - drop_after > 0 时，到点后冻结在当时的帧，alive 不再变化；接收端必须在
%     500 ms 内判超时并封锁 PWM，这是场景 C 要验的东西
%
% 只搬 8 字节，不做 CRC/缩放（那是 BMSCore/CanRx 的事），保持职责单一。

persistent prev cur next_t frozen is_frozen started
if isempty(next_t)
    prev      = zeros(8, 1, 'uint8');
    cur       = prev;
    next_t    = t + 0.1;
    frozen    = prev;
    is_frozen = false;
    started   = false;
end

% 首帧直接放上总线，避免 t=0 的 100 ms 盲区；之后才按周期搬运
if ~started
    prev    = frame_in;
    cur     = frame_in;
    started = true;
end

dropped = drop_after > 0 && t >= drop_after;
if dropped
    if ~is_frozen
        frozen    = prev;
        is_frozen = true;
    end
    frame_out = frozen;
    return;
end

if t >= next_t - 1e-9
    prev   = cur;
    cur    = frame_in;
    next_t = next_t + 0.1;
end
frame_out = reshape(prev, 8, 1);
end
