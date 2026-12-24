function fix_v2_all(what)
% 第 2 版保护的总修正：从“已经运行过 add_protect_v2”的任何中间状态都能直接运行，重复运行也没关系
%   fix_v2_all        先备份两个模型 (*_backup_v2all.slx)，再逐项检查、需要的才改，最后自己编译检查 ctrl_sl
%   fix_v2_all undo   恢复两个模型到运行之前
%
% 逐项：
%  A 电压环 Enable 口和 Vcomp/ss_done 输出口改回 held（20 us 节拍靠“每 4 拍使能一次”，不能 reset）
%  B 电压环加 rst (= NOT vin_ok)，接到 Soft_start / PI_loop / CC_Limit 里 4 个 Delay 的复位口
%  C 电压环里 Sum / Gain / Saturation / MinMax 输出类型写死成 single，rst 口写死成 boolean
%  D Working_Modes 加 rst 输入：停机期间 started 清零。否则重启时 started 还是 1，
%    vcomp = 0 也会按最低峰值 (AAM 0.24 V) 一直发波，输出会被推高
%  E 顶层 HW/Gate 的 PAUSED 状态里也更新 Vsw 采样。否则停机后硬件一直在 PAUSED，
%    母线电压估算停在停机前的值，欠压恢复 / 1.5 s 重启时永远等不到 VIN_ON
m = 'ctrl_sl';  t = 'ACF_PIL_model';
load_system(m);  load_system(t);
fm = get_param(m,'FileName');  ft = get_param(t,'FileName');  here = fileparts(fm);
bm = fullfile(here,'ctrl_sl_backup_v2all.slx');  bt = fullfile(here,'ACF_PIL_model_backup_v2all.slx');
if nargin > 0 && strcmpi(what,'undo')
    assert(isfile(bm) && isfile(bt), '没有找到备份 *_backup_v2all.slx');
    if bdIsLoaded(t), close_system(t,0); end
    if bdIsLoaded(m), close_system(m,0); end
    copyfile(bm,fm);  copyfile(bt,ft);  disp('两个模型已恢复');  return
end
assert(strcmp(get_param(t,'SimulationStatus'),'stopped'), '请先停止仿真');
assert(getSimulinkBlockHandle([m '/Protection/Protect_SM']) > 0, '没有找到 Protection/Protect_SM，请先运行 add_protect_v2');
assert(getSimulinkBlockHandle([m '/Protection/Sense']) > 0, '没有找到 Protection/Sense，请先运行 add_protect_v2');
if bdIsDirty(m) || bdIsDirty(t)
    error('模型里有没保存的改动。先在 Simulink 里保存或关闭不保存，再运行');
end
copyfile(fm,bm);  copyfile(ft,bt);
evalin('base','acf_init');
v = [m '/Voltage_loop'];

disp('A 电压环 Enable / 输出口 = held');
set_param([v '/Enable'],'StatesWhenEnabling','held');
set_param([v '/Vcomp'],'OutputWhenDisabled','held');
set_param([v '/ss_done'],'OutputWhenDisabled','held');

disp('B 电压环复位');
if getSimulinkBlockHandle([v '/rst']) < 0
    add_block('built-in/Inport',[v '/rst'],'Position',[-300 -330 -270 -316]);
end
subs = {'Soft_start',{'Delay One Step'}; 'PI_loop',{'Delay One Step'}; 'CC_Limit',{'Delay One Step','Delay One Step1'}};
for i = 1:size(subs,1)
    sub = [v '/' subs{i,1}];
    if getSimulinkBlockHandle([sub '/rst']) < 0
        p = get_param(sub,'PortHandles');  k = numel(p.Inport) + 1;
        add_block('built-in/Inport',[sub '/rst'],'Port',num2str(k),'Position',[-300 -330 -270 -316]);
    end
    r = get_param([sub '/rst'],'PortHandles');
    d = subs{i,2};
    for j = 1:numel(d)
        blk = [sub '/' d{j}];
        set_param(blk,'ExternalReset','Level');
        q = get_param(blk,'PortHandles');
        if get_param(q.Inport(end),'Line') < 0
            add_line(sub, r.Outport(1), q.Inport(end), 'autorouting','on');
        end
    end
    k = str2double(get_param([sub '/rst'],'Port'));
    p = get_param(sub,'PortHandles');
    if get_param(p.Inport(k),'Line') < 0
        rv = get_param([v '/rst'],'PortHandles');
        add_line(v, rv.Outport(1), p.Inport(k), 'autorouting','on');
    end
end
% 顶层：run_loop 只剩“每 4 拍一次”，vin_ok 改走 loop_rst
p = get_param([m '/Protection'],'PortHandles');
if getSimulinkBlockHandle([m '/loop_rst']) < 0
    l = get_param(p.Outport(1),'Line');  if l > 0, delete_line(l); end
    set_param([m '/run_loop'],'Inputs','1');
    q = get_param([m '/Protection'],'Position');
    add_block('built-in/Logic',[m '/loop_rst'],'Operator','NOT','OutDataTypeStr','boolean', ...
        'Position',[q(3)+40 q(2) q(3)+70 q(2)+30]);
end
g = get_param([m '/loop_rst'],'PortHandles');
if get_param(g.Inport(1),'Line') < 0
    l = get_param(p.Outport(1),'Line');  if l > 0, delete_line(l); end
    add_line(m, p.Outport(1), g.Inport(1), 'autorouting','on');
end
k = str2double(get_param([v '/rst'],'Port'));
w = get_param(v,'PortHandles');
if get_param(w.Inport(k),'Line') < 0
    add_line(m, g.Outport(1), w.Inport(k), 'autorouting','on');
end

disp('C 电压环数据类型 = single');
tp = {'Sum','Gain','Saturate','MinMax'};
for i = 1:numel(tp)
    b = find_system(v,'LookUnderMasks','none','FollowLinks','off','BlockType',tp{i});
    for j = 1:numel(b), set_param(b{j},'OutDataTypeStr','single'); end
end
r = find_system(v,'LookUnderMasks','none','BlockType','Inport','Name','rst');
for j = 1:numel(r), set_param(r{j},'OutDataTypeStr','boolean'); end

disp('D Working_Modes：停机时 started 清零');
ch = find(sfroot,'-isa','Stateflow.Chart','Path',[m '/Working_Modes']);
assert(numel(ch) == 1, '没有找到 Working_Modes 状态图');
if isempty(find(ch,'-isa','Stateflow.Data','Name','rst'))
    d = Stateflow.Data(ch);  d.Name = 'rst';  d.Scope = 'Input';  d.DataType = 'boolean';
end
f = find(ch,'-isa','Stateflow.EMFunction','Name','packet');
assert(numel(f) == 1, 'Working_Modes 里没有找到 packet()');
old = 'if vcomp > single(0.31), started = true; end';
new = 'if rst, started = false; elseif vcomp > single(0.31), started = true; end';
if ~contains(f.Script,new)
    assert(contains(f.Script,old), 'packet() 第一行和预期不一样，没有改');
    f.Script = strrep(f.Script,old,new);
end
dr = find(ch,'-isa','Stateflow.Data','Name','rst');
k = dr.Port;
pw = get_param([m '/Working_Modes'],'PortHandles');
assert(numel(pw.Inport) >= k, 'Working_Modes 的 rst 输入口还没出现，请保存模型后再运行一次 fix_v2_all');
if get_param(pw.Inport(k),'Line') < 0
    add_line(m, g.Outport(1), pw.Inport(k), 'autorouting','on');
end
save_system(m);

disp('E 顶层 HW/Gate：PAUSED 里也更新 Vsw 采样');
cg = find(sfroot,'-isa','Stateflow.Chart','Path',[t '/HW/Gate']);
assert(numel(cg) == 1, '没有找到 HW/Gate 状态图');
s = find(cg,'-isa','Stateflow.State','Name','PAUSED');
assert(numel(s) == 1, 'Gate 里没有找到 PAUSED');
if ~contains(s.LabelString,'during')
    s.LabelString = sprintf('%s\nduring: vs = min(floor(vsw*1365/178.5), 4095);', s.LabelString);
end
save_system(t);

disp('检查：单独编译 ctrl_sl (只做 Update Diagram，不下载到板子)');
try
    set_param(m,'SimulationCommand','update');
    disp('ctrl_sl 编译检查通过。现在打开 ACF_PIL_model 按 Ctrl+D，再跑 PIL');
catch e
    disp('ctrl_sl 编译检查没通过，把下面的信息截图发给我：');
    disp(getReport(e,'extended','hyperlinks','off'));
end
end
