#!/bin/bash
# build-ohos.sh - HarmonyOS build entry for XianYu-Music-Watch: toolchain -> ohos HAP.
# (macOS port of build-ohos.ps1 — in-place build; the legacy Windows mirror mode
#  is intentionally not ported: it existed for path-with-spaces workarounds.)
# Watch edition. Differences vs mobile build-ohos.sh:
#   - no version.ts sync step (single version source = pubspec.yaml)
#   - project name xianyu_watch, archive 腕上弦予v<ver>-Watch-<arch>.hap
#     （与安卓 Watch 归档名对齐）
#   - no PoC signing-profile fallback (watch bundle com.xianyumusic.watch.next has
#     its own AGC materials, configured in ohos/build-profile.json5)
#   - signingConfigs auto-encrypt plain passwords via ohos-sign-password.mjs
#   - release build injects --obfuscate --split-debug-info; symbols archived to
#     releases/symbols/<ver>/ohos for flutter symbolize
#
# Usage:
#   ./scripts/ohos/build-ohos.sh                    # build RELEASE HAP (archives to releases/ohos)
#   ./scripts/ohos/build-ohos.sh --run              # flutter run (foreground; daily testing)
#   ./scripts/ohos/build-ohos.sh --run -d 127.0.0.1:5555
#   ./scripts/ohos/build-ohos.sh --skip-rust        # reuse existing .so
#   ./scripts/ohos/build-ohos.sh --codegen          # force FRB regeneration
#   ./scripts/ohos/build-ohos.sh --app-pack         # HAP + signed .app for AppGallery (needs signing)
#
# Extra args after the flags are passed through to flutter verbatim
# (e.g. --release/--profile/--debug, --dart-define=...).

set -uo pipefail

Run=0; SkipRust=0; Codegen=0; AppPack=0; Abi=""; Device=""
FlutterArgs=()
while [ $# -gt 0 ]; do
    case "$1" in
        --run) Run=1; shift;;
        --skip-rust) SkipRust=1; shift;;
        --codegen) Codegen=1; shift;;
        --app-pack) AppPack=1; shift;;
        --abi) Abi="$2"; shift 2;;
        --device) Device="$2"; shift 2;;
        -d) Device="$2"; FlutterArgs+=("-d" "$2"); shift 2;;
        --*) FlutterArgs+=("$1"); shift;;
        *) FlutterArgs+=("$1"); shift;;
    esac
done

ScriptDir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ProjectRoot="$(cd "$ScriptDir/../.." && pwd)"
export XYM_PROJECT_ROOT="$ProjectRoot"
MirrorDir="${XIANYU_OHOS_MIRROR:-$ProjectRoot}"   # kept for build-rust-ohos.sh parity; == ProjectRoot here

# ---- 1. session -> Flutter-OH toolchain ----
# shellcheck source=env-ohos.sh
source "$ScriptDir/env-ohos.sh" || exit 1

source "$ScriptDir/pub-state.sh"

# 驻留态模型：无论成败，仅释放互斥标记，依赖态驻留 ohos（DevEco/hvigor 的
# FlutterTask 需要 fork 态 package_config 才能编译）；切回 android 由下一次
# 安卓命令的 restore_android_pub_state 自愈（见 pub-state.sh 头注释）
cleanup() { exit_ohos_pub_state "$ProjectRoot" 1 >/dev/null 2>&1 || true; }
trap cleanup EXIT INT

# ---- 2. FRB codegen (optional) ----
if [ "$Codegen" = "1" ]; then
    echo "[ohos] FRB codegen ..."
    export PATH="$HOME/.cargo/bin:$PATH"
    codegenExe="$HOME/.cargo/bin/flutter_rust_bridge_codegen"
    command -v flutter_rust_bridge_codegen >/dev/null && codegenExe="flutter_rust_bridge_codegen"
    # libclang for rquickjs-sys bindgen: SDK llvm first, local LLVM fallback
    if [ -f "$DEVECO_SDK_HOME/default/openharmony/native/llvm/lib/libclang.dylib" ]; then
        export LIBCLANG_PATH="$DEVECO_SDK_HOME/default/openharmony/native/llvm/lib"
    elif [ -f "/opt/homebrew/opt/llvm/lib/libclang.dylib" ]; then
        export LIBCLANG_PATH="/opt/homebrew/opt/llvm/lib"
    fi
    (cd "$ProjectRoot" && "$codegenExe" generate \
        --rust-root "$ProjectRoot/rust" \
        --rust-output "$ProjectRoot/rust/src/frb_generated.rs") || { echo "FRB codegen failed" >&2; exit 1; }
fi

# ---- 3. ohos dependency state (overrides + lock) -> pub get ----
# 进入 fork 解析态（写 overrides + 从 android 快照恢复 lock），整个构建期持有，
# 结束（含失败）由 EXIT trap 释放互斥并驻留 ohos 态（见 pub-state.sh 头注释）。
enter_ohos_pub_state "$ProjectRoot" "$ScriptDir" || exit 1

cd "$ProjectRoot" || exit 1
echo '[ohos] pubspec_overrides.yaml synced from template'

# create/repair the ohos template: trigger on the entry module profile
# (a bare ohos/ existence check is not enough - partial trees from an
# interrupted bootstrap would skip create and leave the template broken)
if [ ! -f "$ProjectRoot/ohos/entry/build-profile.json5" ]; then
    echo '[ohos] flutter create --platforms ohos (first run) ...'
    flutter create --platforms ohos --project-name xianyu_watch . || { echo "flutter create failed" >&2; exit 1; }
fi

# bundle name: NO rewrite - ohos/AppScope/app.json5 is the single source
# of truth (com.xianyumusic.watch.next, set once after the first flutter create;
# must match the AGC app registration before signing/upload).

# build-profile.json5 is REWRITTEN canonically every run (signingConfigs
# preserved) - immune to stale-buffer writebacks. useNormalizedOHMUrl:true
# matches the mobile project (fork HAR ecosystem expects normalized OHM).
# compatibleSdkVersion "5.1.0(18)": same as mobile; wearable devices on
# older HarmonyOS 5.x may need lowering - revisit after first device test.
# signingConfigs source, in order of preference:
# 1. main project ohos/build-profile.json5 (DevEco "Automatically generate
#    signature" run on the watch project - material is machine-wide in
#    ~/.ohos/config, bound to the AGC-registered watch bundle name).
# 2. the mirror's existing signingConfigs (legacy mirror mode; same file in-place).
# 3. none -> UNSIGNED build (canonical profile omits "signingConfig").
# PLAIN signing passwords are auto-encrypted to DevEco hex via node
# ohos-sign-password.mjs (hvigor ALWAYS reads them as AES-GCM encrypted hex
# blobs keyed by <storeFile parent>/material); already-encrypted blobs pass
# through untouched.
pyOut=$(python3 - "$ProjectRoot/ohos/build-profile.json5" "$ScriptDir/ohos-sign-password.mjs" <<'PYEOF'
import json, os, re, subprocess, sys

p, mjs = sys.argv[1], sys.argv[2]

def encrypt_password(store_file, password):
    # already-encrypted blobs are long & pure hex -> leave untouched
    if re.fullmatch(r'[0-9a-fA-F]+', password) and len(password) >= 64 and len(password) % 2 == 0:
        return password
    if not password:
        return password
    material_dir = os.path.dirname(store_file)
    try:
        out = subprocess.run(['node', mjs, material_dir, password],
                             capture_output=True, text=True)
    except FileNotFoundError:
        raise SystemExit('node not found - required to encrypt the signing password')
    m = re.search(r'encryptedHex:\s*([0-9a-fA-F]+)', out.stdout)
    if out.returncode != 0 or not m:
        raise SystemExit(f'signing password encryption failed (storeFile={store_file}): '
                         f'{(out.stdout + out.stderr).strip()}')
    return m.group(1)

sign = '[]'
if os.path.isfile(p):
    content = open(p, encoding='utf-8').read()
    m = re.search(r'"signingConfigs"\s*:\s*(\[[^\]]*\])', content)
    if m:
        sign = m.group(1).strip()
        print('[ohos] signingConfigs imported from existing build-profile')

has_signing = sign not in ('[]', '')
if has_signing:
    try:
        arr = json.loads(sign)
    except Exception:
        arr = None
    if isinstance(arr, list):
        for cfg in arr:
            m = cfg.get('material') if isinstance(cfg, dict) else None
            if not m or not m.get('storeFile'):
                continue
            for f in ('storePassword', 'keyPassword'):
                if f in m:
                    m[f] = encrypt_password(m['storeFile'], m[f])
        sign = json.dumps(arr, ensure_ascii=False, separators=(',', ':'))

canonical = """// 签名材料（证书/profile/p12 与加密密码）仅存本机 ~/.ohos/config，不入库。
// 本地恢复：node scripts/ohos/ohos-sign-password.mjs <ohos配置目录> <password>
// 生成 encryptedHex 后按 DevEco signingConfigs 结构回填本文件（本地副本）。
{
  "app": {
    "signingConfigs": SIGNING,
    "products": [
      {
        "name": "default",
        "signingConfig": "default",
        "compatibleSdkVersion": "5.1.0(18)",
        "runtimeOS": "HarmonyOS",
        "buildOption": {
          "strictMode": {
            "useNormalizedOHMUrl": true
          }
        }
      }
    ],
    "buildModeSet": [
      {
        "name": "debug"
      },
      {
        "name": "profile"
      },
      {
        "name": "release"
      }
    ]
  },
  "modules": [
    {
      "name": "entry",
      "srcPath": "./entry",
      "targets": [
        {
          "name": "default",
          "applyToProducts": [
            "default"
          ]
        }
      ]
    }
  ]
}
""".replace('SIGNING', sign)
if not has_signing:
    # no materials -> drop the product-level signingConfig reference so
    # hvigor produces an unsigned HAP instead of failing on a missing
    # named signing config
    canonical = canonical.replace('        "signingConfig": "default",\n', '')

existing = open(p, encoding='utf-8').read() if os.path.isfile(p) else ''
if existing.strip() != canonical.strip():
    open(p, 'w', encoding='utf-8').write(canonical)
    state = 'imported' if has_signing else 'NONE - unsigned build'
    print(f'[ohos] build-profile.json5 canonicalized (signingConfigs: {state})')
print(f'SIGNING_PRESENT={1 if has_signing else 0}')
PYEOF
)
pyStatus=$?
printf '%s\n' "$pyOut"
[ "$pyStatus" -ne 0 ] && { echo "build-profile canonicalization failed" >&2; exit 1; }
hasSigningInProfile=$(printf '%s\n' "$pyOut" | sed -n 's/^SIGNING_PRESENT=//p' | head -1)

echo '[ohos] flutter pub get ...'
flutter pub get || { echo "pub get failed" >&2; exit 1; }

# NOTE: no manual `ohpm install` here - outside hvigor it only PRUNES the
# materialized oh_modules without reinstalling (which would discard the
# applied embedding patch and force a wasted first attempt every build).
# oh_modules is materialized by hvigor during `flutter build hap`; if the
# embedding package is (re)installed unpatched, attempt 1 fails and the
# retry below patches + rebuilds. Steady state passes attempt 1 directly.
"$ScriptDir/patch-embedding.sh" "$ProjectRoot"
"$ScriptDir/manifest-ohos.sh" "$ProjectRoot"

# ---- 4. rust .so (arm64; artifact -> ohos/entry/libs) ----
if [ "$SkipRust" = "0" ]; then
    "$ScriptDir/build-rust-ohos.sh" || { echo "rust build failed" >&2; exit 1; }
fi

# ---- 5. target ABI ----
# explicit --abi wins; otherwise probe the connected device's ABI list
# (wearable emulator = x86_64, watches = arm64). Falls back to arm64.
hdcBin="$DEVECO_SDK_HOME/default/openharmony/toolchains/hdc"
targetAbi="$Abi"
if [ -z "$targetAbi" ]; then
    abilist=""
    [ -f "$hdcBin" ] && abilist=$("$hdcBin" shell param get const.product.cpu.abilist 2>/dev/null | head -1)
    case "$abilist" in
        *x86_64*) targetAbi='x64';;
        *) targetAbi='arm64';;
    esac
    echo "[ohos] target ABI (auto-detected): $targetAbi"
else
    echo "[ohos] target ABI (explicit): $targetAbi"
fi

# ---- 6. build / run ----
runArgs=(run)
[ -n "$Device" ] && runArgs+=(-d "$Device")
[ ${#FlutterArgs[@]} -gt 0 ] && runArgs+=("${FlutterArgs[@]}")

buildArgs=(build hap)
hasModeFlag=0
isReleaseBuild=1
for a in "${FlutterArgs[@]:-}"; do
    case "$a" in
        --release|--profile|--debug) hasModeFlag=1;;
    esac
    case "$a" in --debug|--profile) isReleaseBuild=0;; esac
done
[ "$hasModeFlag" = "0" ] && buildArgs+=(--release)
# Dart AOT 混淆（release 专用；与安卓 gradle 侧 extra-gen-snapshot-options 同款）：
# 符号抽到 build/ohos/symbols，归档阶段收进 releases/symbols，libapp.so 瘦身约 1.3MB
if [ "$isReleaseBuild" = "1" ]; then
    hasObfuscate=0
    for a in "${FlutterArgs[@]:-}"; do case "$a" in --obfuscate) hasObfuscate=1;; esac; done
    [ "$hasObfuscate" = "0" ] && buildArgs+=(--obfuscate --split-debug-info "$ProjectRoot/build/ohos/symbols")
fi
if [ "$targetAbi" = "x64" ]; then buildArgs+=(--target-platform ohos-x64)
else buildArgs+=(--target-platform ohos-arm64); fi
[ ${#FlutterArgs[@]} -gt 0 ] && buildArgs+=("${FlutterArgs[@]}")

if [ "$Run" = "1" ]; then
    echo "[ohos] flutter ${runArgs[*]}"
    if ! flutter "${runArgs[@]}"; then
        # Same two-stage logic as build-hap below: ohpm re-materialization
        # swaps the embedding package to an unpatched instance, which fails
        # attempt 1. Patch (now-materialized) oh_modules and retry once.
        echo '[ohos] flutter run attempt 1 failed - patch embedding and retry ...'
        "$ScriptDir/patch-embedding.sh" "$ProjectRoot"
        flutter "${runArgs[@]}" || { echo "flutter run failed" >&2; exit 1; }
    fi
else
    echo "[ohos] flutter ${buildArgs[*]} ..."
    if ! flutter "${buildArgs[@]}"; then
        # First build on a fresh ohos/ fails by design: the embedding HAR
        # and plugin deps are only materialized DURING the build (ohpm
        # install runs inside hvigor, after the FlutterTask writes entry's
        # oh-package.json5), so the pre-build patch had no package to hit.
        # oh_modules is materialized now - patch and retry once.
        echo '[ohos] attempt 1 failed - patch embedding (now materialized) and retry ...'
        "$ScriptDir/patch-embedding.sh" "$ProjectRoot"
        flutter "${buildArgs[@]}" || { echo "build hap failed" >&2; exit 1; }
    fi

    find "$ProjectRoot/build" -name '*.hap' -type f 2>/dev/null | while read -r h; do
        echo "  HAP: $h  ($(du -m "$h" | cut -f1) MB)"
    done

    # ---- archive to releases/ohos ----
    # Naming: 腕上弦予v<version>-Watch-<arch>.hap（与安卓 Watch 归档名、表上
    # 应用名一致），version verbatim from pubspec.yaml (single version source;
    # build number never in filenames, matching the Android/三端 naming
    # convention). Explicit --debug builds are NOT archived.
    # 与 flutter build hap 的默认一致：未显式指定 mode 时是 release
    # （buildArgs 自动补 --release），assembleApp 必须用同一 mode，
    # 否则 debug 模式产物（kernel_blob + 双 ABI 引擎）会混进 .app。
    buildMode='release'
    for a in "${FlutterArgs[@]:-}"; do
        case "$a" in
            --release) buildMode='release';;
            --profile) buildMode='profile';;
            --debug) buildMode='debug';;
        esac
    done
    appVersion='0.0.0'
    verLine=$(grep -m1 -E '^version:[[:space:]]*[0-9]' "$ProjectRoot/pubspec.yaml" 2>/dev/null || true)
    [ -n "$verLine" ] && appVersion=$(printf '%s' "$verLine" | sed -E 's/^version:[[:space:]]*([0-9][^[:space:]+]*).*/\1/')
    relDir="$ProjectRoot/releases/ohos"
    case "$targetAbi" in
        x64) archSuffix='x86';;
        *) archSuffix='arm64';;
    esac
    # hvigor FlutterTask 的目标平台：缺省（不传 TARGET_PLATFORM）会编译全部
    # ohos 目标并在 entry/libs 重新物化 x86_64，.app 体积翻倍（29.8MB vs
    # 18.1MB，2026-09-25 实测）——assembleApp 必须显式传
    case "$targetAbi" in
        x64) tpHvigor='ohos-x64';;
        *) tpHvigor='ohos-arm64';;
    esac
    if [ "$buildMode" != "debug" ]; then
        mkdir -p "$relDir"
        find "$ProjectRoot/build" -name '*.hap' -type f 2>/dev/null | while read -r h; do
            dst="$relDir/腕上弦予v${appVersion}-Watch-${archSuffix}.hap"
            cp -f "$h" "$dst"
            echo "  archived: $dst"
        done
        # 混淆符号归档（--split-debug-info 产物 → releases/symbols/<版本>/ohos/，
        # 供 flutter symbolize 还原混淆堆栈；hap 在 app 前必构建，此处收一次两路通用）
        symSrc="$ProjectRoot/build/ohos/symbols"
        if [ -d "$symSrc" ] && [ -n "$(ls -A "$symSrc" 2>/dev/null)" ]; then
            dstSym="$ProjectRoot/releases/symbols/${appVersion}/ohos"
            mkdir -p "$dstSym"
            cp -f "$symSrc"/* "$dstSym"/
            echo "  archived symbols: $dstSym"
        fi
    fi
    if [ "$AppPack" = "1" ]; then
        if [ "$hasSigningInProfile" != "1" ]; then
            echo 'AppPack requires signing materials in ohos/build-profile.json5 (DevEco auto-sign once first)' >&2
            exit 1
        fi
        # assembleApp is a project-level hvigor task (no --mode module).
        (cd "$ProjectRoot/ohos" || exit 1
        HVIGORW="./hvigorw"
        [ -x "$HVIGORW" ] || HVIGORW="hvigorw"
        echo "[ohos] $HVIGORW assembleApp (buildMode=$buildMode, TARGET_PLATFORM=$tpHvigor) ..."
        if ! "$HVIGORW" assembleApp -p product=default -p buildMode="$buildMode" -p TARGET_PLATFORM="$tpHvigor"; then
            # hvigor 每次启动的 ohpm install 会重物化 @ohos/flutter_ohos 实例冲掉
            # patch-embedding 补丁，ArkTS 编译报 AutoFill/CompetitionStrategy 缺失
            # - 与 hap 构建同款两段式：patch 后重试一次。
            echo '[ohos] assembleApp attempt 1 failed - patch embedding and retry ...'
            "$ScriptDir/patch-embedding.sh" "$ProjectRoot"
            "$HVIGORW" assembleApp -p product=default -p buildMode="$buildMode" -p TARGET_PLATFORM="$tpHvigor" || {
                echo "assembleApp failed" >&2; exit 1; }
        fi
        find "$ProjectRoot/ohos/build/outputs" -name '*signed.app' -type f 2>/dev/null | while read -r a; do
            echo "  APP: $a  ($(du -m "$a" | cut -f1) MB)"
            # '*signed.app' 通配符会连 -unsigned.app 一起匹配
            # （unsigned 以 signed.app 结尾），必须排除，归档只留签名版
            if [ "$buildMode" != "debug" ] && [[ "$a" != *unsigned* ]]; then
                dst="$relDir/腕上弦予v${appVersion}-Watch.app"
                cp -f "$a" "$dst"
                echo "  archived: $dst"
            fi
        done)
    fi
fi

echo ""
echo "== ohos build done =="
