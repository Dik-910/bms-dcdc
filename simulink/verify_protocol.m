function verify_protocol(outFile)
%VERIFY_PROTOCOL 用固定工况产出命令帧，供跨语言核对（tools/check_protocol.py）。
%
% 每个用例前清一次 persistent，保证 alive 计数从 0 起，结果可复现。

here = fileparts(mfilename('fullpath'));
addpath(fullfile(here, 'fcn'));
if nargin < 1 || isempty(outFile)
    outFile = fullfile(here, 'out', 'frames.txt');
end
if ~isfolder(fileparts(outFile))
    mkdir(fileparts(outFile));
end

cases = {
    % 名称        soc    vbat  ibat   vref
    'charge_ok',  0.50,  42.0, -5.0,  60
    'dischg_ok',  0.50,  42.0,  5.0,  60
    'derate',     0.125, 41.0,  5.0,  60
    'under_v',    0.06,  40.0,  5.0,  60
    'over_soc',   0.97,  47.0, -5.0,  60
    'cell_ov',    0.60,  47.6, -5.0,  60
    'buck_24v',   0.50,  42.0,  5.0,  24
    'buck_12v',   0.50,  42.0,  5.0,  12
    'mix_42v',    0.50,  42.0,  5.0,  42
    };

fid = fopen(outFile, 'w');
if fid < 0
    error('verify:cannotWrite', '写不了 %s', outFile);
end
c = onCleanup(@() fclose(fid));

for i = 1:size(cases, 1)
    clear BMSCore
    [ichg, idsg, vref, alive, prot, frame, mode] = ...
        BMSCore(cases{i, 2}, cases{i, 3}, cases{i, 4}, 0, 1, cases{i, 5});
    fprintf(fid, '%-10s %s | ilim_chg=%6.2f ilim_dsg=%6.2f vref=%6.2f alive=%2d prot=0x%02X\n', ...
        cases{i, 1}, sprintf('%02X ', frame), ichg, idsg, vref, alive, prot);
end

fprintf(fid, '%-10s %s\n', 'crc_check', sprintf('%02X ', crc8_j1850(uint8('123456789'))));
fprintf('已写出 %s\n', outFile);

% 顺带核对 CRC 标准校验值
v = crc8_j1850(uint8('123456789'));
assert(v == 75, 'CRC8("123456789") 应为 0x4B，实得 0x%02X', v);
fprintf('CRC8("123456789") = 0x%02X  OK\n', v);
end

function c = crc8_j1850(bytes)
c = uint8(255);
for i = 1:numel(bytes)
    c = bitxor(c, bytes(i));
    for k = 1:8
        if bitand(c, uint8(128)) ~= 0
            c = bitxor(bitshift(c, 1), uint8(29));
        else
            c = bitshift(c, 1);
        end
    end
end
c = bitxor(c, uint8(255));
end
