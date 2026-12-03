function ds = rcs_load_dataset(sourceSpec)
%RCS_LOAD_DATASET 读取共享 FEKO 工作簿或内存复增益表，并统一频率和视角轴。
%
% 功能说明：
%   共享工作簿按频率分块，每块内按 Phi 递增。逐块校验角度后，将两个
%   极化的复电场乘以 sqrt(4*pi)，输出频率为行、视角为列的矩阵。
%   文件按绝对路径缓存，修改时间或字节数变化时重新读取。
%
% 输入参数：
%   sourceSpec - 可选，空值使用公共库 docs/rcs_data/RCS_data.xlsx；
%       字符向量或字符串标量指定相同格式的 .xlsx 文件。内存标量结构体
%       需含 frequencyHz、phiDeg 和 gainTheta（别名 gain），可选 gainPhi。
%       内存增益已包含幅度因子，缺省的正交极化增益为零。
%
% 输出参数：
%   ds - 1×1 struct。frequencyHz (Nf×1 double, Hz)、phiDeg (Na×1 double, °)、
%       gainTheta 和 gainPhi (Nf×Na complex double)、sourcePath (string 标量，
%       内存输入为空字符串)、geometry (尺寸单位 m，原点位于底面圆心)。

if nargin < 1 || isempty(sourceSpec) || isequal(sourceSpec, "")
    entry = which('radar.echo_generate_rcs_lfm');
    if isempty(entry)
        error('RV_ISAR_Path:RcsLibraryMissing', ...
            '找不到 radar.echo_generate_rcs_lfm，请先运行 startup_project。');
    end
    libRoot = fileparts(fileparts(fileparts(entry)));
    sourceSpec = fullfile(libRoot, 'docs', 'rcs_data', 'RCS_data.xlsx');
end
if isstruct(sourceSpec) && isscalar(sourceSpec)
    ds = normalize_dataset(sourceSpec, "");
    return
end
if ~((ischar(sourceSpec) && isrow(sourceSpec)) || ...
        (isstring(sourceSpec) && isscalar(sourceSpec) && ~ismissing(sourceSpec)))
    error('RV_ISAR_Path:InvalidRcsSource', '请输入 .xlsx 路径或内存标量结构体。');
end
[~, ~, ext] = fileparts(sourceSpec);
if ~strcmpi(ext, '.xlsx') || ~isfile(sourceSpec)
    error('RV_ISAR_Path:InvalidRcsFile', '找不到指定的 .xlsx 文件：%s', sourceSpec);
end
fileInfo = dir(sourceSpec);
sourcePath = fullfile(fileInfo.folder, fileInfo.name);
key = sourcePath;
if ispc
    key = lower(key);
end
persistent cache
if isempty(cache)
    cache = containers.Map('KeyType', 'char', 'ValueType', 'any');
end
if isKey(cache, key)
    cached = cache(key);
    if cached.modified == fileInfo.datenum && cached.bytes == fileInfo.bytes
        ds = cached.dataset;
        return
    end
end

tbl = readtable(sourcePath, 'Sheet', 1, 'VariableNamingRule', 'preserve');
cols = {'Theta', 'Phi', 'Re(Etheta)', 'Im(Etheta)', 'Re(Ephi)', 'Im(Ephi)'};
if ~all(ismember(cols, tbl.Properties.VariableNames))
    error('RV_ISAR_Path:InvalidRcsColumns', '工作簿需要 Theta、Phi 和两种极化的复电场列。');
end
for k = 1:numel(cols)
    values = tbl.(cols{k});
    if ~isnumeric(values) || ~isreal(values) || ~all(isfinite(values), 'all')
        error('RV_ISAR_Path:InvalidRcsColumnData', '列 %s 必须为有限实数。', cols{k});
    end
end
frequencyHz = (12e9:50e6:18e9).';
phiDeg = (33:0.2:57).';
nAngles = numel(phiDeg);
if height(tbl) ~= numel(frequencyHz) * nAngles || any(abs(tbl.Theta - 90) > 1e-8) || ...
        any(abs(reshape(tbl.Phi, nAngles, []) - phiDeg) > 1e-8, 'all')
    error('RV_ISAR_Path:InvalidRcsWorkbookGrid', ...
        '期望 121 个频块，每块均为 Theta=90°、Phi=33°:0.2°:57°，请核对行数与顺序。');
end
eTheta = complex(tbl.('Re(Etheta)'), tbl.('Im(Etheta)'));
ePhi = complex(tbl.('Re(Ephi)'), tbl.('Im(Ephi)'));
% 非共轭转置保持 FEKO 导出的虚部符号。
raw = struct('frequencyHz', frequencyHz, 'phiDeg', phiDeg, ...
    'gainTheta', sqrt(4*pi) .* reshape(eTheta, nAngles, []).', ...
    'gainPhi', sqrt(4*pi) .* reshape(ePhi, nAngles, []).');
ds = normalize_dataset(raw, string(sourcePath));
cache(key) = struct('modified', fileInfo.datenum, 'bytes', fileInfo.bytes, 'dataset', ds);
end

function ds = normalize_dataset(raw, sourcePath)
if ~all(isfield(raw, {'frequencyHz', 'phiDeg'}))
    error('RV_ISAR_Path:InvalidRcsAxes', '内存数据需包含 frequencyHz 和 phiDeg。');
end
frequencyHz = normalize_axis(raw.frequencyHz, 'frequencyHz');
phiDeg = normalize_axis(raw.phiDeg, 'phiDeg');
if numel(frequencyHz) < 2 || frequencyHz(1) <= 0
    error('RV_ISAR_Path:InvalidRcsAxes', 'frequencyHz 至少需要两个正频点。');
end
if isfield(raw, 'gainTheta')
    gainTheta = raw.gainTheta;
elseif isfield(raw, 'gain')
    gainTheta = raw.gain;
else
    error('RV_ISAR_Path:MissingRcsGain', '内存数据需包含 gainTheta 或 gain。');
end
matrixSize = [numel(frequencyHz), numel(phiDeg)];
gainTheta = normalize_gain(gainTheta, matrixSize, 'gainTheta');
if isfield(raw, 'gainPhi')
    gainPhi = normalize_gain(raw.gainPhi, matrixSize, 'gainPhi');
else
    gainPhi = complex(zeros(matrixSize));
end
geometry = struct('lengthM', 0.900, 'baseRadiusM', 0.233, ...
    'noseRadiusM', 0.026, 'origin', "baseCenter");
ds = struct('frequencyHz', frequencyHz, 'phiDeg', phiDeg, 'gainTheta', gainTheta, ...
    'gainPhi', gainPhi, 'sourcePath', sourcePath, 'geometry', geometry);
end

function axisValues = normalize_axis(raw, name)
if ~isnumeric(raw) || ~isreal(raw) || ~isvector(raw) || isempty(raw) || any(~isfinite(raw))
    error('RV_ISAR_Path:InvalidRcsAxes', '%s 必须为非空有限实数向量。', name);
end
axisValues = double(raw(:));
if any(diff(axisValues) <= 0)
    error('RV_ISAR_Path:InvalidRcsAxes', '%s 必须严格递增。', name);
end
end

function gain = normalize_gain(raw, matrixSize, name)
if ~isnumeric(raw) || ~isequal(size(raw), matrixSize) || any(~isfinite(raw), 'all')
    error('RV_ISAR_Path:InvalidRcsGain', '%s 应为有限的 %d×%d 数值矩阵。', ...
        name, matrixSize(1), matrixSize(2));
end
gain = double(raw);
if isreal(gain)
    gain = complex(gain);
end
end
