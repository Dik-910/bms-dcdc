function patch_fsbb_auto()
%PATCH_FSBB_AUTO  Update the code in the existing fsbb_vref_auto.slx *in place*.
%
%   Rebuilding the model with build_fsbb_auto.m recreates every block and
%   throws away the hand-arranged layout.  This function only rewrites the
%   MATLAB Function bodies (Supervisor / GateGenFSBB), so positions, notes and
%   the Constant vref block stay exactly as the user arranged them.
%
%   Use this after editing simulink/fcn/*.m; use build_fsbb_auto only when the
%   model does not exist yet.

here = fileparts(which('patch_fsbb_auto'));
if isempty(here), here = pwd; end
mdl  = fullfile(here, 'fsbb_vref_auto.slx');
assert(exist(mdl, 'file') >= 2, 'fsbb_vref_auto.slx not found; run build_fsbb_auto first');
[~, name] = fileparts(mdl);
load_system(mdl);
patch_one([name '/Supervisor'],   fullfile(here, 'fcn', 'Supervisor.m'));
patch_one([name '/GateGenFSBB'],  fullfile(here, 'fcn', 'GateGenFSBB.m'));
save_system(name);
fprintf('patched %s in place (layout untouched)\n', [name '.slx']);
close_system(name, 0);
end

function patch_one(blk, src)
charts = sfroot().find('-isa', 'Stateflow.EMChart', 'Path', blk);
assert(~isempty(charts), 'chart not found: %s', blk);
charts(1).Script = fileread(src);
end
