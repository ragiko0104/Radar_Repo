$ErrorActionPreference='Stop'
Set-Location -LiteralPath $PSScriptRoot
$csc495=Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
& $csc495 /nologo /unsafe /optimize+ /platform:x64 /out:Port495.exe AmdOpenCL.cs Scene.cs Playback.cs Bench.cs
if ($LASTEXITCODE -ne 0) { throw "Compiler exit $LASTEXITCODE" }
