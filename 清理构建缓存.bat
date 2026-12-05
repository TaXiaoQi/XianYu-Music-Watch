@echo off
setlocal
title XianYu Music Watch - Cache Clean

echo ============================================
echo   XianYu Music Watch - Cache Clean
echo ============================================
echo.

:: Set PATH (Cargo)
set "PATH=%USERPROFILE%\.cargo\bin;%PATH%"

:: [1/5] Clean Flutter build output (build)
:: build\ohos 閲屽瓨鐫€楦胯挋/瀹夊崜渚濊禆鎬佸揩鐓э紙pubspec.lock.android 绛夛級锛?
:: 鍒犳帀浼氳揩浣夸笅娆″畨鍗撴瀯寤哄叏閲忛噸鏂拌В鏋愪緷璧栵紙pub 鐩磋繛宸ㄦ參锛夛紝鍏堟殏瀛樺啀杩樺師
set "OHOS_STATE_DIR=%~dp0build\ohos"
set "OHOS_STASH=%TEMP%\xy_watch_ohos_state"
if exist "%OHOS_STATE_DIR%\pubspec.lock.android" (
    echo [1/5] Stashing ohos pub-state snapshots...
    mkdir "%OHOS_STASH%" 2>nul
    copy /y "%OHOS_STATE_DIR%\pubspec.lock.android" "%OHOS_STASH%\" >nul
    copy /y "%OHOS_STATE_DIR%\package_config.android.json" "%OHOS_STASH%\" >nul 2>nul
    copy /y "%OHOS_STATE_DIR%\.pub-state-current" "%OHOS_STASH%\" >nul 2>nul
)
if exist "%~dp0build" (
    echo [1/5] Cleaning Flutter build output...
    rmdir /s /q "%~dp0build"
) else (
    echo [1/5] No build folder, skip
)
if exist "%OHOS_STASH%\pubspec.lock.android" (
    mkdir "%OHOS_STATE_DIR%" 2>nul
    copy /y "%OHOS_STASH%\*" "%OHOS_STATE_DIR%\" >nul
    rmdir /s /q "%OHOS_STASH%"
    echo [1/5] ohos pub-state snapshots restored
)
echo.

:: [2/5] Clean Dart tool cache (.dart_tool)
if exist "%~dp0.dart_tool" (
    echo [2/5] Cleaning Dart tool cache...
    rmdir /s /q "%~dp0.dart_tool"
) else (
    echo [2/5] No .dart_tool cache, skip
)
echo.

:: [3/5] Clean Rust build cache (rust\target)
if exist "%~dp0rust\target" (
    echo [3/5] Cleaning Rust build cache...
    cd /d "%~dp0rust"
    cargo clean
    cd /d "%~dp0"
) else (
    echo [3/5] No rust\target, skip
)
echo.

:: [4/5] Clean Gradle cache (android\.gradle)
if exist "%~dp0android\.gradle" (
    echo [4/5] Cleaning Gradle cache...
    rmdir /s /q "%~dp0android\.gradle"
) else (
    echo [4/5] No android\.gradle cache, skip
)
echo.

:: [5/5] Clean HarmonyOS build intermediates (ohos\build, ohos\entry\build, ohos\.hvigor)
:: AppScope/hvigor 配置与源码保留，只删构建中间产物（自动重建）
set "OHOS_CLEANED=0"
for %%D in ("%~dp0ohos\build" "%~dp0ohos\entry\build" "%~dp0ohos\.hvigor") do (
    if exist %%D (
        echo [5/5] Cleaning HarmonyOS intermediates: %%~D
        rmdir /s /q %%D
        set "OHOS_CLEANED=1"
    )
)
if "%OHOS_CLEANED%"=="0" echo [5/5] No ohos intermediates, skip
echo.

echo ============================================
echo   Cache cleaned! Run to rebuild:
echo     Android : "flutter build apk --v7" (32-bit CN watches) or "--v8"
echo     HarmonyOS: "flutter build hap" (use .tools\flutter-ohos-344)
echo   (Rust is compiled automatically via scripts\gradle-rust-hook.ps1)
echo ============================================
echo.
pause

