#!/usr/bin/env bash
# Rust 自动编译钩子（POSIX / Linux / macOS 版，与 gradle-rust-hook.ps1 逻辑一致）。
# 由 android/app/build.gradle.kts 的 rustHook 任务在非 Windows 平台调用：
# flutter run / flutter build / gradle 构建时自动检测并编译 Rust（绑定 + .so）。
#
# 退出码：0 = 无需处理或构建成功；3 = 绑定内容已变更（release 构建当轮生效，
#         debug 需重跑一次）；绑定逐字节不变（纯 Rust 逻辑变更）时返回 0 直接放行。
#         其他 = 失败（Gradle 任务报错）。
# XIANMU_SKIP_RUST=1 可完全跳过（直接复用工程中已有 .so 产物）。
# XIANMU_RUST_ABI=v8|v7 选择单 ABI 出包，缺省双 ABI 全编（与 ps1 一致）。
#
# 与 ps1 的差异：仅去掉了 Windows 专属的路径规避（ascii-env、UNC 长路径、
# LLVM 的 Program Files 固定安装位），NDK/LLVM 在 POSIX 下走常规检测。

set -u

ROOT="$(cd "$(dirname "$0")/.." && pwd)"

[ "${XIANMU_SKIP_RUST:-0}" = "1" ] && exit 0

# XIANMU_RUST_LIVE=1：由包装器在终端前台前置调用时开启——cargo/codegen 输出直出
# 终端（Rust 编译进度条实时可见），不再重定向到 build/rust-hook.log；gradle
# rustHook 内部调用保持重定向行为不变。
LIVE=0
[ "${XIANMU_RUST_LIVE:-0}" = "1" ] && LIVE=1

BINDINGS="$ROOT/lib/src/rust/frb_generated.dart"
# 全部 Rust crate 源码（rust/src 为主 crate；rust/core/src 为核心引擎 crate，
# 漏掉会导致 core 改动后 .so 判定「新鲜」而跳过重编译）
RUST_SRC_DIRS=("$ROOT/rust/src" "$ROOT/rust/core/src")
HOOK_LOG="$ROOT/build/rust-hook.log"
mkdir -p "$(dirname "$HOOK_LOG")"

log() { printf '%s\n' "$*" >&2; }

# ---- ABI 选择：XIANMU_RUST_ABI 支持 v8 / v7 / x64 或逗号组合（如 v8,x64），
# 缺省双 ABI 全编。x86_64 供 Wear OS 模拟器使用（与 ps1 一致）。 ----
ABI_TABLE_arm64="aarch64-linux-android"
ABI_TABLE_v7="armv7-linux-androideabi"
ABI_TABLE_x64="x86_64-linux-android"
ABI_TOKEN_map() {
  case "$1" in
    v8)  echo arm64-v8a ;;
    v7)  echo armeabi-v7a ;;
    x64) echo x86_64 ;;
  esac
}
if [ -n "${XIANMU_RUST_ABI:-}" ]; then
  ABIS=()
  IFS=',' read -ra _toks <<< "$XIANMU_RUST_ABI"
  for t in "${_toks[@]}"; do
    a="$(ABI_TOKEN_map "$(echo "$t" | tr -d '[:space:]')")"
    [ -n "$a" ] && ABIS+=("$a")
  done
  [ "${#ABIS[@]}" -eq 0 ] && ABIS=(arm64-v8a armeabi-v7a)
else
  ABIS=(arm64-v8a armeabi-v7a)
fi

# ---- 新鲜度检测：目标产物缺失，或任何 rust 源/配置文件比产物新则需重建 ----
RUST_FILESChanged() { # $1 = 参照文件；存在比其新的 .rs 源文件时返回 0
  local ref="$1"
  [ ! -e "$ref" ] && return 0
  local d
  for d in "${RUST_SRC_DIRS[@]}"; do
    [ -n "$(find "$d" -type f -name '*.rs' ! -name 'frb_generated.rs' -newer "$ref" -print -quit 2>/dev/null)" ] && return 0
  done
  return 1
}

needSo=1
soMissing=0
for abi in "${ABIS[@]}"; do
  [ -e "$ROOT/android/app/src/main/jniLibs/$abi/libxianyu_core.so" ] || soMissing=1
done
if [ "$soMissing" -eq 0 ]; then
  # 逐产物判定：任一 .rs 源/配置文件比任一所选 ABI 产物新即重建
  # （等价于「最旧产物 vs 最新源码」，且只用 find -newer / test -nt，macOS/Linux 通用）。
  needSo=0
  for abi in "${ABIS[@]}"; do
    soFile="$ROOT/android/app/src/main/jniLibs/$abi/libxianyu_core.so"
    for d in "${RUST_SRC_DIRS[@]}"; do
      [ -n "$(find "$d" -type f -name '*.rs' ! -name 'frb_generated.rs' -newer "$soFile" -print -quit 2>/dev/null)" ] && needSo=1
    done
    for cfg in "$ROOT/rust/Cargo.toml" "$ROOT/rust/Cargo.lock" "$ROOT/flutter_rust_bridge.yaml"; do
      [ -e "$cfg" ] && [ "$cfg" -nt "$soFile" ] && needSo=1
    done
  done
fi

needCodegen=1
if [ -e "$BINDINGS" ]; then
  needCodegen=0
  RUST_FILESChanged "$BINDINGS" && needCodegen=1
fi

if [ "$needSo" -eq 0 ] && [ "$needCodegen" -eq 0 ]; then exit 0; fi

log "[rust-hook] Building Rust..."

# ---- 工具链定位 ----
CARGO_BIN="${CARGO_HOME:-$HOME/.cargo}/bin"
if [ ! -d "$CARGO_BIN" ]; then
  cargoPath="$(command -v cargo 2>/dev/null || true)"
  [ -n "$cargoPath" ] && CARGO_BIN="$(dirname "$cargoPath")"
fi
case ":$PATH:" in
  *":$CARGO_BIN:"*) ;;
  *) export PATH="$CARGO_BIN:$PATH" ;;
esac

# ANDROID_HOME：优先环境变量，其次 Linux/macOS 默认 SDK 位置
if [ -z "${ANDROID_HOME:-}" ]; then
  for cand in "$HOME/Android/Sdk" "$HOME/Library/Android/sdk"; do
    if [ -d "$cand" ]; then ANDROID_HOME="$cand"; break; fi
  done
fi
export ANDROID_HOME="${ANDROID_HOME:-}"
export ANDROID_SDK_ROOT="${ANDROID_SDK_ROOT:-$ANDROID_HOME}"

# NDK：取 SDK 下 ndk/ 目录中版本号最新的一个
if [ -n "$ANDROID_HOME" ] && [ -d "$ANDROID_HOME/ndk" ]; then
  ndkVer="$(ls -1 "$ANDROID_HOME/ndk" 2>/dev/null | sort -V | tail -n1)"
  if [ -n "$ndkVer" ]; then
    export ANDROID_NDK_HOME="$ANDROID_HOME/ndk/$ndkVer"
    export ANDROID_NDK_ROOT="$ANDROID_HOME/ndk/$ndkVer"
  fi
fi

# libclang（rquickjs-sys 0.12+ 的 bindgen 依赖）：macOS Homebrew / Debian 系
# 常见位置自动探测，已显式设置 LIBCLANG_PATH 时不覆盖
if [ -z "${LIBCLANG_PATH:-}" ]; then
  for cand in /opt/homebrew/opt/llvm/lib /usr/local/opt/llvm/lib /usr/lib/llvm-*/lib; do
    for f in "$cand"/libclang.*; do
      if [ -e "$f" ]; then export LIBCLANG_PATH="$cand"; break 2; fi
    done
  done
fi

if [ "$needCodegen" -eq 1 ]; then
  log "[rust-hook] Generating Dart bindings..."
  # 先快照现有 Dart 绑定内容：codegen 产出是确定性的，Rust 逻辑变更（未动
  # API）时产物逐字节不变 → debug 构建无需中断（与 ps1 版逻辑一致）。
  DART_GEN_DIR="$ROOT/lib/src/rust"
  hashDartBindings() {
    local sum
    if command -v sha256sum >/dev/null 2>&1; then sum="sha256sum"; else sum="shasum -a 256"; fi
    find "$DART_GEN_DIR" -type f -name '*.dart' -print0 2>/dev/null | sort -z | xargs -0 $sum 2>/dev/null
  }
  beforeHash="$(hashDartBindings)"
  codegen="$CARGO_BIN/flutter_rust_bridge_codegen"
  [ -x "$codegen" ] || codegen="$(command -v flutter_rust_bridge_codegen)" || codegen="flutter_rust_bridge_codegen"
  if [ "$LIVE" -eq 1 ]; then
    if ! (cd "$ROOT" && "$codegen" generate \
          --rust-root "$ROOT/rust" --rust-output "$ROOT/rust/src/frb_generated.rs"); then
      log "[rust-hook] Codegen failed"
      exit 1
    fi
  else
    if ! (cd "$ROOT" && "$codegen" generate \
          --rust-root "$ROOT/rust" --rust-output "$ROOT/rust/src/frb_generated.rs" \
          >"$HOOK_LOG" 2>&1); then
      tail -n 20 "$HOOK_LOG" >&2
      log "[rust-hook] Codegen failed"
      exit 1
    fi
  fi
  # codegen 产出与现有绑定内容相同时不重写文件 → mtime 不更新 →
  # 下次仍判定 needCodegen → debug 构建死循环退出码 3。强制刷新
  # mtime 保证与 rust 源的新旧比较必然收敛（与 ps1 版一致）。
  [ -f "$BINDINGS" ] && touch "$BINDINGS"
  # 对比 codegen 前后绑定内容（哈希含文件路径，新增/删除/改名也能检出）。
  afterHash="$(hashDartBindings)"
  bindingsChanged=0
  [ "$beforeHash" != "$afterHash" ] && bindingsChanged=1
fi

if [ "$needSo" -eq 1 ]; then
  log "[rust-hook] Compiling .so..."
  # 按所选 ABI 出产物：-t 全 triple 名（cargo-ndk 原样透传给 cargo，最稳）。
  targetArgs=()
  for abi in "${ABIS[@]}"; do
    case "$abi" in
      arm64-v8a)   targetArgs+=(-t "$ABI_TABLE_arm64") ;;
      armeabi-v7a) targetArgs+=(-t "$ABI_TABLE_v7") ;;
      x86_64)      targetArgs+=(-t "$ABI_TABLE_x64") ;;
    esac
  done
  # Google Play 16 KB page size（targetSdk 35+ 硬性要求）：显式钉死 LOAD 段
  # 16KB 对齐（与 ps1 版一致）；已设置 RUSTFLAGS 时追加而非覆盖。
  alignFlag="-C link-arg=-Wl,-z,max-page-size=16384"
  case "${RUSTFLAGS:-}" in
    *max-page-size*) ;;
    "") export RUSTFLAGS="$alignFlag" ;;
    *)  export RUSTFLAGS="$RUSTFLAGS $alignFlag" ;;
  esac
  if [ "$LIVE" -eq 1 ]; then
    if ! (cd "$ROOT/rust" && cargo ndk "${targetArgs[@]}" build --release); then
      log "[rust-hook] cargo ndk build failed"
      exit 1
    fi
  else
    if ! (cd "$ROOT/rust" && cargo ndk "${targetArgs[@]}" build --release >"$HOOK_LOG" 2>&1); then
      tail -n 30 "$HOOK_LOG" >&2
      log "[rust-hook] cargo ndk build failed"
      exit 1
    fi
  fi
  for abi in "${ABIS[@]}"; do
    triple=""
    case "$abi" in
      arm64-v8a)   triple="$ABI_TABLE_arm64" ;;
      armeabi-v7a) triple="$ABI_TABLE_v7" ;;
      x86_64)      triple="$ABI_TABLE_x64" ;;
    esac
    mkdir -p "$ROOT/android/app/src/main/jniLibs/$abi"
    cp -f "$ROOT/rust/target/$triple/release/libxianyu_core.so" \
          "$ROOT/android/app/src/main/jniLibs/$abi/"
  done
  # 与 ps1 一致：只保留本次所选 ABI 的 libxianyu_core.so，其余（非 core 命名的
  # 杂散 so、未选 ABI 的历史产物）清理——jniLibs 全目录都会进 APK，单架构出包
  # 残留其他架构 .so 会体积爆炸。
  pruneArgs=()
  for abi in "${ABIS[@]}"; do pruneArgs+=(! -path "*/$abi/*"); done
  find "$ROOT/android/app/src/main/jniLibs" -type f -name '*.so' \
       \( ! -name 'libxianyu_core.so' -o "${pruneArgs[@]}" \) \
       -delete 2>/dev/null || true
fi

if [ "$needCodegen" -eq 1 ] && [ "${bindingsChanged:-0}" -eq 1 ]; then
  log "[rust-hook] Rust API bindings regenerated. Please re-run flutter run."
  exit 3
fi
[ "$needCodegen" -eq 1 ] && log "[rust-hook] Bindings byte-identical (Rust logic-only change); continuing."
[ "$needSo" -eq 1 ] && log "[rust-hook] .so updated successfully"
exit 0
