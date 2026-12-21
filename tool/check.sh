#!/usr/bin/env bash
# 腕上端前端本地质量门禁：与 .github/workflows/ci.yml 保持一致。
set -euo pipefail
cd "$(dirname "$0")/.."

dart format --output=none --set-exit-if-changed lib test tool
flutter analyze --no-pub
flutter test --no-pub
