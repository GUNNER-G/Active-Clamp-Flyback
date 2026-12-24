function add_ocp_restart(what)
% 原边过流 (OCP) 改成和其他保护一样：停机 1.5 s 后自动重启，OLED 显示 STOP OCP
% 原来：Per_cycle/Over Current Protection 连续 OCP_N 个周期 cs > OCP_LEVEL -> fault 锁死 -> any_fault
%       停机后 OLED 只显示 STOP，不显示原因，只能重新上电
% 现在：判断搬进 Protect_SM 的 RUN 里做 (同样是连续 OCP_N 个开关周期 cs > OCP_LEVEL)
%       -> HOLD (code = 6) -> 1.5 s 后回 WAIT_VIN -> 重新软启动
%       优先级最高：OCP > 过压 > 短路 > 过功率 > 欠压
% 不动的地方：Per_cycle 里 cs 的计算 (Switching logic 算 S1 宽度要用) 原样保留
%       Per_cycle 原来的 fault 输出接到 Terminator，不再使用
% 代数环：cs、new_cycle 进 Protect_SM 前各过一个 Unit Delay (延迟 1 拍 = 5 us)
%       (Protect_SM -> loop_rst -> Voltage_loop -> vcomp -> Switching logic -> Per_cycle -> cs 是一个环)
% 数据类型：cs 强制 single，new_cycle 强制 boolean (中间各加一个 Data Type Conversion)
%   add_ocp_restart        第一次运行先备份 ctrl_sl 到 ctrl_sl_backup_ocp.slx，再修改，最后编译检查
%   add_ocp_restart undo   恢复到运行前
% 可以重复运行，已经改过的地方会跳过
% 前提：已经运行过 add_protect_v2、fix_v2_all、add_scp_vcomp
m = 'ctrl_sl';
load_system(m);
fm = get_param(m,'FileName');  here = fileparts(fm);
bm = fullfile(here,'ctrl_sl_backup_ocp.slx');
if nargin > 0 && strcmpi(what,'undo')
    assert(isfile(bm), '没有找到备份 ctrl_sl_backup_ocp.slx');
    close_system(m,0);  copyfile(bm,fm);  disp('ctrl_sl 已恢复');  return
end
s = [m '/Protection'];
assert(getSimulinkBlockHandle([s '/vcomp_z1']) > 0, '没有找到 Protection/vcomp_z1，请先运行新版 add_scp_vcomp');
if bdIsDirty(m), error('ctrl_sl 有没保存的改动，先保存或关闭不保存，再运行'); end
if ~isfile(bm), copyfile(fm,bm); end           % 只在第一次备份，重跑不会把备份覆盖掉
evalin('base','acf_init');                     % 要用 OCP_LEVEL、OCP_N

disp('1/5 Protect_SM 加输入 cs、new_cyc，计数 n_oc，参数 OCP_LEVEL、OCP_N');
ch = find(sfroot,'-isa','Stateflow.Chart','Path',[s '/Protect_SM']);
assert(numel(ch) == 1, '没有找到 Protect_SM 状态图');
newdata(ch,'cs','Input','single','');
newdata(ch,'new_cyc','Input','boolean','');
newdata(ch,'n_oc','Local','uint16','0');
newdata(ch,'OCP_LEVEL','Parameter','Inherit: Same as Simulink','');
newdata(ch,'OCP_N','Parameter','Inherit: Same as Simulink','');

disp('2/5 Protect_SM：RUN 里数过流周期，加 RUN -> HOLD (code = 6)');
r = find(ch,'-isa','Stateflow.State','Name','RUN');   assert(numel(r) == 1, 'Protect_SM 里没有找到 RUN');
h = find(ch,'-isa','Stateflow.State','Name','HOLD');  assert(numel(h) == 1, 'Protect_SM 里没有找到 HOLD');
L = r.LabelString;
if ~contains(L,'n_oc')
    a = 't_run = uint16(0);';
    b = 'n_sc = min(n_sc + uint16(1), SCP_N) * uint16(t_run >= SCP_BLANK && vout < SCP_LEVEL && vcomp >= SCP_VCOMP);';
    assert(contains(L,a) && contains(L,b), 'RUN 的内容和预期不一样，没有改');
    L = strrep(L, a, [a ' n_oc = uint16(0);']);
    % 只在有新开关周期的那一拍更新：cs 超过门限就 +1，没超过就清零 (和原来的 OCP 一样是"连续"计数)
    L = strrep(L, b, [b newline ...
        ' n_oc = uint16(~new_cyc) * n_oc + uint16(new_cyc) * (min(n_oc + uint16(1), OCP_N) * uint16(cs > OCP_LEVEL));']);
    r.LabelString = L;
end
% 原来 4 个出口加上 "没有过流"，保证条件互相排斥 (不依赖转移执行顺序)
t = find(ch,'-isa','Stateflow.Transition');
for k = 1:numel(t)
    if isequal(t(k).Source, r) && ~contains(t(k).LabelString,'n_oc')
        assert(startsWith(t(k).LabelString,'['), 'RUN 的出口格式和预期不一样，没有改');
        t(k).LabelString = ['[n_oc < OCP_N && ' t(k).LabelString(2:end)];
    end
end
if ~any(arrayfun(@(x) isequal(x.Source,r) && contains(x.LabelString,'n_oc >= OCP_N'), t))
    n = Stateflow.Transition(ch);  n.Source = r;  n.Destination = h;
    n.LabelString = '[n_oc >= OCP_N]{code = uint16(6);}';
    try, n.ExecutionOrder = 1; catch, end      % 版本不支持就跳过，条件本身已经互相排斥
end

disp('3/5 Protection 加输入 cs、new_cyc，经过类型转换和 1 拍延迟接到 Protect_SM');
inp(s,'cs',5,'single','cs_z1');
inp(s,'new_cyc',6,'boolean','newc_z1');
pc = get_param([s '/Protect_SM'],'PortHandles');
dc = find(ch,'-isa','Stateflow.Data','Name','cs');
dn = find(ch,'-isa','Stateflow.Data','Name','new_cyc');
assert(numel(pc.Inport) >= max(dc.Port,dn.Port), 'Protect_SM 的新输入口还没出现，请保存模型后再运行一次');
link(s,'cs_z1',pc.Inport(dc.Port));
link(s,'newc_z1',pc.Inport(dn.Port));

disp('4/5 顶层：Per_cycle.cs、HW_Status.new_cycle 接到 Protection；any_fault 只接 Protection.fault');
pp  = get_param(s,'PortHandles');
pcy = get_param([m '/Per_cycle'],'PortHandles');
phs = get_param([m '/HW_Status'],'PortHandles');
if get_param(pp.Inport(5),'Line') < 0, add_line(m, pcy.Outport(2), pp.Inport(5), 'autorouting','on'); end   % cs
if get_param(phs.Outport(3),'Line') < 0, error('HW_Status 第 3 个输出 (new_cycle) 没有连线，和预期不一样'); end
if get_param(pp.Inport(6),'Line') < 0, add_line(m, phs.Outport(3), pp.Inport(6), 'autorouting','on'); end   % new_cycle
af = [m '/any_fault'];
if ~strcmp(get_param(af,'Inputs'),'1')
    pa = get_param(af,'PortHandles');
    for k = 1:numel(pa.Inport)
        l = get_param(pa.Inport(k),'Line');  if l > 0, delete_line(l); end
    end
    set_param(af,'Inputs','1');
    pa = get_param(af,'PortHandles');
    add_line(m, pp.Outport(2), pa.Inport(1), 'autorouting','on');        % Protection 第 2 个输出 = fault
end
tm = [m '/ocp_unused'];
if getSimulinkBlockHandle(tm) < 0
    p = get_param([m '/Per_cycle'],'Position');
    add_block('simulink/Sinks/Terminator', tm, 'Position', [p(3)+40 p(4)-10 p(3)+60 p(4)+10]);
end
pt = get_param(tm,'PortHandles');
if get_param(pt.Inport(1),'Line') < 0
    l = get_param(pcy.Outport(3),'Line');  if l > 0, delete_line(l); end
    add_line(m, pcy.Outport(3), pt.Inport(1), 'autorouting','on');      % 原来的 OCP fault 不再使用
end

disp('5/5 OLED 显示 OCP');
c = get_param([m '/Board_IO/OLED_Text'],'MATLABFunctionConfiguration');
vin = 'if nsw == 5, s(5,11:13) = uint8(''VIN''); end';
if ~contains(c.FunctionScript,'''OCP''')
    if contains(c.FunctionScript,vin)
        i = strfind(c.FunctionScript,vin);  j = i(1) + find(c.FunctionScript(i(1):end)==newline,1) - 1;
        c.FunctionScript = [c.FunctionScript(1:j) '        if nsw == 6, s(5,11:13) = uint8(''OCP''); end   % 原边过流' newline c.FunctionScript(j+1:end)];
    else
        warning('OLED_Text 里没有找到 VIN 那一行，屏幕不显示 OCP，保护不受影响');
    end
end
save_system(m);

disp('检查：单独编译 ctrl_sl (只做 Update Diagram，不下载到板子)');
try
    set_param(m,'SimulationCommand','update');
    disp('ctrl_sl 编译检查通过。现在打开 ACF_PIL_model 按 Ctrl+D，再跑 PIL');
catch e
    disp('ctrl_sl 编译检查没通过，把下面的信息截图发给我：');
    disp(getReport(e,'extended','hyperlinks','off'));
end
end

function newdata(ch, name, scope, type, init)
if ~isempty(find(ch,'-isa','Stateflow.Data','Name',name)), return; end
d = Stateflow.Data(ch);  d.Name = name;  d.Scope = scope;  d.DataType = type;
if ~isempty(init), d.Props.InitialValue = init; end
end

function inp(s, name, port, type, zname)
% Inport -> Data Type Conversion (强制类型) -> Unit Delay (1 拍，断代数环)
cv = [s '/' name '_dt'];  z = [s '/' zname];
if getSimulinkBlockHandle([s '/' name]) < 0
    p = get_param([s '/vcomp'],'Position');  dy = 60*(port-4);
    add_block('built-in/Inport',[s '/' name],'Port',num2str(port),'Position',p + [0 dy 0 dy]);
end
assert(str2double(get_param([s '/' name],'Port')) == port, ['Protection/' name ' 的端口号不是 ' num2str(port)]);
p = get_param([s '/' name],'Position');
if getSimulinkBlockHandle(cv) < 0
    add_block('simulink/Signal Attributes/Data Type Conversion', cv, 'OutDataTypeStr', type, ...
              'Position', p + [60 -2 90 2]);
end
if getSimulinkBlockHandle(z) < 0
    add_block('simulink/Discrete/Unit Delay', z, 'InitialCondition','0', 'SampleTime','-1', ...
              'Position', p + [140 -2 160 2]);
end
pin = get_param([s '/' name],'PortHandles');  pv = get_param(cv,'PortHandles');  pz = get_param(z,'PortHandles');
if get_param(pv.Inport(1),'Line') < 0, add_line(s, pin.Outport(1), pv.Inport(1), 'autorouting','on'); end
if get_param(pz.Inport(1),'Line') < 0, add_line(s, pv.Outport(1), pz.Inport(1), 'autorouting','on'); end
end

function link(s, zname, dst)
pz = get_param([s '/' zname],'PortHandles');
if get_param(dst,'Line') < 0, add_line(s, pz.Outport(1), dst, 'autorouting','on'); end
end
