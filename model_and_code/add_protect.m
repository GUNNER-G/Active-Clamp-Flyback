function add_protect(what)
% 加输入欠压、输出过压、过功率保护。只用 Simulink 块、Stateflow 和一个 MATLAB Function
%   add_protect        一次改好 acf_init.m、ctrl_sl、ACF_PIL_model (先自动备份)
%   add_protect undo   恢复两个模型
m = 'ctrl_sl';  t = 'ACF_PIL_model';
load_system(m);  load_system(t);
assert(strcmp(get_param(t,'SimulationStatus'),'stopped'), '请先停止仿真');
fm = get_param(m,'FileName');  ft = get_param(t,'FileName');  here = fileparts(fm);
bm = fullfile(here,'ctrl_sl_backup_protect.slx');  bt = fullfile(here,'ACF_PIL_model_backup_protect.slx');
if nargin > 0 && strcmpi(what,'undo')
    assert(isfile(bm) && isfile(bt), '没有找到备份');
    if bdIsLoaded(t), close_system(t,0); end
    if bdIsLoaded(m), close_system(m,0); end
    copyfile(bm,fm);  copyfile(bt,ft);
    disp('两个模型已恢复');  return
end
assert(getSimulinkBlockHandle([m '/Protection']) < 0, '已经加过了。要重做先运行 add_protect undo');
assert(getSimulinkBlockHandle([t '/toDSP6']) < 0, '上次只改了一半，先运行 add_protect undo');
need = {'Board_IO','ADC_Scale','Voltage_loop','Pack_Command','Per_cycle','Compare To Constant','adc_cs'};
for k = 1:numel(need)
    assert(getSimulinkBlockHandle([m '/' need{k}]) > 0, 'ctrl_sl 里没有找到 %s', need{k});
end
save_system(m);  save_system(t);  copyfile(fm,bm);  copyfile(ft,bt);

disp('1/4 参数');
f = fullfile(here,'acf_init.m');
if ~contains(fileread(f),'VIN_ON')
    L = init_lines;  h = fopen(f,'a','n','UTF-8');  fprintf(h,'%s\n','',L{:});  fclose(h);
end
clear acf_init;  evalin('base','acf_init');

disp('2/4 HW：把 Vsw 的采样送出来');
w = [t '/HW'];
ch = find(sfroot,'-isa','Stateflow.Chart','Path',[w '/Gate']);
assert(numel(ch) == 1, '没有找到 HW/Gate 状态图');
d = Stateflow.Data(ch);  d.Name = 'vs';  d.Scope = 'Output';  d.DataType = 'double';  d.Props.InitialValue = '0';
add_during(ch,'IDLE', 'during: vs = min(floor(vsw*1365/178.5), 4095);');
add_during(ch,'S1_ON','during: vs = min(floor(vsw*1365/178.5), 4095) + 4096;');
add_block([w '/cyc_u16'],[w '/vsw_u16'],'Position',[960 500 1010 530]);
add_block('built-in/Outport',[w '/adc_vsw'],'Port','7','Position',[1180 508 1210 522]);
p = get_param([w '/Gate'],'PortHandles');  wire(w,'Gate',numel(p.Outport),'vsw_u16',1);
wire(w,'vsw_u16',1,'adc_vsw',1);
p = get_param([t '/toDSP5'],'Position');
add_block([t '/toDSP5'],[t '/toDSP6'],'Position',p+[0 40 0 40]);
wire(t,'HW',7,'toDSP6',1);
save_system(t);  close_system(t);
load_system(m);                                  % 关顶层时 ctrl_sl 会跟着关掉，重新打开

disp('3/4 ctrl_sl：保护模块');
p = get_param([m '/adc_cs'],'Position');
add_block([m '/adc_cs'],[m '/adc_vsw'],'Port','6','Position',p+[0 400 0 400]);
s = [m '/Protection'];  a = p + [250 380 0 0];
add_block('built-in/SubSystem',s,'Position',[a(1) a(2) a(1)+170 a(2)+110],'BackgroundColor','lightBlue');
in = {'vout','iout','adc_vsw'};
for k = 1:3, add_block('built-in/Inport',[s '/' in{k}],'Port',num2str(k),'Position',[40 40+35*k 70 54+35*k]); end
fcnblk([s '/Protect'],[260 50 460 480],txt_protect);
par = {'VIN_ON','VIN_OFF','VIN_OFF_N','OVP_LEVEL','OVP_N','OPP_LEVEL','OPP_N','K_OPP'};
for k = 1:3, wire(s,in{k},1,'Protect',k); end
for k = 1:8
    add_block('built-in/Constant',[s '/' par{k}],'Value',par{k},'Position',[40 145+35*k 120 167+35*k]);
    wire(s,par{k},1,'Protect',3+k);
end
out = {'vin_ok','fault','code'};
for k = 1:3
    add_block('built-in/Outport',[s '/' out{k}],'Port',num2str(k),'Position',[560 40+100*k 590 54+100*k]);
    wire(s,'Protect',k,out{k},1);
end
wire(m,'ADC_Scale',2,'Protection',1);  wire(m,'ADC_Scale',1,'Protection',2);  wire(m,'adc_vsw',1,'Protection',3);
% 输入电压不够高：电压环不运行，软启动从头等
p = get_param([m '/Voltage_loop'],'PortHandles');  delete_line(get_param(p.Enable,'Line'));
q = get_param([m '/Compare To Constant'],'Position');
add_block('built-in/Logic',[m '/run_loop'],'Operator','AND','Inputs','2','OutDataTypeStr','boolean','Position',[q(3)+40 q(2) q(3)+70 q(2)+40]);
wire(m,'Compare To Constant',1,'run_loop',1);  wire(m,'Protection',1,'run_loop',2);
g = get_param([m '/run_loop'],'PortHandles');  add_line(m,g.Outport(1),p.Enable,'autorouting','on');
% 任何一个保护动作：停机
p = get_param([m '/Pack_Command'],'PortHandles');  delete_line(get_param(p.Inport(2),'Line'));
q = get_param([m '/Pack_Command'],'Position');
add_block('built-in/Logic',[m '/any_fault'],'Operator','OR','Inputs','2','OutDataTypeStr','boolean','Position',[q(1)-80 q(2) q(1)-50 q(2)+40]);
wire(m,'Per_cycle',3,'any_fault',1);  wire(m,'Protection',2,'any_fault',2);  wire(m,'any_fault',1,'Pack_Command',2);
% 停机时把原因放进 run 的 bit 4~7，给 OLED 显示
s = [m '/Pack_Command'];
p = get_param([s '/sel'],'PortHandles');  delete_line(get_param(p.Inport(3),'Line'));  delete_block([s '/zero']);
q = get_param([s '/lowv'],'Position');
add_block('built-in/Inport',[s '/code'],'Port','7','Position',q+[0 60 0 60]);
add_block([s '/x16'],[s '/code_x16'],'Position',q+[80 50 100 70]);
wire(s,'code',1,'code_x16',1);  wire(s,'code_x16',1,'sel',3);
wire(m,'Protection',3,'Pack_Command',7);
c = get_param([m '/Board_IO/OLED_Text'],'MATLABFunctionConfiguration');
old = 's(5,6:9) = uint8(''STOP'');';
if contains(c.FunctionScript,old)
    c.FunctionScript = strrep(c.FunctionScript,old,strjoin([{old} oled_lines],newline));
else
    warning('OLED_Text 里没有找到 STOP 那一行，屏幕不显示停机原因，保护不受影响');
end
save_system(m);

disp('4/4 顶层');
open_system(t);
p = get_param([t '/DSP'],'PortHandles');
if numel(p.Inport) < 6, set_param([t '/DSP'],'ModelNameDialog','ctrl_sl.slx');  p = get_param([t '/DSP'],'PortHandles'); end
assert(numel(p.Inport) >= 6, '请右键 DSP 选“刷新所选模型模块 (Refresh Selected Model Block)”，再把 toDSP6 连到 DSP 的第 6 个口');
wire(t,'toDSP6',1,'DSP',6);
save_system(t);
disp('改好并保存了。在 ACF_PIL_model 里按 Ctrl+D 检查');
end

function add_during(ch, name, txt)
s = find(ch,'-isa','Stateflow.State','Name',name);
assert(numel(s) == 1 && ~contains(s.LabelString,'during'), 'Gate 里的 %s 和预期不一样', name);
s.LabelString = sprintf('%s\n%s',s.LabelString,txt);
end
function wire(sys, a, i, b, j)
pa = get_param([sys '/' a],'PortHandles');  pb = get_param([sys '/' b],'PortHandles');
add_line(sys, pa.Outport(i), pb.Inport(j), 'autorouting','on');
end
function fcnblk(p, pos, txt)
add_block('simulink/User-Defined Functions/MATLAB Function',p,'Position',pos);
c = get_param(p,'MATLABFunctionConfiguration');  c.FunctionScript = txt;
end
function s = oled_lines
s = {'        if nsw == 1, s(5,11:13) = uint8(''UVP''); end   % 输入欠压', ...
     '        if nsw == 2, s(5,11:13) = uint8(''OVP''); end   % 输出过压', ...
     '        if nsw == 3, s(5,11:13) = uint8(''OPP''); end   % 过功率', ...
     '        if nsw == 5, s(5,11:13) = uint8(''VIN''); end   % 等输入电压'};
end
function s = init_lines
s = {'%% 保护 (Protection)', ...
     'VIN_ON    = single(100);           % 母线高于它才启动 (V)，约 72 Vac', ...
     'VIN_OFF   = single(85);            % 母线低于它算欠压 (V)，约 61 Vac', ...
     'VIN_OFF_N = uint16(12000);         % 12000 x 5 us = 60 ms', ...
     'OVP_LEVEL = single(22.5);          % 输出过压 (V)', ...
     'OVP_N     = uint16(4);             % 4 x 5 us = 20 us', ...
     'OPP_LEVEL = single(3.75);          % 过功率：平均输出电流 (A)', ...
     'OPP_N     = uint16(32000);         % 32000 x 5 us = 160 ms', ...
     'K_OPP     = single(4.9975e-4);     % 电流平均滤波，10 ms'};
end
function s = txt_protect
s = strjoin({ ...
'function [vin_ok,fault,code] = Protect(vout,iout,adc_vsw,VIN_ON,VIN_OFF,VIN_OFF_N,OVP_LEVEL,OVP_N,OPP_LEVEL,OPP_N,K_OPP)'
'%#codegen'
'% 输入欠压、输出过压、过功率。每 5 us 执行一次，动作后锁死，重新上电才恢复'
'% code：0 正常，1 输入欠压，2 输出过压，3 过功率，5 等输入电压'
'persistent vb ia ok flt n_on n_uv n_ov n_op'
'if isempty(vb)'
'    vb = single(0);  ia = single(0);  ok = false;  flt = uint16(0);'
'    n_on = uint16(0);  n_uv = uint16(0);  n_ov = uint16(0);  n_op = uint16(0);'
'end'
'% 1) 由 Vsw 算母线电压'
'v = single(bitand(adc_vsw,uint16(4095)))*single(0.13076923);   % 3/4095 x 178.5'
'if adc_vsw >= uint16(4096)                       % S1 开通时：Vsw = 母线 + 4 x (Vout + 0.7)'
'    v = v - single(4)*(vout + single(0.7));'
'end'
'vb = vb + single(0.2)*(v - vb);'
'ia = ia + K_OPP*(iout - ia);                     % 输出电流平均，10 ms'
'% 2) 输入电压够高，才允许软启动'
'if ~ok'
'    if vb >= VIN_ON, n_on = n_on + uint16(1); else, n_on = uint16(0); end'
'    if n_on >= uint16(20), ok = true; end        % 连续 100 us'
'else'
'    if vb   < VIN_OFF,   n_uv = min(n_uv + uint16(1), VIN_OFF_N); else, n_uv = uint16(0); end'
'    if vout > OVP_LEVEL, n_ov = min(n_ov + uint16(1), OVP_N);     else, n_ov = uint16(0); end'
'    if ia   > OPP_LEVEL, n_op = min(n_op + uint16(1), OPP_N);     else, n_op = uint16(0); end'
'    if flt == uint16(0)'
'        if     n_ov >= OVP_N,     flt = uint16(2);'
'        elseif n_op >= OPP_N,     flt = uint16(3);'
'        elseif n_uv >= VIN_OFF_N, flt = uint16(1);'
'        end'
'    end'
'end'
'vin_ok = ok;'
'fault  = flt ~= uint16(0);'
'if ok, code = flt; else, code = uint16(5); end'
'end'}', newline);
end
