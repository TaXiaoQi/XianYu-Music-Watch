@echo off
setlocal EnableExtensions
title XianYu Music Watch - Cache Clean

echo ============================================
echo   XianYu Music Watch - Cache Clean
echo ============================================
echo.

:: Set PATH (Cargo)
set "PATH=%USERPROFILE%\.cargo\bin;%PATH%"
set "ROOT=%~dp0"

:: [1/7] Clean Flutter build output (build)
:: build\ohos 里存着鸿蒙/安卓依赖态快照（pubspec.lock.android 等），
:: 删掉会迫使下次安卓构建全量重新解析依赖（pub 直连巨慢），先暂存再还原
set "OHOS_STATE_DIR=%ROOT%build\ohos"
set "OHOS_STASH=%TEMP%\xy_watch_ohos_state"
if exist "%OHOS_STATE_DIR%\pubspec.lock.android" (
    echo [1/7] Stashing ohos pub-state snapshots...
    if not exist "%OHOS_STASH%" mkdir "%OHOS_STASH%" 2>nul
    copy /y "%OHOS_STATE_DIR%\pubspec.lock.android" "%OHOS_STASH%\" >nul
    copy /y "%OHOS_STATE_DIR%\package_config.android.json" "%OHOS_STASH%\" >nul 2>nul
    copy /y "%OHOS_STATE_DIR%\.pub-state-current" "%OHOS_STASH%\" >nul 2>nul
)
if exist "%ROOT%build" (
    echo [1/7] Cleaning Flutter build output...
    rmdir /s /q "%ROOT%build"
) else (
    echo [1/7] No build folder, skip
)
if exist "%OHOS_STASH%\pubspec.lock.android" (
    if not exist "%OHOS_STATE_DIR%" mkdir "%OHOS_STATE_DIR%" 2>nul
    copy /y "%OHOS_STASH%\*" "%OHOS_STATE_DIR%\" >nul
    rmdir /s /q "%OHOS_STASH%"
    echo [1/7] ohos pub-state snapshots restored
)
echo.

:: [2/7] Clean Dart & IDE caches (.dart_tool, plugin manifest, IDE metadata)
set "DART_CLEANED=0"
if exist "%ROOT%.dart_tool" (
    echo [2/7] Cleaning Dart tool cache...
    rmdir /s /q "%ROOT%.dart_tool"
    set "DART_CLEANED=1"
)
if exist "%ROOT%.flutter-plugins-dependencies" (
    echo [2/7] Removing Flutter plugin manifest...
    del /f /q "%ROOT%.flutter-plugins-dependencies"
    set "DART_CLEANED=1"
)
if exist "%ROOT%third_party\wearable_rotary\.dart_tool" (
    echo [2/7] Cleaning wearable_rotary Dart tool cache...
    rmdir /s /q "%ROOT%third_party\wearable_rotary\.dart_tool"
    set "DART_CLEANED=1"
)
if exist "%ROOT%.idea" (
    echo [2/7] Cleaning root IDE metadata...
    rmdir /s /q "%ROOT%.idea"
    set "DART_CLEANED=1"
)
if exist "%ROOT%ohos\.idea" (
    echo [2/7] Cleaning ohos IDE metadata...
    rmdir /s /q "%ROOT%ohos\.idea"
    set "DART_CLEANED=1"
)
if exist "%ROOT%android\xianyu_watch_android.iml" (
    echo [2/7] Removing Android Studio module file...
    del /f /q "%ROOT%android\xianyu_watch_android.iml"
    set "DART_CLEANED=1"
)
if "%DART_CLEANED%"=="0" echo [2/7] No Dart caches, skip
echo.

:: [3/7] Clean Rust build caches (rust\target, rust\core\target, xy-plugin-host\target)
set "RUST_CLEANED=0"
if exist "%ROOT%rust\target" (
    echo [3/7] Cleaning Rust shell build cache...
    pushd "%ROOT%rust"
    cargo clean
    popd
    if exist "%ROOT%rust\target" rmdir /s /q "%ROOT%rust\target"
    set "RUST_CLEANED=1"
)
if exist "%ROOT%rust\core\target" (
    echo [3/7] Cleaning Rust Core build cache...
    pushd "%ROOT%rust\core"
    cargo clean
    popd
    if exist "%ROOT%rust\core\target" rmdir /s /q "%ROOT%rust\core\target"
    set "RUST_CLEANED=1"
)
if exist "%ROOT%rust\core\xy-plugin-host\target" (
    echo [3/7] Cleaning Rust plugin host build cache...
    rmdir /s /q "%ROOT%rust\core\xy-plugin-host\target"
    set "RUST_CLEANED=1"
)
if "%RUST_CLEANED%"=="0" echo [3/7] No Rust build caches, skip
echo.

:: [4/7] Clean Android / Gradle caches
set "ANDROID_CLEANED=0"
for %%D in (
    "%ROOT%android\.gradle"
    "%ROOT%android\.kotlin"
    "%ROOT%android\build"
    "%ROOT%android\app\build"
) do (
    if exist %%D (
        echo [4/7] Cleaning Android build cache: %%~D
        rmdir /s /q %%D
        set "ANDROID_CLEANED=1"
    )
)
if exist "%ROOT%android\app\src\main\java\io\flutter\plugins\GeneratedPluginRegistrant.java" (
    echo [4/7] Removing generated Flutter plugin registrant...
    del /f /q "%ROOT%android\app\src\main\java\io\flutter\plugins\GeneratedPluginRegistrant.java"
    set "ANDROID_CLEANED=1"
)
if "%ANDROID_CLEANED%"=="0" echo [4/7] No Android caches, skip
echo.

:: [5/7] Clean HarmonyOS build intermediates (build outputs + in-place artifacts)
:: AppScope/hvigor 配置与源码保留，只删构建中间产物（自动重建）
set "OHOS_CLEANED=0"
for %%D in (
    "%ROOT%ohos\build"
    "%ROOT%ohos\entry\build"
    "%ROOT%ohos\.hvigor"
    "%ROOT%ohos\entry\libs"
    "%ROOT%ohos\entry\src\main\resources\rawfile"
    "%ROOT%ohos\entry\src\main\ets\plugins"
) do (
    if exist %%D (
        echo [5/7] Cleaning HarmonyOS intermediates: %%~D
        rmdir /s /q %%D
        set "OHOS_CLEANED=1"
    )
)
if "%OHOS_CLEANED%"=="0" echo [5/7] No HarmonyOS intermediates, skip
echo.

:: [6/7] Clean HarmonyOS materialized dependencies (re-installed by hvigor)
set "OHPM_CLEANED=0"
for %%D in (
    "%ROOT%ohos\oh_modules"
    "%ROOT%ohos\entry\oh_modules"
    "%ROOT%ohos\node_modules"
) do (
    if exist %%D (
        echo [6/7] Cleaning HarmonyOS dependencies: %%~D
        rmdir /s /q %%D
        set "OHPM_CLEANED=1"
    )
)
if "%OHPM_CLEANED%"=="0" echo [6/7] No HarmonyOS dependencies, skip
echo.

:: [7/7] Clean third-party plugin build caches
set "THIRD_PARTY_CLEANED=0"
for %%D in (
    "%ROOT%third_party\flutter_secure_storage_ohos\ohos\build"
    "%ROOT%third_party\flutter_secure_storage_ohos\ohos\oh_modules"
) do (
    if exist %%D (
        echo [7/7] Cleaning third-party build cache: %%~D
        rmdir /s /q %%D
        set "THIRD_PARTY_CLEANED=1"
    )
)
if "%THIRD_PARTY_CLEANED%"=="0" echo [7/7] No third-party caches, skip
echo.

echo ============================================
echo   Cache cleaned! Run to rebuild:
echo     Android : "flutter build apk --v7" (32-bit CN watches) or "--v8"
echo     HarmonyOS: "flutter build hap" (use .tools\flutter-ohos-344)
echo   (Rust is compiled automatically via scripts\gradle-rust-hook.ps1)
echo ============================================
echo.
endlocal
pause
