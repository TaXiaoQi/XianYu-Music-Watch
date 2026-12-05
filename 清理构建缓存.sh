#!/usr/bin/env bash
# ============================================================
#   弦予音乐手表端 · 一键清理脚本（Linux/macOS）
#   Windows 同功能脚本：清理构建缓存.bat
#   说明：
#     - build/ohos 里的鸿蒙/安卓依赖态快照（pubspec.lock.android 等）
#       先暂存再还原：删掉会迫使下次安卓构建全量重新解析依赖（pub 直连巨慢）
#     - 永远不碰 rust/（源码）、releases/、.git
# ============================================================
set -u

cd "$(dirname "$0")" || exit 1
ROOT="$(pwd)"

ASSUME_YES=0
for arg in "$@"; do
  case "$arg" in
    --yes|-y) ASSUME_YES=1 ;;
    -h|--help)
      sed -n '2,10p' "$0" | sed 's/^# \{0,2\}//'
      exit 0
      ;;
  esac
done

size_of() {
  if [ -e "$1" ]; then du -sh "$1" 2>/dev/null | cut -f1; else echo "-"; fi
}

echo "============================================"
echo "  弦予音乐手表端 · 一键清理"
echo "  项目目录：$ROOT"
echo "============================================"
echo

ITEMS=()
[ -d "$ROOT/build" ]       && ITEMS+=("$ROOT/build|Flutter 构建输出（ohos 依赖态快照先暂存）")
[ -d "$ROOT/.dart_tool" ]  && ITEMS+=("$ROOT/.dart_tool|Dart 工具缓存")
[ -d "$ROOT/rust/target" ] && ITEMS+=("$ROOT/rust/target|Rust 构建缓存（cargo target）")
[ -d "$ROOT/android/.gradle" ] && ITEMS+=("$ROOT/android/.gradle|Gradle 项目缓存")
[ -d "$ROOT/ohos/build" ]  && ITEMS+=("$ROOT/ohos/build|鸿蒙构建中间产物")
[ -d "$ROOT/ohos/entry/build" ] && ITEMS+=("$ROOT/ohos/entry/build|鸿蒙 entry 构建产物")
[ -d "$ROOT/ohos/.hvigor" ] && ITEMS+=("$ROOT/ohos/.hvigor|hvigor 缓存")

if [ ${#ITEMS[@]} -eq 0 ]; then
  echo "没有发现可清理的内容，环境已是干净状态。"
  exit 0
fi

echo "将清理以下内容："
echo
for item in "${ITEMS[@]}"; do
  path="${item%%|*}"; desc="${item#*|}"
  printf "  · %-14s %s\n" "$(size_of "$path")" "$desc"
done
echo
echo "保留不动：rust/ 源码、lib/、ohos/ 配置与源码（AppScope/hvigor）、releases/、.git"
echo

if [ "$ASSUME_YES" -ne 1 ]; then
  printf "确认清理？[y/N] "
  read -r answer
  case "$answer" in
    y|Y|yes|YES) ;;
    *) echo "已取消。"; exit 0 ;;
  esac
  echo
fi

OHOS_STATE_DIR="$ROOT/build/ohos"
OHOS_STASH="${TMPDIR:-/tmp}/xy_watch_ohos_state"
STATE_FILES=(pubspec.lock.android package_config.android.json .pub-state-current)

# ohos 依赖态快照暂存（与 Windows bat 同逻辑）
STASHED=0
if [ -f "$OHOS_STATE_DIR/pubspec.lock.android" ]; then
  echo "[stash] 暂存 ohos pub-state 快照..."
  mkdir -p "$OHOS_STASH"
  for f in "${STATE_FILES[@]}"; do
    [ -f "$OHOS_STATE_DIR/$f" ] && cp "$OHOS_STATE_DIR/$f" "$OHOS_STASH/" && STASHED=1
  done
fi

STEP=0
TOTAL=${#ITEMS[@]}
for item in "${ITEMS[@]}"; do
  STEP=$((STEP + 1))
  path="${item%%|*}"; desc="${item#*|}"
  echo "[$STEP/$TOTAL] 清理：$desc"
  rm -rf "$path"
  echo "      完成"
done

if [ "$STASHED" -eq 1 ]; then
  mkdir -p "$OHOS_STATE_DIR"
  for f in "${STATE_FILES[@]}"; do
    [ -f "$OHOS_STASH/$f" ] && cp "$OHOS_STASH/$f" "$OHOS_STATE_DIR/"
  done
  rm -rf "$OHOS_STASH"
  echo "[stash] ohos pub-state 快照已还原"
fi

echo
echo "============================================"
echo "  清理完成！重新构建："
echo "    Android  : flutter build apk --v7 / --v8"
echo "    HarmonyOS: flutter build hap（.tools/flutter-ohos-344）"
echo "    （Rust 由 scripts/gradle-rust-hook 自动重编）"
echo "============================================"
