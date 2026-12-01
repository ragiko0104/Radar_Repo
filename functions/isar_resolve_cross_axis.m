function [crossAxisM, scaleFactor, resolvedMode] = isar_resolve_cross_axis(isarResOrPost, targetIndex, projectionMode)
%ISAR_RESOLVE_CROSS_AXIS 按指定的 LOS 角速度投影模式返回单个目标的方位坐标轴。
%
% 功能说明：
%   默认沿用 post 中按 LOS 投影定标的坐标轴。忽略投影时，按投影角速度与三维
%   角速度模长之比缩放方位轴。几何信息取自 post，字段缺失时可读取 scene。
%
% 输入参数：
%   isarResOrPost  - 1×1 struct，isarpath_run 输出 isarRes（含 .post）或 isarPost
%   targetIndex    - 1×1 正整数，目标在 post.crossAxisM 中的索引
%   projectionMode - (可选) char 行向量或 string 标量，忽略大小写。默认或空时为
%                    "effectiveLos"，可选 "ignoreLosProjection"
%
% 输出参数：
%   crossAxisM   - 方位坐标向量 (m)，形状与原轴一致；缩放时为 double
%   scaleFactor  - 1×1 double，方位轴缩放因子（无量纲，默认 1）
%   resolvedMode - 1×1 string，规范化的投影模式名称

if nargin < 3 || isempty(projectionMode) || isequal(projectionMode, "")
    projectionMode = "effectiveLos";
end
modes = ["effectiveLos", "ignoreLosProjection"];
if ~((ischar(projectionMode) && isrow(projectionMode)) || ...
        (isstring(projectionMode) && isscalar(projectionMode))) || ...
        ~any(strcmpi(projectionMode, modes))
    error('RV_ISAR_Path:UnsupportedCrossRangeProjectionMode', ...
        'crossRangeProjectionMode 必须为 "effectiveLos" 或 "ignoreLosProjection"。');
end
resolvedMode = modes(strcmpi(projectionMode, modes));

validateattributes(isarResOrPost, {'struct'}, {'scalar'}, mfilename, 'isarResOrPost');
if isfield(isarResOrPost, 'post')
    post = isarResOrPost.post;
else
    post = isarResOrPost;
end
if resolvedMode == "effectiveLos"
    crossAxisM = post.crossAxisM{targetIndex};
    scaleFactor = 1;
    return;
end

geometry = [];
if isfield(post, 'crossRangeGeometry')
    geometry = post.crossRangeGeometry;
elseif isfield(isarResOrPost, 'post') && isfield(isarResOrPost, 'scene') && ...
        isfield(isarResOrPost.scene, 'crossRangeGeometry')
    geometry = isarResOrPost.scene.crossRangeGeometry;
end
geometryError = 'RV_ISAR_Path:MissingCrossRangeGeometry';
if ~(isnumeric(targetIndex) && isreal(targetIndex) && isscalar(targetIndex) && ...
        isfinite(targetIndex) && targetIndex == fix(targetIndex) && targetIndex >= 1 && ...
        targetIndex <= numel(geometry) && targetIndex <= numel(post.crossAxisM)) || ...
        ~isstruct(geometry) || ~all(isfield(geometry, {'effectiveRateRadps', 'effectiveAngularVelocity_I'}))
    error(geometryError, '所选目标缺少方位定标几何信息，或目标索引超出范围。');
end
g = geometry(targetIndex);
rate = g.effectiveRateRadps;
omega = g.effectiveAngularVelocity_I;
if ~(isnumeric(rate) && isreal(rate) && isscalar(rate) && isfinite(rate) && rate > 0)
    error(geometryError, '目标 %d 的 effectiveRateRadps 必须为有限正标量。', targetIndex);
end
if ~(isnumeric(omega) && isreal(omega) && isvector(omega) && numel(omega) == 3 && all(isfinite(omega(:))))
    error(geometryError, '目标 %d 的 effectiveAngularVelocity_I 必须为有限三元向量。', targetIndex);
end
angularSpeed = norm(double(omega(:)));
if ~(isfinite(angularSpeed) && angularSpeed > 0)
    error(geometryError, '目标 %d 的三维有效角速度模长必须为有限正数。', targetIndex);
end
scaleFactor = double(rate) / angularSpeed;
crossAxisM = double(post.crossAxisM{targetIndex}) .* scaleFactor;
end
