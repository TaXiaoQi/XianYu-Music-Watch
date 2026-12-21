# 腕上端前端本地质量门禁：与 .github/workflows/ci.yml 保持一致。
$ErrorActionPreference = 'Stop'
Set-Location (Join-Path $PSScriptRoot '..')

dart format --output=none --set-exit-if-changed lib test tool
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
flutter analyze --no-pub
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
flutter test --no-pub
exit $LASTEXITCODE
