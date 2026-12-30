function check_marker_table(a, singleWindow)
%CHECK_MARKER_TABLE 核对已加载的 32 根组周期序列表，不写仪器。
% 功能说明
%   普通表每组双标记。定长表首组双标记，其余 191 组仅 CH3。
% 输入参数
%   a 为已连接的 M8195A 会话，singleWindow 为逻辑标量。
% 输出参数
%   无。核验段号、循环数、读回长度和首末控制位，未校验实际模拟输出。
assert(islogical(singleWindow) && isscalar(singleWindow))
assert(a.query(':INST:DACM?')=="MARK" && a.query(':FUNC1:MODE?')=="STS")
assert(a.query(':STAB:SEQ:SEL?')=="0" && a.query(':INIT:CONT?')=="1")
groups=1+191*double(singleWindow);
n=2*groups;
v=str2double(split(strip(string(a.query(sprintf(':STAB:DATA? 0,%d',6*n)))),','));
assert(numel(v)==6*n && all(isfinite(v)))
v=reshape(v,6,[]);
ctrl=ones(1,n)*hex2dec('01000000');
ctrl(1)=hex2dec('11000000');
ctrl(end)=hex2dec('61000000');
ids=repmat([3 2],1,groups);
ids(1)=1;
assert(isequal(v(1,:),ctrl) && all(v(2,:)==1) && isequal(v(3,:),repmat([1 66713],1,groups)))
assert(isequal(v(4,:),ids) && all(v(5,:)==0))
assert(isequal(v(6,:),repmat([706559 30719],1,groups)))
assert(~isempty(regexp(char(a.query(':SYST:ERR?')),'^[+-]?0\s*,','once')))
end
