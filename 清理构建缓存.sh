#!/usr/bin/env bash
# ============================================================
#   弦予音乐手表端 · 一键清理脚本（Linux/macOS）
#   Windows 同功能脚本：清理构建缓存.bat
#   说明：
#     - build/ohos 里的鸿蒙/安卓依赖态快照（pubspec.lock.android 等）
#       先暂存再还原：删掉会迫使下次安卓构建全量重新解析依赖（pub 直连巨慢）
#     - 覆盖 Flutter/Dart、Rust（含 Core 子模块与插件宿主）、Gradle、
#       HarmonyOS（含就地物化的 .so / flutter_assets / oh_modules）产物
#     - 永远不碰 lib/、rust/ 与 ohos/ 源码、releases/、.git、签名与 lock 文件
# ============================================================
set -u

cd "$(dirname "$0")" || exit 1
ROOT="$(pwd)"

ASSUME_YES=0
for arg in "$@"; do
  case "$arg" in
    --yes|-y) ASSUME_YES=1 ;;
    -h|--help)
      sed -n '2,11p' "$0" | sed 's/^# \{0,2\}//'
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
add_item() {
  local path="$1" desc="$2"
  [ -e "$path" ] && ITEMS+=("$path|$desc")
}

add_item "$ROOT/build" \
  "Flutter 构建输出（ohos 依赖态快照先暂存）"
add_item "$ROOT/.dart_tool" \
  "Dart 工具缓存"
add_item "$ROOT/.flutter-plugins-dependencies" \
  "Flutter 插件依赖清单（自动生成）"
add_item "$ROOT/third_party/wearable_rotary/.dart_tool" \
  "第三方表冠组件 Dart 工具缓存"
add_item "$ROOT/.idea" \
  "根目录 IDE 元数据（自动重建）"
add_item "$ROOT/ohos/.idea" \
  "鸿蒙 IDE 元数据与缓存（自动重建）"
add_item "$ROOT/android/xianyu_watch_android.iml" \
  "Android Studio 模块文件（自动重建）"
add_item "$ROOT/rust/target" \
  "Rust 壳层构建缓存（cargo target）"
add_item "$ROOT/rust/core/target" \
  "Rust Core 构建缓存（cargo target）"
add_item "$ROOT/rust/core/xy-plugin-host/target" \
  "Rust 插件宿主构建缓存（cargo target）"
add_item "$ROOT/android/.gradle" \
  "Gradle 项目缓存"
add_item "$ROOT/android/.kotlin" \
  "Kotlin 编译器会话缓存"
add_item "$ROOT/android/build" \
  "Android 构建目录"
add_item "$ROOT/android/app/build" \
  "Android app 构建目录"
add_item "$ROOT/android/app/src/main/java/io/flutter/plugins/GeneratedPluginRegistrant.java" \
  "Flutter 自动生成的 Android 插件注册表"
add_item "$ROOT/ohos/build" \
  "鸿蒙构建中间产物"
add_item "$ROOT/ohos/entry/build" \
  "鸿蒙 entry 构建产物"
add_item "$ROOT/ohos/.hvigor" \
  "hvigor 缓存"
add_item "$ROOT/ohos/entry/libs" \
  "鸿蒙就地构建 Rust .so（自动重生成）"
add_item "$ROOT/ohos/entry/src/main/resources/rawfile" \
  "鸿蒙 flutter_assets 与构建信息（自动重生成）"
add_item "$ROOT/ohos/entry/src/main/ets/plugins" \
  "鸿蒙 GeneratedPluginRegistrant（自动重生成）"
add_item "$ROOT/ohos/oh_modules" \
  "鸿蒙 ohpm 物化依赖（构建时重装）"
add_item "$ROOT/ohos/entry/oh_modules" \
  "鸿蒙 entry ohpm 物化依赖（构建时重装）"
add_item "$ROOT/ohos/node_modules" \
  "鸿蒙 hvigor 插件依赖（构建时重装）"
add_item "$ROOT/third_party/flutter_secure_storage_ohos/ohos/build" \
  "第三方安全存储鸿蒙构建产物"
add_item "$ROOT/third_party/flutter_secure_storage_ohos/ohos/oh_modules" \
  "第三方安全存储鸿蒙物化依赖"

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
echo "保留不动：lib/、rust/ 源码（含 core 子模块）、ohos/ 配置与源码、"
echo "          releases/、.git/、签名/本地配置、pubspec.lock 与 ohos 依赖 lock"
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
