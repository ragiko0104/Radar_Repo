function obs = bench_mirror_measure(base,manifest,labels)
%BENCH_MIRROR_MEASURE 从示波器 MAT 清单分离 14.8 GHz 两侧的上扫和下扫。
%
% 功能说明
%   在 160 ns Hann 窗同时拟合主峰、镜像、中心泄漏和直流，跨脉冲平均功率。
%   pulseStartUs 均相对于首个实测样点，允许只保存换路周围的局部波形。
% 输入参数
%   base - 编译的单脉冲描述，含标定批次标识。
%   manifest - 采集清单 JSON 文件路径。
%   labels - 按拟合顺序给定的采集标签。
% 输出参数
%   obs - 每行一个差频点、每列一组采集的电压平方及相位参考。
m = base.meta;
doc = jsondecode(fileread(manifest,'Encoding','UTF-8'));
assert(strcmp(doc.batchId,m.batchId) && islogical(doc.simulated) && isequal(doc.simulated,m.simulated), ...
    'mirror:Source','Wrong batchId or mixed synthetic and physical records.');
items = doc.records;
assert(numel(items)==numel(labels) && isequal(sort(string({items.label})),sort(labels)), ...
    'mirror:Labels','Missing, duplicate or unexpected capture labels.');
files = strings(1,numel(labels));
grid = (30:2.5:80).';
tCenter = m.foldUs-grid/(2*m.slopeMHzUs);
nGroup = numel(labels);
main = zeros(numel(grid),nGroup);
image = main;
relativePhase = complex(main);
residual = main;
counts = zeros(1,nGroup);
for j = 1:nGroup
    row = items(strcmp({items.label},labels(j)));
    file = fullfile(fileparts(manifest),row.file);
    if startsWith(row.file,filesep) || ~isempty(regexp(row.file,'^[A-Za-z]:[\\/]','once'))
        file = row.file;
    end
    [ok,attr] = fileattrib(file);
    assert(ok && isscalar(attr) && ~attr.directory && ~any(strcmpi(files,attr.Name)), ...
        'mirror:Files','Each phase requires a distinct saved MAT file.');
    files(j) = string(attr.Name);
    a = load(file,'capture');
    c = a.capture;
    if isfield(c,'simulated')
        assert(isequal(c.simulated,m.simulated),'mirror:Mode','Capture type disagrees with the plan.');
    end
    f = c.sampleRateHz;
    validateattributes(f,{'numeric'},{'real','scalar','finite','>',36e9});
    fs = double(f)/1e6;
    assert(isvector(c.voltageV) && isnumeric(c.voltageV) && isreal(c.voltageV), ...
        'mirror:Voltage','capture.voltageV must be one real waveform in volts.');
    if j==1
        expectedFs = fs;
    end
    assert(fs==expectedFs,'mirror:Sampling','Keep the same scope sampling rate for all states.');
    starts = row.pulseStartUs;
    validateattributes(starts,{'numeric'},{'real','nonempty','vector','finite','increasing'});
    counts(j) = numel(starts);
    if ~isfield(c,'channel'), c.channel = []; end
    if j==1, channel = c.channel; end
    assert(isequal(c.channel,channel),'mirror:Channel','Keep the same scope channel.');
    assert(all(diff(starts)>1),'mirror:Starts','Overlapping analysis windows.');
    for start = double(starts(:)).'
        [h,r] = fit_pair(c.voltageV,fs,start,[tCenter;45.60],m.slopeMHzUs,m.foldUs);
        anchor = h(end,1);
        h = h(1:end-1,:);
        r = r(1:end-1);
        main(:,j) = main(:,j)+abs(h(:,1)).^2;
        image(:,j) = image(:,j)+abs(h(:,2)).^2;
        residual(:,j) = residual(:,j)+r;
        % Use the first pre-gate window as the phase reference for each shot.
        relativePhase(:,j) = relativePhase(:,j)+h(:,1).*conj(anchor);
    end
    clear a c
end
obs = struct('labels',labels,'files',files,'counts',counts,'sampleRateHz',expectedFs*1e6,'channel',channel, ...
    'beatMHz',grid,'timeUs',tCenter,'mainV2',main./counts,'imageV2',image./counts, ...
    'residualV2',residual./counts,'mainPhaseRad',angle(relativePhase));
assert(all(isfinite(main(:))) && all(main(:)>0) && all(isfinite(image(:))), ...
    'mirror:Signal','Non-finite or missing main signal.');
end

function [h,residual] = fit_pair(x,fs,start,centers,slope,fold)
%FIT_PAIR 在局部实数波形中联合估计两个复相量。
% 功能说明  复基带的二次相位方向固定，两个幅度、相位均独立拟合。
% 输入参数  x 为电压，fs 为每微秒采样数，时间为 µs，斜率为 MHz/µs。
% 输出参数  h 的两列为主峰和镜像，residual 为每窗残差均方。
half = round(.080*fs);
u = (-half:half).';
w = .5+.5*cos(pi*u/half);
h = complex(zeros(numel(centers),2));
residual = zeros(numel(centers),1);
for k = 1:numel(centers)
    ix = round((start+centers(k))*fs)+u;
    assert(ix(1)>=0 && ix(end)<numel(x),'mirror:Coverage','Insufficient scope samples around the seam.');
    y = double(x(ix+1));
    y = y(:);
    assert(all(isfinite(y)),'mirror:Voltage','Non-finite voltage in the fitting interval.');
    dt = ix/fs-start-fold;
    theta = 2*pi*14800*dt;
    model = [theta+.5*2*pi*slope*dt.^2 theta-.5*2*pi*slope*dt.^2 theta];
    q = [cos(model) -sin(model) ones(size(u))];
    a = (q'*(q.*w))\(q'*(w.*y));
    h(k,:) = complex(a(1:2),a(4:5)).';
    residual(k) = sum(w.*(q*a-y).^2)/sum(w);
end
end
