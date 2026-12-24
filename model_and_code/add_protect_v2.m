function add_protect_v2(what)
% 保护第 2 版：状态机用 Stateflow Chart (Protect_SM)，MATLAB Function (Sense) 只算母线电压和平均电流
%   add_protect_v2        改 acf_init.m 和 ctrl_sl (先自动备份到 ctrl_sl_backup_v2.slx)
%   add_protect_v2 undo   恢复 ctrl_sl
% 前提：已经运行过 add_protect (第 1 版)。只改 ctrl_sl，顶层 ACF_PIL_model 不用动
% 变化：
%   欠压   -> 停机显示 UVP，母线回到 VIN_ON 以上自动重新软启动
%   过压 / 过功率 / 短路 -> 停机 RESTART_N 拍 (1.5 s) 后重新等输入电压、软启动；RESTART_N = 0 锁死
%   新增短路：启动 SCP_BLANK 拍以后 Vout < SCP_LEVEL 连续 SCP_N 拍
m = 'ctrl_sl';
load_system(m);
fm = get_param(m,'FileName');  here = fileparts(fm);
bm = fullfile(here,'ctrl_sl_backup_v2.slx');
if nargin > 0 && strcmpi(what,'undo')
    assert(isfile(bm), '没有找到备份 ctrl_sl_backup_v2.slx');
    close_system(m,0);  copyfile(bm,fm);
    disp('ctrl_sl 已恢复');  return
end
s = [m '/Protection'];
assert(getSimulinkBlockHandle(s) > 0, '没有 Protection，请先运行 add_protect');
if getSimulinkBlockHandle([s '/Protect']) < 0
    if bdIsDirty(m)
        error('ctrl_sl 里有上次没改完的内容。先运行 add_protect_v2 undo，再运行 add_protect_v2');
    end
    error('没有找到 Protection/Protect，可能已经改过了。要重做先运行 add_protect_v2 undo');
end
save_system(m);  copyfile(fm,bm);

disp('1/5 参数');
f = fullfile(here,'acf_init.m');
if ~contains(fileread(f),'SCP_LEVEL')
    L = init_lines;  h = fopen(f,'a','n','UTF-8');  fprintf(h,'%s\n','',L{:});  fclose(h);
end
clear acf_init;  evalin('base','acf_init');

disp('2/5 清掉第 1 版的 Protect');
ln = find_system(s,'SearchDepth',1,'FindAll','on','Type','line');
for k = 1:numel(ln), if ishandle(ln(k)), delete_line(ln(k)); end, end
old = {'Protect','VIN_ON','VIN_OFF','VIN_OFF_N','OVP_LEVEL','OVP_N','OPP_LEVEL','OPP_N'};
for k = 1:numel(old), delete_block([s '/' old{k}]); end      % K_OPP 常数留着给 Sense 用

disp('3/5 Sense (MATLAB Function) + Protect_SM (Chart)');
fcnblk([s '/Sense'],[220 60 360 200],txt_sense);
set_param([s '/K_OPP'],'Position',[40 220 120 242]);
wire(s,'vout',1,'Sense',1);  wire(s,'iout',1,'Sense',2);  wire(s,'adc_vsw',1,'Sense',3);  wire(s,'K_OPP',1,'Sense',4);
build_chart([s '/Protect_SM'],[440 60 620 260]);
wire(s,'Sense',1,'Protect_SM',1);  wire(s,'Sense',2,'Protect_SM',2);  wire(s,'vout',1,'Protect_SM',3);
out = {'vin_ok','fault','code'};
for k = 1:3, wire(s,'Protect_SM',k,out{k},1); end

disp('4/5 电压环：重新使能时从头软启动');
set_param([m '/Voltage_loop/Enable'],'StatesWhenEnabling','reset');
set_param([m '/Voltage_loop/Vcomp'],'OutputWhenDisabled','reset','InitialOutput','0');
set_param([m '/Voltage_loop/ss_done'],'OutputWhenDisabled','reset','InitialOutput','0');

disp('5/5 OLED 显示 SCP');
c = get_param([m '/Board_IO/OLED_Text'],'MATLABFunctionConfiguration');
opp = 'if nsw == 3, s(5,11:13) = uint8(''OPP''); end';
if contains(c.FunctionScript,opp) && ~contains(c.FunctionScript,'''SCP''')
    i = strfind(c.FunctionScript,opp);  j = i(1) + find(c.FunctionScript(i(1):end)==newline,1) - 1;
    c.FunctionScript = [c.FunctionScript(1:j) '        if nsw == 4, s(5,11:13) = uint8(''SCP''); end   % 输出短路' newline c.FunctionScript(j+1:end)];
else
    warning('OLED_Text 里没有找到 OPP 那一行，屏幕不显示 SCP，保护不受影响');
end
save_system(m);
disp('改好并保存了。打开 ctrl_sl/Protection 看一下，再在 ACF_PIL_model 里按 Ctrl+D 检查');
end

function build_chart(p, pos)
add_block('sflib/Chart',p,'Position',pos);
ch = find(sfroot,'-isa','Stateflow.Chart','Path',p);
ch.ActionLanguage = 'MATLAB';  ch.ChartUpdate = 'INHERITED';
% 数据
newdata(ch,'vb','Input','single','',1);  newdata(ch,'ia','Input','single','',2);  newdata(ch,'vout','Input','single','',3);
newdata(ch,'vin_ok','Output','boolean','0',1);  newdata(ch,'fault','Output','boolean','1',2);  newdata(ch,'code','Output','uint16','5',3);
loc = {'n_on','n_uv','n_ov','n_op','n_sc','t_run'};
for k = 1:numel(loc), newdata(ch,loc{k},'Local','uint16','0',0); end
newdata(ch,'t_off','Local','uint32','0',0);
par = {'VIN_ON','VIN_OFF','VIN_OFF_N','OVP_LEVEL','OVP_N','OPP_LEVEL','OPP_N','SCP_LEVEL','SCP_BLANK','SCP_N','RESTART_N'};
for k = 1:numel(par), newdata(ch,par{k},'Parameter','Inherit: Same as Simulink','',0); end
% 状态
w = Stateflow.State(ch);  w.Position = [60 60 300 110];
w.LabelString = strjoin({'WAIT_VIN', ...
    'entry: vin_ok = false; fault = true; n_on = uint16(0);', ...
    'during: n_on = min(n_on + uint16(1), uint16(20)) * uint16(vb >= VIN_ON);'}, newline);
r = Stateflow.State(ch);  r.Position = [480 60 460 190];
r.LabelString = strjoin({'RUN', ...
    'entry: vin_ok = true; fault = false; code = uint16(0);', ...
    'n_uv = uint16(0); n_ov = uint16(0); n_op = uint16(0); n_sc = uint16(0); t_run = uint16(0);', ...
    'during: t_run = min(t_run + uint16(1), SCP_BLANK);', ...
    'n_uv = min(n_uv + uint16(1), VIN_OFF_N) * uint16(vb < VIN_OFF);', ...
    'n_ov = min(n_ov + uint16(1), OVP_N) * uint16(vout > OVP_LEVEL);', ...
    'n_op = min(n_op + uint16(1), OPP_N) * uint16(ia > OPP_LEVEL);', ...
    'n_sc = min(n_sc + uint16(1), SCP_N) * uint16(t_run >= SCP_BLANK && vout < SCP_LEVEL);'}, newline);
h = Stateflow.State(ch);  h.Position = [60 330 300 100];
h.LabelString = strjoin({'HOLD', ...
    'entry: vin_ok = false; fault = true; t_off = uint32(0);', ...
    'during: t_off = min(t_off + uint32(1), uint32(4000000000));'}, newline);
% 默认进 WAIT_VIN，code = 5 (等输入电压)
d = Stateflow.Transition(ch);  d.Destination = w;  d.DestinationOClock = 0;
d.LabelString = '{code = uint16(5);}';
try, d.SourceEndpoint = [210 20];  d.MidPoint = [210 40]; catch, end   % 只影响画面位置
% WAIT_VIN -> RUN：母线连续 100 us 高于 VIN_ON
tr(ch,w,r,'[n_on >= uint16(20)]',1);
% RUN 出去：顺序 = 优先级
% 条件互相排斥，同时满足时按 过压 > 短路 > 过功率 > 欠压 的优先级，不依赖转移的执行顺序
tr(ch,r,h,'[n_ov >= OVP_N]{code = uint16(2);}',1);                                                       % 过压
tr(ch,r,h,'[n_sc >= SCP_N && n_ov < OVP_N]{code = uint16(4);}',2);                                        % 短路
tr(ch,r,h,'[n_op >= OPP_N && n_ov < OVP_N && n_sc < SCP_N]{code = uint16(3);}',3);                        % 过功率
tr(ch,r,w,'[n_uv >= VIN_OFF_N && n_ov < OVP_N && n_sc < SCP_N && n_op < OPP_N]{code = uint16(1);}',4);   % 欠压：直接回去等输入电压
% HOLD -> WAIT_VIN：1.5 s 到了重启；RESTART_N = 0 不出去 (锁死)
tr(ch,h,w,'[RESTART_N > 0 && t_off >= RESTART_N]',1);
end

function newdata(ch, name, scope, type, init, port)
d = Stateflow.Data(ch);  d.Name = name;  d.Scope = scope;  d.DataType = type;
if ~isempty(init), d.Props.InitialValue = init; end
if port > 0, d.Port = port; end
end
function tr(ch, a, b, label, order)
t = Stateflow.Transition(ch);  t.Source = a;  t.Destination = b;
t.LabelString = label;
try, t.ExecutionOrder = order; catch, end   % 版本不支持就跳过，条件本身已经互相排斥
end
function wire(sys, a, i, b, j)
pa = get_param([sys '/' a],'PortHandles');  pb = get_param([sys '/' b],'PortHandles');
add_line(sys, pa.Outport(i), pb.Inport(j), 'autorouting','on');
end
function fcnblk(p, pos, txt)
add_block('simulink/User-Defined Functions/MATLAB Function',p,'Position',pos);
c = get_param(p,'MATLABFunctionConfiguration');  c.FunctionScript = txt;
end
function s = txt_sense
s = strjoin({ ...
'function [vb,ia] = Sense(vout,iout,adc_vsw,K_OPP)'
'%#codegen'
'% 只做计算，不做判断：由 Vsw 算母线电压，输出电流做 10 ms 平均。每 5 us 执行一次'
'persistent vbf iaf'
'if isempty(vbf), vbf = single(0);  iaf = single(0); end'
'v = single(bitand(adc_vsw,uint16(4095)))*single(0.13076923);   % 3/4095 x 178.5'
'if adc_vsw >= uint16(4096)                       % S1 开通时：Vsw = 母线 + 4 x (Vout + 0.7)'
'    v = v - single(4)*(vout + single(0.7));'
'end'
'vbf = vbf + single(0.2)*(v - vbf);'
'iaf = iaf + K_OPP*(iout - iaf);'
'vb = vbf;  ia = iaf;'
'end'}', newline);
end
function s = init_lines
s = {'%% 保护第 2 版 (Protect_SM)', ...
     'SCP_LEVEL = single(10);            % 输出短路：Vout 低于它 (V)', ...
     'SCP_BLANK = uint16(4000);          % 启动后 4000 x 5 us = 20 ms 内不判短路 (软启动 10 ms)', ...
     'SCP_N     = uint16(200);           % 200 x 5 us = 1 ms', ...
     'RESTART_N = uint32(300000);        % 300000 x 5 us = 1.5 s 后重启；0 = 锁死'};
end
