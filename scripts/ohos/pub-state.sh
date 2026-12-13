# pub-state.sh - HarmonyOS/Android dual-SDK dependency state switching
# (macOS port of pub-state.ps1, 驻留态模型) —— 与移动端 scripts/ohos/pub-state.sh 同构。
#
# The project has ONE .dart_tool/package_config.json + .flutter-plugins-dependencies.
# The official SDK (Android) and the Flutter-OH fork (HarmonyOS) generate mutually
# incompatible resolutions — fork packages reference TargetPlatform.ohos, which the
# official SDK cannot compile; conversely the official-state files lack the ohos
# section and hvigor/DevEco crash with 00305010.
#
# 驻留态模型：dependency state stays at "the platform of the last build":
#   · after ohos commands, the ohos state is KEPT (overrides + ohos lock/
#     package_config/plugins) so DevEco's hvigor FlutterTask can compile with the
#     fork state at any time;
#   · before an Android command, if the ohos state is resident, it is auto-restored
#     (restore_android_pub_state) + official pub get re-run.
# 后果：构建 APK 之后 DevEco 会暂时不可用，跑一次任意鸿蒙 flutter 命令即可恢复。
#
# Usage (source this file, then call the functions):
#   source scripts/ohos/pub-state.sh
#   enter_ohos_pub_state <projectRoot> <scriptDir>
#   exit_ohos_pub_state <projectRoot> [keep]     # keep = 驻留 (default in build flow)
#   restore_android_pub_state <projectRoot>      # self-heal before Android commands
#
# Manual recovery after an abnormal exit:
#   source scripts/ohos/pub-state.sh; restore_android_pub_state .

# enter the ohos dependency state (mutex + overrides + lock snapshot + forced re-resolution)
enter_ohos_pub_state() {
    local Root="$1" ScriptDir="$2"
    # 互斥标记：鸿蒙依赖态是全工程唯一的（lock/overrides/package_config/
    # plugins 文件共享），鸿蒙构建进行中若并发跑官方安卓构建，官方 flutter
    # 会读到中间态重写 .flutter-plugins-dependencies → hvigor 00305010。
    # 标记含 PID+时间，进程已死则自动清陈旧。
    local Mutex="$Root/build/ohos/.pub-state-active"
    if [ -f "$Mutex" ]; then
        local ownerPid
        ownerPid=$(head -1 "$Mutex" 2>/dev/null | tr -dc '0-9')
        if [ -n "$ownerPid" ] && kill -0 "$ownerPid" 2>/dev/null; then
            echo "[ohos-pub] 鸿蒙依赖态被 PID $ownerPid 占用（另一场 ohos 构建进行中）。请等它结束后再试，切勿并发跑安卓构建。" >&2
            return 1
        fi
        echo '[ohos-pub] 清理陈旧互斥标记（属主进程已退出）'
    fi
    mkdir -p "$(dirname "$Mutex")"
    printf '%s\n%s\n' "$$" "$(date +%Y-%m-%dT%H:%M:%S)" > "$Mutex"
    # 驻留态标记：enter 置 ohos（exit keep 保持，restore 置回 android）
    mkdir -p "$Root/build/ohos"
    printf 'ohos\n' > "$Root/build/ohos/.pub-state-current"
    # 必须在写入 overrides 之前判定当前态：overrides 存在即已在 ohos 态
    # （中断后重复进入），此刻的 lock 是 ohos 解析，绝不能当 android 备份
    local alreadyOhos=0
    [ -f "$Root/pubspec_overrides.yaml" ] && alreadyOhos=1
    # overrides：模板是唯一事实源，每次强制重写（防模板新增条目后旧文件滞留、
    # 依赖静默停在旧 fork 上）
    cp -f "$ScriptDir/pubspec-ohos-overrides.yaml" "$Root/pubspec_overrides.yaml"
    # lock 备份：android 干净态进入时无条件刷新快照（build/ 已 gitignore）。
    # 旧逻辑只在首次进入时快照、备份永不更新，android 侧依赖演化后（加包/
    # 升级）退出还原会用陈旧快照把 pubspec.lock 打回旧版（实测踩坑：备份缺
    # 后加的 encrypt/asn1lib 等条目）。刷新后备份新鲜度恒等于「最近一次
    # android→ohos 切换瞬间」；ohos 态重复进入（中断恢复）不覆盖备份。
    local backup="$Root/build/ohos/pubspec.lock.android" lock="$Root/pubspec.lock"
    if [ "$alreadyOhos" = "0" ]; then
        if [ -f "$lock" ]; then
            mkdir -p "$(dirname "$backup")"
            cp -f "$lock" "$backup"
            echo '[ohos-pub] pubspec.lock snapshot refreshed (android state)'
        fi
    elif [ -f "$backup" ]; then
        cp -f "$backup" "$lock"
    fi
    # 强制 fork 重新 pub get：android 快照的 package_config 会让 fork 的依赖新鲜
    # 度检查误判"无需解析"→ .flutter-plugins-dependencies 停留在官方格式（无
    # ohos 段），hvigor 插件读之即崩（00305010）。删掉两者强制重生成完整 ohos 态，
    # 代价是每次 ohos 命令多一次 pub get（热缓存 ~10s）。
    rm -f "$Root/.dart_tool/package_config.json" "$Root/.flutter-plugins-dependencies"
    echo '[ohos-pub] entered ohos dependency state (overrides + forced re-resolution)'
}

# exit the ohos state. keep=1 (驻留态模型默认): release the mutex only, all
# ohos artifacts stay for DevEco/hvigor. keep=0 (legacy/手动): fully restore
# the android state.
exit_ohos_pub_state() {
    local Root="$1" keep="${2:-1}"
    rm -f "$Root/build/ohos/.pub-state-active"
    if [ "$keep" = "1" ]; then
        echo '[ohos-pub] released mutex; ohos dependency state kept for DevEco/hvigor'
        return 0
    fi
    local backup="$Root/build/ohos/pubspec.lock.android" lock="$Root/pubspec.lock"
    if [ -f "$backup" ]; then
        cp -f "$backup" "$lock"
    else
        echo '[ohos-pub] android lock 快照缺失（build 目录被清理过），lock 维持现状'
    fi
    # package_config 同样要还原：它直接决定 kernel 快照编译哪个源。若只还原
    # lock，残留的 ohos package_config 指向 git fork 源，且 flutter 的依赖新鲜
    # 度检查不会触发重新 pub get，Android 构建会继续用 fork 源码编译报
    # TargetPlatform.ohos 错。无快照时删除之，强制下次 pub get。
    local pcBackup="$Root/build/ohos/package_config.android.json" pc="$Root/.dart_tool/package_config.json"
    if [ -f "$pcBackup" ]; then
        cp -f "$pcBackup" "$pc"
    elif [ -f "$pc" ]; then
        rm -f "$pc"
        echo '[ohos-pub] package_config removed (will re-run pub get on next flutter command)'
    fi
    rm -f "$Root/pubspec_overrides.yaml"
    # build/ 可能被清理脚本整体删除：写状态标记前先确保目录存在
    mkdir -p "$Root/build/ohos"
    printf 'android\n' > "$Root/build/ohos/.pub-state-current"
    echo '[ohos-pub] restored android dependency state (lock restored, overrides removed)'
}

# self-heal before an Android command: resident ohos state (or stale leftovers)
# → restore the android state. Returns 0 if a restore happened (caller must
# re-run official pub get), 1 if already clean.
restore_android_pub_state() {
    local Root="$1"
    local stateFile="$Root/build/ohos/.pub-state-current" overrides="$Root/pubspec_overrides.yaml"
    local state=""
    [ -f "$stateFile" ] && state=$(tr -d '[:space:]' < "$stateFile")
    if [ "$state" != "ohos" ] && [ ! -f "$overrides" ]; then return 1; fi
    # 陈旧互斥标记（属主进程已死）顺手清掉；活进程仍在占用则拒绝还原
    local mutex="$Root/build/ohos/.pub-state-active"
    if [ -f "$mutex" ]; then
        local ownerPid
        ownerPid=$(head -1 "$mutex" 2>/dev/null | tr -dc '0-9')
        if [ -n "$ownerPid" ] && kill -0 "$ownerPid" 2>/dev/null; then
            echo "[ohos-pub] 鸿蒙依赖态被 PID $ownerPid 占用（另一场 ohos 构建进行中），无法还原 android 态。" >&2
            return 2
        fi
        rm -f "$mutex"
    fi
    exit_ohos_pub_state "$Root" 0
    return 0
}
