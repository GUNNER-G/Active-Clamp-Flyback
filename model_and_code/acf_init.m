% ACF 控制参数，全部集中在这里。改完保存，再运行一次 acf_init 才生效
% 都用 single，和 DSP 里的计算类型一致

%% 采样时间
Ts_ctrl   = 5e-6;                  % 控制程序周期 (填在采样时间里，用 double)
Ts        = single(20e-6);         % 电压环周期 = 4 x Ts_ctrl

%% 采样换算
ADC_LSB   = single(3.0/4095);      % 12 位 ADC，3.0 V 参考
K_vout    = single(7.977);         % Vout 分压 150k / 21.5k
K_iout    = single(2);             % 采样电阻 10 mohm x 50 倍

%% 电压环 PI (双线性变换)
Kp        = single(0.7565);
Ki        = single(340.8);
Kb        = single(450.495704);    % 抗积分饱和 = Ki/Kp
VCOMP_MAX = single(0.66125);       % 峰值电流命令上限 (V)，除以 0.135 = A

%% 软启动
VREF_MAX  = single(20);            % 输出电压 (V)
SS_DELAY  = single(5e-3);          % 多久后开始升压 (s)
SS_SLOPE  = single(4000);          % 上升速度 (V/s)：5 ms 升到 20 V
SS_DONE_N = single(500);           % 500 x 20 us = 10 ms，软启动结束

%% 3.85 A 限流
I_LIMIT   = single(3.85);          % 平均输出电流上限 (A)
K_IAVG    = single(0.001996008);   % 电流平均滤波，约 10 ms
K_CC      = single(0.0012);        % 限流环积分增益

%% 峰值电流 (Peak_Current)
AAM_PK_MIN = single(0.24);         % AAM 最低峰值 (V)
ABM_PK     = single(0.30);         % ABM 固定峰值 (V) = 2.22 A
LPM_PK_MIN = single(0.15);         % LPM 最低峰值 (V)
K_DAC      = single(5460);         % 放大 4 倍后，3.0 V = 4095

%% S1 宽度，单位 ns (S1_OnTime)
K_DEMAG    = single(222222.222);   % Lm/(N x Rcs)，换算成 ns
V_LOW      = single(5);            % Vout 低于 5 V 时用固定宽度
TD_DEF     = single(1000);         % 固定宽度
TD_MIN     = single(100);          % 最短
TD_MAX     = single(8000);         % 最长
TD_FIRST   = single(300);          % 每包第一个 S1，在 trim 上多加
TD_FIRST_MAX = single(2000);       % 每包第一个 S1 的最长宽度
K_5NS      = single(0.2);          % ns 换成 5 ns 一格

%% 过流保护 (下一组)
K_CS       = single(0.25);         % Vcs 进 ADC 前放大了 4 倍，这里除回来
OCP_LEVEL  = single(0.74);         % 约 5.5 A
OCP_N      = uint16(3);            % 连续 3 拍就停机

%% ZVS 修正，单位 ns (下一组)
TRIM_INIT  = single(300);          % 初值
TRIM_UP    = single(60);           % 没做到 ZVS：每拍加
TRIM_DOWN  = single(-1);           % 有余量：每拍减
TRIM_LIM   = single(3000);         % 修正范围 ±3000

%% 脉冲计数 (下一组)
NPUL_MAX   = uint16(60000);        % 数到这里就不再加
ABM_PK_HI = single(0.40);          % ABM 峰值上限 (V) = 2.96 A

%% 保护 (Protection)
VIN_ON    = single(100);           % 母线高于它才启动 (V)，约 72 Vac
VIN_OFF   = single(85);            % 母线低于它算欠压 (V)，约 61 Vac
VIN_OFF_N = uint16(12000);         % 12000 x 5 us = 60 ms
OVP_LEVEL = single(22.5);          % 输出过压 (V)
OVP_N     = uint16(4);             % 4 x 5 us = 20 us
OPP_LEVEL = single(3.75);          % 过功率：平均输出电流 (A)
OPP_N     = uint16(32000);         % 32000 x 5 us = 160 ms
K_OPP     = single(4.9975e-4);     % 电流平均滤波，10 ms

%% 保护第 2 版 (Protect_SM)
SCP_LEVEL = single(10);            % 输出短路：Vout 低于它 (V)
SCP_BLANK = uint16(4000);          % 启动后 4000 x 5 us = 20 ms 内不判短路 (软启动 10 ms)
SCP_N     = uint16(200);           % 200 x 5 us = 1 ms
RESTART_N = uint32(300000);        % 300000 x 5 us = 1.5 s 后重启；0 = 锁死
SCP_VCOMP = single(0.60);          % 短路的第二个条件：峰值命令 >= 0.60 V (对应 TI 的 OPP 门限 600 mV)


%%设置代码生成地址
Simulink.fileGenControl('set', ...
    'CodeGenFolder','D:\MATLAB\PIL\Simulink_based\Codegen', ...
    'CacheFolder','D:\MATLAB\PIL\Simulink_based\Codegen', ...
    'createDir',true);

