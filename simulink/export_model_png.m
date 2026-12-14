m='fsbb_cascade_sw';
if ~bdIsLoaded(m), load_system(m); end
print(['-s' m], '-dpng', '-r90', fullfile('out','model_cascade.png'));
fprintf('png done\n');
