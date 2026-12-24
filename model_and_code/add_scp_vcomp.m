function add_scp_vcomp(what)
% 短路保护加第二个条件（照 TI UCC28780：VS 低 且 峰值命令顶到 OPP 门限）
% 原来：启动 20 ms 后  Vout < SCP_LEVEL                          连续 SCP_N 拍 -> 短路
% 现在：启动 20 ms 后  Vout < SCP_LEVEL  且  vcomp >= SCP_VCOMP   连续 SCP_N 拍 -> 短路
% vcomp 是电压环输出的峰值电流命令；真正短路时环路会把它顶到上限 (0.66 V)
% 负载突加、输出瞬间跌落但环路还没顶满时就不会误判
%   add_scp_vcomp        先备份 ctrl_sl 到 ctrl_sl_backup_scp.slx，再修改，最后编译检查
%   add_scp_vcomp undo   恢复
% 前提：已经运行过 add_protect_v2 和 fix_v2_all
% 注意：vcomp 进 Protect_SM 之前要过一个 Unit Delay (vcomp_z1，延迟 5 us)。
%   否则 vcomp -> Protect_SM -> vin_ok -> loop_rst -> Voltage_loop 复位 -> vcomp 是代数环，编译不过。
%   短路要持续 1 ms 才动作，晚 5 us 没有影响。可以重复运行，已经改过的地方会跳过。
m = 'ctrl_sl';
load_system(m);
fm = get_param(m,'FileName');  here = fileparts(fm);
bm = fullfile(here,'ctrl_sl_backup_scp.slx');
if nargin > 0 && strcmpi(what,'undo')
    assert(isfile(bm), '没有找到备份 ctrl_sl_backup_scp.slx');
    close_system(m,0);  copyfile(bm,fm);  disp('ctrl_sl 已恢复');  return
end
s = [m '/Protection'];
assert(getSimulinkBlockHandle([s '/Protect_SM']) > 0, '没有找到 Protection/Protect_SM，请先运行 add_protect_v2 和 fix_v2_all');
if bdIsDirty(m), error('ctrl_sl 有没保存的改动，先保存或关闭不保存，再运行'); end
if ~isfile(bm), copyfile(fm,bm); end           % 只在第一次备份，重跑不会把备份覆盖掉

disp('1/4 参数 SCP_VCOMP');
f = fullfile(here,'acf_init.m');
if ~contains(fileread(f),'SCP_VCOMP')
    h = fopen(f,'a','n','UTF-8');                 % 先换行：防止 acf_init 最后一行没有换行符，接到同一行上
    fprintf(h,'\n%s\n','SCP_VCOMP = single(0.60);         % 短路的第二个条件：峰值命令 >= 0.60 V (对应 TI 的 OPP 门限 600 mV)');
    fclose(h);
end
clear acf_init;  evalin('base','acf_init');

disp('2/4 Protection 加 vcomp 输入，从 Voltage_loop 接过来');
if getSimulinkBlockHandle([s '/vcomp']) < 0
    p = get_param([s '/adc_vsw'],'Position');
    add_block('built-in/Inport',[s '/vcomp'],'Port','4','Position',p + [0 60 0 60]);
end
k = str2double(get_param([s '/vcomp'],'Port'));
pp = get_param(s,'PortHandles');
if get_param(pp.Inport(k),'Line') < 0
    pv = get_param([m '/Voltage_loop'],'PortHandles');
    add_line(m, pv.Outport(1), pp.Inport(k), 'autorouting','on');      % Voltage_loop 第 1 个输出 = Vcomp
end

disp('3/4 Protect_SM 加 vcomp 输入和 SCP_VCOMP 参数，改短路条件');
ch = find(sfroot,'-isa','Stateflow.Chart','Path',[s '/Protect_SM']);
assert(numel(ch) == 1, '没有找到 Protect_SM 状态图');
if isempty(find(ch,'-isa','Stateflow.Data','Name','vcomp'))
    d = Stateflow.Data(ch);  d.Name = 'vcomp';  d.Scope = 'Input';  d.DataType = 'single';
end
if isempty(find(ch,'-isa','Stateflow.Data','Name','SCP_VCOMP'))
    d = Stateflow.Data(ch);  d.Name = 'SCP_VCOMP';  d.Scope = 'Parameter';  d.DataType = 'Inherit: Same as Simulink';
end
r = find(ch,'-isa','Stateflow.State','Name','RUN');
assert(numel(r) == 1, 'Protect_SM 里没有找到 RUN');
old = 'uint16(t_run >= SCP_BLANK && vout < SCP_LEVEL)';
new = 'uint16(t_run >= SCP_BLANK && vout < SCP_LEVEL && vcomp >= SCP_VCOMP)';
if ~contains(r.LabelString,new)
    assert(contains(r.LabelString,old), 'RUN 里短路那一行和预期不一样，没有改');
    r.LabelString = strrep(r.LabelString,old,new);
end
dv = find(ch,'-isa','Stateflow.Data','Name','vcomp');
pc = get_param([s '/Protect_SM'],'PortHandles');
assert(numel(pc.Inport) >= dv.Port, 'Protect_SM 的 vcomp 输入口还没出现，请保存模型后再运行一次');
z = [s '/vcomp_z1'];
if getSimulinkBlockHandle(z) < 0
    p = get_param([s '/vcomp'],'Position');
    add_block('simulink/Discrete/Unit Delay', z, 'InitialCondition','0', ...
              'SampleTime','-1', 'Position', p + [80 -2 100 2]);
end
pin = get_param([s '/vcomp'],'PortHandles');
pz  = get_param(z,'PortHandles');
L = get_param(pc.Inport(dv.Port),'Line');          % 第一次运行留下的直连线 vcomp -> Protect_SM，删掉
if L > 0 && get_param(L,'SrcBlockHandle') ~= get_param(z,'Handle'), delete_line(L); end
if get_param(pz.Inport(1),'Line') < 0
    add_line(s, pin.Outport(1), pz.Inport(1), 'autorouting','on');
end
if get_param(pc.Inport(dv.Port),'Line') < 0
    add_line(s, pz.Outport(1), pc.Inport(dv.Port), 'autorouting','on');
end
save_system(m);

disp('4/4 检查：单独编译 ctrl_sl (只做 Update Diagram，不下载到板子)');
try
    set_param(m,'SimulationCommand','update');
    disp('ctrl_sl 编译检查通过。现在打开 ACF_PIL_model 按 Ctrl+D，再跑 PIL');
catch e
    disp('ctrl_sl 编译检查没通过，把下面的信息截图发给我：');
    disp(getReport(e,'extended','hyperlinks','off'));
end
end
