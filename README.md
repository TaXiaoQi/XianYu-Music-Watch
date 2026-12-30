<div align="center">
  <img src="logo.png" width="120" height="120" alt="XianYu Logo" style="border-radius: 24px; box-shadow: 0 8px 24px rgba(0,0,0,0.15);" />

# 弦予音乐 · 腕上端
## (XianYu-Music-Watch)

弦予音乐的腕上端（Wear OS / 鸿蒙手表）：联动手机时是**外置控制器**——抬腕控歌、表冠调音量、逐字歌词同步；独立时是**完整播放器**，本地曲库随处可听。软件不内置音乐内容，插件由用户自行安装。

 [](https://flutter.dev/)
 [](https://www.rust-lang.org/)
 [](https://dart.dev/)

</div>

## ✨ 功能亮点

- ⌚ **双形态一体**

  - **联动模式**：蓝牙 RFCOMM 远程控制手机播放——播放/暂停、上下曲、进度 seek、喜欢、播放模式、表冠调音量；手机开播自动经通知拉起手表 App（IMPORTANCE_HIGH + fullScreenIntent，规避 Wear OS 3 后台启动限制）。
  - **独立模式**：断连状态下完整本地播放（Rust 并行扫描 / 标签解析 / 封面提取）+ 插件音源扩展，与手机互不干扰；两模式底部一键切换、可共存。

- 🔗 **自研腕上链路协议**

  - **XYW1 二进制帧**：`magic + ver + type + seq + len + CRC16` 帧格式，payload 4KB 上限自动分片重组，CRC 损坏帧丢弃、粘包/半包容错。
  - **可靠连接**：配对地址持久化自动连接、3s 心跳、10s 无帧判死、1→15s 指数退避重连、本地 1s 进度插值。
  - **云端兜底**：蓝牙不可达时自动切换服务器 WebSocket 中继（XYW1 帧原样转发），密钥仅经蓝牙安全信道下发。

- 🎵 **网易云手表式播放 UI**

  - **圆屏三页横移**：选择页（彩色圆图入口）↔ 播放页 ↔ 歌词页，左右滑动切换 + 底部圆点指示，联动控制页同款两页形态。
  - **圆屏交互**：环形进度拖拽 seek、长按 ±10s 连续跳、表冠旋转调音量（本地 HUD + 250ms 节流下发）。
  - **歌词双通道**：本地/插件播放开箱即得（Rust API 读 LRC / 插件歌词）；联动模式由手机推送归一化歌词（协议 type 0x13），当前行高亮 + 自动滚动 + 点行 seek。
  - **腕上音效**：内置多段均衡器（多预设）、混响、激励器、重低音、变速变调与空间音效，表上直接调。

- 🌐 **插件音源扩展**

  - **双格式插件**：兼容 MusicFree / LX 落雪插件与 Baka V2 插件规范（`// @baka-provider 2` 头部标记），支持 lx 变种 `SCRIPT_MD5` / `MUSIC_QUALITY` 头部签名识别，QuickJS 沙箱执行，HTTP 请求经 Rust 代理无 CORS 限制；URL 一键安装、多订阅管理与插件更新检查。
  - **插件取流播放**：插件取流 + 防盗链 headers，音质偏好持久化。

- ☁️ **账号、歌单与云同步**

  - **弦予账号登录**：表上直接登录服务端账号（内置人机验证），收藏歌单云端同步、跨端一致。
  - **数据备份与自更新**：播放数据备份恢复；应用内检查更新，新版本表上直接装。

- 🔋 **腕上功耗与体积优化**

  - **Wear OS 环境模式**：系统 ambient 下全局压暗 60% + 冻结动画直跳目标行，OLED 防烧屏省电；非 Wear 设备自动降级不崩溃。
  - **极致体积**：v8 单架构包仅 **~15.3MB**（`.so` 包内压缩 + Dart AOT 混淆 + R8 收缩）；支持按表选 v8/v7 单架构出包，也支持双 ABI 全量包。

---

## � 界面截图

| ![功能区](应用截图-腕上端/功能区.png)<br/>功能区 | ![本地音乐](应用截图-腕上端/本地页.png)<br/>本地音乐 | ![音效](应用截图-腕上端/音效页.png)<br/>音效 |
|:---:|:---:|:---:|

---

## �🛠️ 使用源码构建运行

### 环境要求

| 依赖项 | 要求 |
| --- | --- |
| **Flutter** | `3.47.0+`（Dart `3.13.0`） |
| **Rust** | Stable（构建钩子自动编译） |
| **JDK** | **必须 21**（22+ 会让 Kotlin daemon 崩溃，`~/.gradle/gradle.properties` 配 `org.gradle.java.home`） |
| **Android** | SDK + NDK（compileSdk 36 / targetSdk 34 / minSdk 28），真机开 USB 调试 |
| **鸿蒙** | DevEco Studio 6+（先「自动生成签名」一次）、`rustup target add aarch64-unknown-linux-ohos` |

### 运行与调试

```bash
git clone https://github.com/TaXiaoQi/XianYu-Music-Watch.git
cd XianYu-Music-Watch
flutter pub get

flutter dev          # 安卓调试（自动适配模拟器 x86_64 / 真机 arm64·armv7；自动同步版本号 + 预生成 Rust，绑定更新不断一次）
flutter run          # 同上（等价 flutter dev）
flutter hap          # 鸿蒙调试运行（自动适配模拟器 x86_64 / 真机 arm64）
flutter test         # 单测（协议编解码 / 分片重组 / CRC 容错）
```

> `flutter dev` / `flutter run`（安卓）/ `flutter hap`（鸿蒙）均自动检测并编译 Rust（`XIANMU_SKIP_RUST=1` 跳过）；Rust 逻辑变更（未动 API）绑定逐字节不变，构建不断一次直接放行，API 变更时 release 构建当轮生效、debug 重跑一次即可。`flutter dev` / `flutter run` / `flutter hap` 为项目扩展命令（Windows 经 PowerShell profile 的 flutter 包装函数分发，参数透传）；腕上端无 iOS 平台，`flutter ios` / `flutter build ios` 仅移动端可用。

### 构建安装包

```bash
# Android（.apk，Rust 自动编译；裸命令即正式构建，未指定 flavor 默认 prod）
flutter build apk            # 正式包·arm64（64 位表，Wear OS 3+：三星 GW4/GW5/GW6、小米 S、OPPO Watch 等）
flutter build apk-v7         # 正式包·arm32（32 位国表，华为 GLL-AL00 等 armeabi-v7a）
flutter build apk-v8         # 正式包·arm64（等价 flutter build apk）
flutter build apk-all        # 正式包·全量双 ABI（单包兼容 32/64 位，体积更大）
flutter build apk --flavor beta   # 测试包（包名 .test 后缀、应用名「腕上弦予·测试」，与正式包并存）
# flutter run 同理：默认正式包，打测试包加 --flavor beta
# 兼容旧写法：flutter build apk --v7 / --v8 等价 apk-v7 / apk-v8

# 鸿蒙（.hap / .app，腕上端根目录内执行）
flutter build hap            # 正式安装包（release，ohos-arm64，真机/模拟器通吃）
flutter build app            # 商店包（AppGallery 上架用 .app）
```

- 裸 `build apk` 默认 arm64 正式包（Rust 只编 v8）；`apk-v7`/`apk-v8`/`apk-all` 与 `--v7`/`--v8` 等价，`XIANMU_RUST_ABI` 支持 `v8`/`v7`/`x64` 或逗号组合（如 `v8,x64`，x86_64 供 Wear OS 模拟器）
- 产物自动归档到 `releases/android/` 与 `releases/ohos/`：`弦予音乐v<版本>-Watch-<架构>.apk/.hap`（版本号取自 `version.ts`）
- 正式签名 alias `xianyu_watch`，`key.properties` 缺失时回退 debug 签名；鸿蒙构建期间必须**完全关闭 DevEco Studio**；装机 `hdc install -r <HAP>`

---

## 📐 技术架构

> **阅读提示**：本节是腕上端（XianYu-Music-Watch）的完整代码地图，面向后续接手会话。先看「架构总览」建立全局，再按「模块清单 → UI 子域 → 播放/联动/插件/网盘管线 → 原生与 Rust → 工程化」查阅；具体文件职责以各模块表中的路径为准。
>
> **当前平台边界**：支持 **Wear OS（Android）** 与 **鸿蒙（OHOS）** 两套原生工程；**没有 iOS / watchOS 工程**。Flutter 官方不支持 watchOS，苹果表方向已评估并搁置，不要把本仓库当作可直接编译 Apple Watch 的 Flutter 工程。

### 0. 代码体量与模块口径

按「Dart 业务域 / UI 子域 / 平台原生 / Rust / 工程化」口径统计（不含 `i18n` 词典表与 flutter_rust_bridge 生成代码）：

| 口径 | 数量 | 说明 |
| --- | ---: | --- |
| Dart 业务域（`lib/src/` 非 UI 目录） | **14 个** + 2 个基础目录 | 14 个业务/基础域：`core`、`auth`、`link`、`player`、`effects`、`lyrics`、`library`、`favorites`、`home`、`sync`、`cloud`、`plugin`、`backup`、`update`；另有 `i18n`（本地化基础设施）与 `rust`（FRB 生成绑定） |
| UI 子域（`lib/src/ui/`） | **11 个** | `account`、`cloud`、`common`、`controller`、`home`、`link`、`local`、`online`、`pair`、`player`、`settings` |
| 手写 Dart 文件 | 约 **174 个**（约 4.10 万行） | 其中 UI 约 57 个文件 / 1.53 万行；业务域约 117 个文件 / 2.57 万行；统计快照随迭代变化 |
| Rust FFI 接口 | **140 个** `pub fn` / `pub async fn` | `rust/src/api/mod.rs`，统一 JSON 字符串契约，经 `flutter_rust_bridge 2.12.0` 暴露给 Dart |
| 网盘 Provider | **11 家** | 百度、阿里云盘、夸克、UC、天翼、移动云盘、迅雷、123 云盘、PikPak、蓝奏云、微云 |
| 平台原生工程 | **2 套** | Android：3 个 Kotlin 文件；OHOS：6 个 ArkTS 文件（入口/表冠/联动/返回/页面/插件注册） |
| 测试与门禁 | **22 个测试文件 / 172 个用例** | `test/` 下含协议、fixture 对齐、设置、备份、前端回归、安全加固、架构不变量（含分层依赖方向/无环）、Widget/Provider 测试；CI 见 `.github/workflows/ci.yml` |

### 1. 总体架构图

```mermaid
flowchart TB
    subgraph ENTRY[应用入口与壳层]
        main["lib/main.dart<br/>屏形探测 · 读取模式 · 独立模式按需初始化 Rust/音频/统计"]
        app["lib/app.dart · XianYuWatchApp<br/>MaterialApp · 主题 · I18nScope · Ambient 滤镜 · 全局浮层 · 启动门禁"]
        mode{"appModeProvider<br/>link / standalone"}
        linkHome["LinkageHome<br/>联动 3 页：入口 / 播控 / 歌词"]
        localHome["LocalMusicHub<br/>独立 3 页：来源 / 播放 / 歌词"]
    end

    subgraph UILAYER[表现层 lib/src/ui · 11 子域]
        uiCommon["common<br/>SteppedListView · full_dialog · rotary_input · press_scale · theme_colors · watch_toast"]
        uiPlay["player / controller<br/>PlayPageBody · LyricsView · EffectsPage · WatchControllerPage"]
        uiBiz["account · cloud · home · local · link · online · pair · settings<br/>各业务页面与交互"]
    end

    subgraph DOMAIN[状态与业务域 lib/src · Provider / Notifier]
        core["core<br/>settings · app_settings · app_mode · rust_init · secure_store · app_http · logger · playback_models · ui_feedback"]
        auth["auth<br/>AuthNotifier · 登录/二维码/验证码/账号配置/内测验签"]
        link["link<br/>LinkController · 协议 · SPP/云中继 · HMAC 鉴权"]
        player["player<br/>PlayerNotifier · ListenStats · StreamCache · 在线音质探测"]
        effects["effects<br/>SoundEffectManager · EQ/变速/混响/空间/高级音效"]
        content["home · library · favorites · lyrics<br/>每日推荐 · 曲库 · 收藏 · 歌词"]
        cloud["cloud<br/>11 家网盘 Provider/凭据/直链/分享解析"]
        plugin["plugin<br/>PluginEngine/Catalog/Store/Update/Fallback/Baka"]
        ops["sync · backup · update<br/>云同步 · 备份恢复 · 版本更新/内测门禁"]
        i18n["i18n<br/>tr / localizeError · 简繁英词典"]
    end

    subgraph INFRA[基础设施与原生能力]
        rust["Rust 层<br/>rust/ 桥接壳 + rust/core 共享核心<br/>140 个 JSON FFI 接口"]
        audio["音频栈<br/>just_audio · audio_service · audio_session<br/>Android DSP/AAudio 独占管线"]
        native["平台原生层<br/>Android Kotlin / OHOS ArkTS<br/>xianyu/* Method/EventChannel"]
        storage["本地存储<br/>SharedPreferences · SecureStore · SQLite · 文档目录缓存"]
        net["网络层<br/>app_http（SSRF 校验）· WebSocket 中继 · 插件/云盘 HTTP"]
    end

    subgraph EXT[外部系统]
        phone["手机端 XianYu-Music-Mobile<br/>播放事实源 · 同步对端 · 中继对端"]
        server["弦予服务端<br/>账号 · 设置/收藏/插件/歌单/凭据同步 · 中继 · 榜单"]
        sources["音源插件 / 官方音乐接口 / 11 家网盘<br/>MusicFree · LX · Baka · 直链解析"]
    end

    main --> app
    app --> mode
    mode -->|link| linkHome
    mode -->|standalone| localHome
    linkHome --> uiPlay
    linkHome --> uiBiz
    localHome --> uiPlay
    localHome --> uiBiz
    uiBiz --> uiCommon
    uiBiz --> uiPlay
    uiBiz --> DOMAIN
    uiPlay --> DOMAIN
    DOMAIN --> INFRA
    link ---|XYW1 v2 · 蓝牙 RFCOMM 优先 / WSS 中继兜底| phone
    auth -->|auth_authed_request / sync API| server
    ops -->|上传/下载同步| server
    cloud -->|cloud_proxy / 直链 / 分享解析| sources
    plugin -->|QuickJS 沙箱 / 宿主 HTTP 兜底| sources
    player -->|在线解析 / 流缓存| sources
    rust ---|flutter_rust_bridge 2.12| DOMAIN
    native ---|MethodChannel / EventChannel| DOMAIN
    audio --> native
    DOMAIN --> storage
    DOMAIN --> net
```

**架构要点：**

- **单代码库、双运行模式**：同一个 Flutter 前端通过 `appModeProvider` 切换「联动模式（手机为主、手表为遥控/歌词屏）」与「独立模式（本地库/插件/网盘 + 独立播放）」。
- **状态层统一走 Riverpod**：业务状态集中在各域的 `*Provider` / `Notifier`，页面只读状态、调 notifier；跨层通信通过 provider 在 `lib/src/core`、`lib/src/*` 与 `lib/src/ui` 之间注入。
- **Rust 是业务逻辑单点**：曲库扫描、歌词、插件沙箱、在线解析、云盘业务、下载解密、设置 KV、听歌统计、推荐算法、AAudio DSP 等尽量下沉到 `rust/core`（共享 `XianYu-Music-Core`）或 `rust/src/api`（140 个 FFI 函数）。
- **原生只做平台能力薄壳**：RFCOMM、表冠、圆屏、振动、常亮、保活、环境模式、系统返回、OHOS 文件选择、Android 后台媒体服务等由原生实现，Dart 侧全部有缺省降级。

### 2. 启动流程、模式路由与壳层

```mermaid
flowchart TD
    A["main.dart<br/>WidgetsFlutterBinding.ensureInitialized"] --> B["WatchScreenShape.probe()<br/>xianyu/screen_shape；失败按非圆屏兜底"]
    B --> C["readAppMode()<br/>SharedPreferences: appMode"]
    C --> D{"模式判断"}
    D -->|link| E["AppModeNotifier.seed(link)<br/>不预加载 Rust / 音频服务"]
    D -->|standalone| F["AppModeNotifier.seed(standalone)<br/>rustInitProvider · listenStatsProvider · initWatchAudioService"]
    E --> G["runApp(XianYuWatchApp)"]
    F --> G
    G --> H["MaterialApp<br/>I18n.setMode → I18nScope 包裹<br/>Ambient 滤镜 · 按压反馈 · 根返回/边缘返回 · 配对/更新浮层"]
    H --> I{"ref.watch(appModeProvider)"}
    I -->|link| J["LinkageHome<br/>WatchControllerPage(front=联动入口) → 播放 → 歌词"]
    I -->|standalone| K["LocalMusicHub<br/>PageView: 来源/功能页 → 播放 → 歌词"]
    G --> L["initState 副作用<br/>syncProvider · authProvider.init() · 联动模式下拉起 linkControllerProvider + LinkKeepAlive<br/>initAmbientListener · 监听 settings 同步常亮与联动开关"]
    G --> M["启动后检查<br/>maybeGateBetaAccess（release 内测 fail-closed）→ 检查更新弹窗"]
```

**模式切换与生命周期：**

- `AppModeNotifier.change(mode)`：
  - 切到 `standalone`：持久化模式 → 停用联动通道（`deactivate()`，断开并停止自动重连/回探/保活）→ 初始化 Rust 兜底配置同步 → 拉起 `listenStatsProvider` 与后台音频服务。
  - 切到 `link`：拉起 `LinkController.init()` 与 `LinkKeepAlive.start()`；暂停本地音频播放，切换由手机驱动。
- `XianYuWatchApp` 负责：
  - 语言：`I18n.setMode` + `I18nScope`，切换语言不重建 `MaterialApp`（保留导航栈）；
  - 环境模式：`ambientModeProvider` 为 true 时对整棵导航树施加 `ColorFiltered` 60% 变暗；
  - 返回：`RootBackScope` + `consumeBackSignal()` 处理 Android/OHOS 系统返回与左缘返回手势；
  - 浮层：`_PairRequestHost`（手机配对请求）、`LxUpdateAlertHost`（LX 插件自报更新逐条弹窗）。

### 3. Dart 业务域模块清单（14 + 2）

#### 3.1 基础与跨域模块

| 模块 | 路径与核心文件 | 负责什么 |
| --- | --- | --- |
| **core** | `lib/src/core/`：`app_mode.dart`、`app_settings.dart`、`settings.dart`、`settings_backend.dart`、`rust_init.dart`、`db_path.dart`、`secure_store.dart`、`screen_shape.dart`、`playback_models.dart`、`media_url.dart`、`safe_url.dart`、`file_probe.dart`、`ui_feedback.dart`、`ambient.dart`、`keep_alive.dart`、`haptics.dart`、`application_logger.dart`、`ohos_media.dart`、`app_http.dart`、`app_exception.dart`、`json_parse.dart`、`app_version.dart`、`link_crypto.dart` | 最底层基础设施（仅允许依赖 `core` 与生成绑定 `rust`）：应用模式纯状态与持久化（副作用移至 `app/app_mode_coordinator.dart`）；`AppSettings` 不可变模型（`app_settings.dart`）与串行写队列 `SettingsNotifier`（设置变更打点通过 `settingsChangedListener` 端口由 sync 层注入）；Rust FFI 初始化；数据/封面目录；`SecureStore` 安全存储与 GCM 本地密封；圆屏探测 `WatchScreenShape`（UI 尺寸缩放移至 `ui/common/watch_fit.dart`）；共享队列/播放状态模型 `QueueItem`/`PlaybackState`；媒体 URL 归一化与安全外部链接/中继地址校验；异步文件探测；UI 反馈端口 `WatchUiFeedback`；环境模式/常亮/保活/振动原生通道；日志、统一 HTTP、异常与 JSON 解析。Provider 包括 `appModeProvider`、`settingsProvider`、`rustInitProvider`、`dbPathProvider`、`appDataDirProvider`、`coverCacheRootProvider`、`ambientModeProvider`、`uiFeedbackProvider` 等。 |
| **i18n** | `lib/src/i18n/`：`i18n.dart`、`tw_dict.dart`、`s2t_table.dart`、`en_dict_gen.dart`、`en_dict_manual.dart`、`en_dict_watch.dart` | 简中/繁中/英文三语：`tr()` 占位符插值 + 简繁转换表 + 英文词典；`localizeMessage()` / `localizeError()` 统一处理动态错误与异常包装，英文模式下把数据层中文错误、前缀模板、分号列表翻译为英文；`I18nScope` 驱动可见页面原地刷新。 |
| **rust（生成绑定）** | `lib/src/rust/`：`frb_generated.dart`、`api.dart`、`fallback_verify.dart`、`music/types.dart` 等 | `flutter_rust_bridge 2.12.0` 生成的 Dart 绑定，**全部为生成文件**（已从 `analysis_options.yaml` lint 排除）；对上层暴露 `rust/api.dart` 的强类型函数。具体平台加载由 `core/rust_init.dart` 负责。 |

#### 3.1.1 分层依赖方向与解耦约束

```text
rust（FRB 生成绑定） ← core（基础设施/共享模型/端口）
                                  ↑
                    domain（auth/cloud/link/player/effects/lyrics/library/
                    favorites/home/sync/plugin/backup/update，单向无环）
                                  ↑
                    ui（页面与组件；子域之间无环，公共组件在 ui/common）
                                  ↑
                    app（组合根：app.dart + src/app/* + ui 流程宿主）
```

- `core/` 只允许依赖 `core` 与 `rust` 生成绑定；不依赖 domain/UI/app/i18n。屏幕缩放 `watchScale` 属展示层，已从 core 移到 `ui/common/watch_fit.dart`。
- `domain` 只允许依赖 `core`/`i18n`/`rust` 与其他 domain；禁止依赖 `ui/` 或 `app`；domain 子域依赖无环。
- 跨域可逆依赖改端口/回调：`core/settings.dart` 通过 `settingsChangedListener` 由 sync 注入打点；`core/ui_feedback.dart` 提供 `WatchUiFeedback` 端口给播放器等业务发提示；`PlayerNotifier` 不再依赖 `app.dart`/`ui/common`。
- 共享模型/纯工具下沉：`QueueItem`/`PlaybackState` → `core/playback_models.dart`；媒体 URL 归一化 → `core/media_url.dart`；`AppSettings` 纯模型 → `core/app_settings.dart`（`settings.dart` 导出保持兼容）。
- 展示编排上移：`lx_update_alerts` 的弹窗宿主 → `ui/plugin/lx_update_alerts_host.dart`；`update/app_update.dart` 只留纯逻辑，更新/内测 UI 流程 → `ui/update/update_flow.dart`；源歌单拉取/合并 → `sync/playlist_source_service.dart`，弹窗/提示编排 → `ui/home/cloud_playlist_source_update.dart`；独立/联动主壳 → `src/app/standalone_shell.dart` / `src/app/linkage_shell.dart`；应用模式跨域副作用 → `src/app/app_mode_coordinator.dart`。
- 依赖方向、domain/UI 子域无环性由 `test/architecture_invariants_test.dart` 自动校验。

#### 3.2 业务域模块

| 模块 | 路径与核心文件 | 负责什么 |
| --- | --- | --- |
| **auth** | `lib/src/auth/auth_provider.dart`：`AuthNotifier`、`AuthState`、`AuthUser`、`AuthException`、`HumanCaptcha`、`AboutAck`、`WatchAboutConfig`、`LatestVersion` | 账号态唯一来源：`init()` 恢复本机 token/用户；`login()` 账号密码登录；人机验证码 `fetchCaptcha` / `verifyCaptcha`；二维码登录 `createQrLogin` / `pollQrLogin`（状态回调）；登录响应错误本地化；登出与「会话过期」区分（主动登出清网盘凭据，会话过期保留）；IP 归属地查询；错误上报；拉取关于页配置与服务端最新版本；内测资格签名校验与缓存（fail-closed）。Provider：`authProvider`、`aboutConfigProvider`。 |
| **link** | `lib/src/link/`：`link_provider.dart`、`link_connection.dart`、`link_messages.dart`、`link_auth_transport.dart`、`protocol.dart`、`rfcomm_client.dart`、`cloud_client.dart`、`link_auth.dart` | 联动模式核心：`LinkController` 状态机（`LinkPhase`、`LinkState`、`LinkNowPlaying`）统一管理传输选择、连接生命周期、消息分发、鉴权、封面包缓存；`LinkClientChannel` 封装 `xianyu/watch_link` 原生 SPP/RFCOMM（配对设备、权限、连接/断开、配对接受/拒绝、事件流）；`CloudLinkClient` 封装 WebSocket 中继（`wss://api.xianyumusic.cn/watch-relay`，key + 登录 token hello、ready/peer_lost/replaced/closed）；`protocol.dart` 实现 XYW1 v2 帧（14 字节头、4KB 载荷、CRC16、UTF-8 安全分片、流式解码重同步）；`link_auth.dart` 实现 HMAC-SHA256 挑战-应答与配对密钥持久化。Provider：`linkControllerProvider`。 |
| **player** | `lib/src/player/`：`player_provider.dart` + 9 个 part（`types` / `queue` / `online` / `cloud` / `quality` / `audio_chain` / `media_handler` / `session` / `source`）、`listen_stats.dart`、`stream_cache.dart`、`online_quality_probe.dart`、`watch_audio_service.dart` | 独立模式播放核心：`PlayerNotifier` 管理播放状态/队列与播放模式（`QueueItem`/`PlaybackState` 共享模型已下沉至 `core/playback_models.dart`）；在线起播解析（MusicFree/Baka 分发 + LX 单档 + 汽水源 `lx://qs` + 加密流解密）；本地/网盘/在线统一管线；`WatchAudioHandler` 接入 `audio_service` 媒体会话与系统通知；`audio_session` 音频焦点与打断自动恢复；`SoundEffectManager` 联动及 DSP/AAudio 独占管线；`online_quality_probe` 逐档音质/体积探测与切换音质；`StreamCache` 流缓存与容量淘汰；`ListenStatsNotifier` 听歌时长采样/事件队列/云端账本；播放会话恢复与进度落盘。打断提示改走 `core/ui_feedback.dart` 端口，不再依赖 app/UI。Provider：`playerProvider`、`volumeProvider`、`listenStatsProvider`、`streamCacheProvider`。 |
| **effects** | `lib/src/effects/sound_effect_provider.dart`：`SoundEffectSettings`、`SoundEffectState`、`SoundEffectManager`、`EqPreset`、`ReverbPreset`、`CustomEqPreset` | 音效状态与预设：EQ（10 段 + 预设/自定义）、变速变调（preservesPitch）、混响（卷积 + 算法预设）、空间音效（3D/8D/36D/虚拟 5.1/7.1）、高级音效组（约 19 项：人声消除、颤音、震音、低音增强、高音、失真、延迟、镶边、移相、压缩、噪声门、限幅、激励、超低音、Lo-Fi、立体声扩展、单声道合并、声道交换、V4A）；Android 走 DSP 管线，非 DSP/OHOS 走播放器原生变速变调降级；联动模式下通过 `SoundEffectLinkHost` 镜像手机端设置。Provider：`soundEffectProvider`。 |
| **lyrics** | `lib/src/lyrics/`：`lyric_model.dart`、`lyrics_repository.dart` | 歌词模型与仓库：`LyricsRepository.fetchLyrics(item)` 与 `fetchPayloadJson(item)` 按来源路由（本地 Rust DB `getSongLyricsPayload`、在线歌曲经插件 `engine.getLyric`、Baka 加密歌词检测与解密、网盘曲目按歌名/歌手经插件检索取词、Rust `parseLyrics` 解析）；带歌曲级解析缓存；联动模式歌词由 `WatchControllerPage` 从 `LinkState.lyricPayload` 解析并做 payload 版本化 LRU 缓存。Provider：`lyricsRepositoryProvider`。 |
| **library** | `lib/src/library/`：`library_provider.dart`、`scan_settings_provider.dart` | 本地曲库：`LibraryNotifier` 加载 Rust 缓存的歌曲/目录/歌手/专辑/文件夹树，`scanAllFolders()` 调 Rust 扫描并按扫描格式、最短时长、最小文件大小过滤；`playFrom` / `playList` 播放入队；`ScanFoldersNotifier` 管理扫描目录（Rust `get_library_folders` / `add_library_folder` / `remove_library_folder`）。Provider：`libraryProvider`、`scanFoldersProvider`。 |
| **favorites** | `lib/src/favorites/favorites_provider.dart`：`FavoriteEntry`、`FavoritesState`、`FavoritesManager` | 收藏列表：本地条目（路径、标题、歌手、专辑、时长、封面、在线歌曲 JSON/音质/来源/在线信息、添加时间）序列化到 SharedPreferences（上限 2000 条）；`contains(path)` 维护路径集合供播放页 O(1) 红心判断；串行持久化队列；支持 `removeByPaths` 等同步操作。Provider：`favoritesProvider`。 |
| **home** | `lib/src/home/daily_recommend.dart`：`DailyRecommendAlgorithm`、`DailyRecommendStrategy`、`DailyRecommendState`、`DailyRecommendNotifier`、`DailyRecommendItem` | 每日推荐：解析 Core 推荐 DSL；端侧不前置探活插件、并发 8（单次搜索超时 6s、收集预算 12s）收集插件搜索候选，提交账号服务端 `score_daily_recommend`（15s 超时）统一打分/去重/多样性重排并严格按服务端 items 顺序缓存最终有序列表；有同用户历史缓存时先展示旧列表并后台静默刷新（空结果不覆盖非空缓存），无历史缓存时无候选直接返回空列表；对网易云曲目回填封面与时长信息；`refresh` / `play(index)` 负责重新走服务端链路刷新与入队播放。Provider：`dailyRecommendProvider`。 |
| **sync** | `lib/src/sync/`：`sync_provider.dart`、`settings_sync.dart`、`playlist_store.dart`、`playlist_source_service.dart`、`settings_section_map.generated.dart` | 账号云同步：`SyncNotifier` 监听登录态，登录成功自动同步、登出清理；`syncDownload` / `syncUpload` / `syncAll` 编排设置（公共字段逐字段 LWW + 腕上平台节 `hubEntryOrder`）、云盘凭据（双钟 LWW 密封串）、收藏、插件脚本/订阅/用户变量（加密）/删除墓碑、云歌单；`CloudPlaylistStore` 本地歌单持久化；`playlist_source_service` 纯领域源歌单拉取/差异/合并（UI 弹窗编排在 `ui/home/cloud_playlist_source_update.dart`）；`settings_section_map.generated.dart` 锁定 Core 设置分节键。Provider：`syncProvider`。 |
| **cloud** | `lib/src/cloud/`（22 文件）：`cloud_provider.dart`、`cloud_registry.dart`、`cloud_remote.dart`、`cloud_http.dart`、`cloud_types.dart`、`cloud_credentials_store.dart`、`cloud_folder_selection_store.dart`、`direct_link_cache.dart`、`share_link_parser.dart`、`providers/*` | 网盘播放引擎：`CloudProvider` 抽象（登录范式、`validate/listDir/parseShare/transferShare/directLink` 等），11 家 Provider 注册在 `cloudProviders`；业务统一经 `cloud_remote.dart` → Rust `cloud_proxy` 执行并回写轮换凭据；`cloud_http.dart` 统一 GET/POST-JSON/POST-FORM（走 SSRF 安全客户端、超时、`CloudException`）；`CloudCredentialsStore` 用 AES-256-CBC 加密多盘多账号凭据、维护 `__ts__` 双钟 LWW 导出/导入与目录选择保留键；`CloudFolderSelectionStore` / `CloudFolderNameCache` 存储目录勾选与名称；`DirectLinkCache` 内存直链缓存（provider TTL / 过期重取一次）；`share_link_parser` 识别 11 盘分享链接；`cloud_types` 定义登录范式（webviewCookie/webviewToken/qrCode/httpPassword/smsPassword）与数据模型。Provider：`cloudCredentialsStoreProvider`。 |
| **plugin** | `lib/src/plugin/`：`plugin_engine*.dart`、`plugin_catalog*.dart`、`plugin_provider.dart`、`plugin_store.dart`、`plugin_models.dart`、`plugin_preferences.dart`、`plugin_subscriptions.dart`、`plugin_user_vars.dart`、`plugin_updates.dart`、`plugin_update_tombstones.dart`、`plugin_sync_crypto.dart`、`plugin_dispatch.dart`、`plugin_search.dart`、`plugin_host_fallback.dart`、`baka_plugin_manager.dart`、`host_sheet_import.dart`、`lx_plugin_gate.dart`、`lx_update_alerts.dart`、`cloud_source_prefs.dart`、`fallback_modules/*` | 插件扩展体系：支持 MusicFree / LX / Baka V2 / anime 等脚本格式；`PluginEngine`（加载、缓存、调用、超时、错误识别/熔断、音质档位/解析策略、LX 缓存与直链、宿主兜底）经 Rust `plugin_engine_*` 的 QuickJS 沙箱执行；`PluginCatalogService` 提供榜单、歌单、搜索、歌手/专辑、歌曲详情与封面回填；`PluginDispatch` 统一分发 Baka arm 与 mf arm；`PluginManager` / `PluginStore` 管理已安装脚本、导入/删除/更新/订阅、用户变量、偏好与同步；`plugin_update_tombstones` 记录更新换 id 的旧版本墓碑；`plugin_host_fallback` + `host_sheet_import` 是插件失败时的宿主直连兜底；`lx_update_alerts` 仅保留自报更新事件流/队列（弹窗宿主在 `ui/plugin/lx_update_alerts_host.dart`）；`cloud_source_prefs` 把已绑定网盘作为伪音源开关；`fallback_modules` 缓存并校验 Core 兜底解析模块。Provider：`pluginEngineProvider`、`pluginManagerProvider`、`pluginSubscriptionsProvider`、`pluginUserVarValuesProvider`、`lxUpdateAlertEventsProvider`、`lxUpdateAlertQueueProvider`。 |
| **backup** | `lib/src/backup/watch_backup.dart`：`WatchBackupService`、`WatchBackupStorage` | 备份/恢复：`WatchBackupService.exportJson()` 汇总收藏、云歌单、已安装插件（脚本 + source）、腕上设置（含 `hubEntryOrder` / `scanFormats`）为 schema v2 备份；`importJson()` 校验 schema/version/data 后恢复；支持经联动通道 `pushBackup` 推给手机并等待回执（saved/cancelled/timeout/offline），或经 `WatchBackupStorage` 读写本地文档目录备份文件。Provider：`watchBackupProvider`、`watchBackupStorageProvider`。 |
| **update** | `lib/src/update/app_update.dart`：版本比较与更新提示纯领域逻辑；UI 流程在 `lib/src/ui/update/update_flow.dart`（配合 `auth_provider.dart` 的 `fetchServerUpdate` / 关于配置 / 内测验签） | `app_update.dart` 仅保留纯逻辑/本地提示标记：`compareVersions`（语义化版本、预发布规则、与 Core 对齐）、`hasNewVersion`、`claimUpdatePrompt`、`isBetaBuild`；`ui/update/update_flow.dart` 负责 `fetchWatchLatest`、`showUpdatePage`（更新日志/前往手机下载/退出）、`toastUpdateOnPhone`、内测锁 `maybeGateBetaAccess`（release 且 beta 版本才启用，联网验签失败给出重试/退出，fail-closed）及 `showBetaGatePage` / `showBetaUnverifiedPage`。服务端最新版本、关于配置、内测资格验签与缓存由 `AuthNotifier` 提供。 |

### 4. UI 层（`lib/src/ui/`，11 子域）

| 子域 | 文件与关键组件 | 负责什么 |
| --- | --- | --- |
| **common** | `stepped_list.dart`（`SteppedListView`/`PageTitleHeader`）、`stepped_list_painters.dart`、`stepped_list_widgets.dart`、`stepped_list_slot.dart`、`full_dialog.dart`、`rotary_input.dart`、`press_scale.dart`、`root_back_scope.dart`、`play_pause_icon.dart`、`theme_colors.dart`、`watch_toast.dart`、`watch_fit.dart`、`hub_navigation.dart`、`source_tag.dart` | 全局设计系统与基础组件：圆屏/方屏通用阶梯列表（窗口化构建、吸附物理、自定义命中测试、表冠滚动 `RotaryScroller`/`RotaryQuantizer`）、标题栏、返回胶囊、胶囊行/瓦片/图标圆底、全屏弹窗路由（确认/选择/滑块/输入）、按压缩放反馈、根返回与边缘返回手势、播放/暂停形变图标、32 色统一色板 `theme_colors.dart`、统一轻提示 `showWatchToast`、`watchScale` 缩放与圆屏判定、独立模式跨页导航 `openHubPlayer`、来源标签。 |
| **account** | `account_view.dart` + part：`account_avatar.dart`、`account_password_login.dart`、`account_qr_login.dart`、`account_stats_sync.dart` | 账号页：未登录身份卡/登录入口；账号密码/验证码表单；二维码登录面板（生成、轮询状态、过期刷新）；已登录身份卡、听歌时长卡（云端账本/本地回退、待入账余额）、同步中心卡（状态、手动上传/下载/全量、错误展示）、注销账号指引。 |
| **cloud** | `cloud_bind_page.dart`、`cloud_browser_page.dart`、`cloud_link_import_page.dart`、`cloud_password_login_page.dart`、`cloud_qrcode_login_page.dart` | 网盘页：11 盘列表与已绑定账号管理（绑定/解绑/切换）；目录浏览/多账号切换/音频播放/多选目录；分享链接导入与转存播放（含未绑定提示）；HTTP 账密/接口登录页（含短信验证码弹窗）；二维码登录页。 |
| **home** | `daily_recommend_page.dart`、`cloud_playlists_page.dart` | 独立模式内容页：每日推荐列表/刷新/播放/状态；云歌单列表/详情/添加歌曲（从收藏/本地/在线搜索结果选歌）。 |
| **local** | `local_library_view.dart`、`favorites_page.dart` | `LocalLibraryView` 扫描/筛选/歌曲列表/播放（默认目录存在性经 `core/file_probe.dart` 异步探测）；`FavoritesPage` 收藏列表、移除与播放。独立模式主壳 `StandaloneShell` 已上移至组合根 `lib/src/app/standalone_shell.dart`。 |
| **link** | `link_page.dart` | `LinkagePage`（连接状态、连接设备/更换设备/断开/重连、模式切换说明）等联动页面；联动主壳 `LinkageShell` 已上移至组合根 `lib/src/app/linkage_shell.dart`（复用 `WatchControllerPage` 三页）。 |
| **pair** | `pair_view.dart` | 蓝牙配对设备页：权限申请、已配对设备列表、选择设备连接、配对请求展示/接受/拒绝、自动重连入口。 |
| **controller** | `watch_controller_page.dart` | 联动三页播放控制器：`frontBuilder` 可选（联动模式为联动入口；独立/其他场景可不带）；播放页与歌词页横滑切换；`LinkPlayerSource` 适配；歌词按 `lyricSongId + payload` 版本化解析缓存（LRU 8）；联动回调/当前页守卫。 |
| **online** | `plugin_manage_page.dart`、`search_page.dart`、`toplist_page.dart` | 在线/插件页：插件管理（已安装插件列表、开关、更新/删除/更多二级页、添加插件/脚本导入、网盘伪音源行、检测全部更新）；在线聚合搜索；音源榜单列表与榜单详情（含封面异步回填）。 |
| **player** | `play_page_body.dart` + parts（`play_settings_sheet` / `play_quality_page` / `play_volume_page` / `play_marquee` / `play_painters`）、`player_source.dart`、`lyrics_view.dart`、`effects_page.dart` + parts（`effects_basic_pages` / `effects_advanced_model` / `effects_advanced_pages` / `effects_common_widgets`）、`cover_backdrop.dart`、`page_dots.dart`、`quality_label.dart` | 播放 UI 复用层：`PlayerViewSource` 抽象（`LinkPlayerSource` 联动 / `LocalPlayerSource` 独立），`PlayPageBody` 圆环封面/环形拖拽 seek/五键播控/更多设置面板/音质页/音量页/跑马灯；`LyricsView` 逐行高亮 + 自动滚动 + 点行 seek；`EffectsPage` 音效主页 + EQ/变速/混响/空间/高级音效/参数配置；`CoverBackdrop`（模糊封面背景）、`PageDots`、`qualityLabel` 显示名归一化。 |
| **settings** | `settings_view.dart` + parts（`settings_playback_pages` / `settings_library_pages` / `settings_backup_logs` / `settings_about_page` / `settings_common_widgets`） | 设置中心：`SettingsView` 10 类入口——播放（常亮/自动恢复/真实体积/默认音量/播放模式/音质/倍速/起播失败/流缓存/清缓存）、歌词（翻译/字号/偏移）、本地库（立即扫描/格式/最短时长/最小体积）、插件（跳插件管理）、网盘（跳网盘绑定）、外观设置（功能页拖拽排序/恢复默认）、备份（推送手机/保存本地/从本地恢复）、日志（推送手机/保存本地）、语言（跟随系统/简中/繁中/英文）、关于（版本更新/官网/群组/项目/参考项目/致谢/备案）；统一阶梯列表弹窗与设置行组件。 |

### 5. 播放、音效与听歌统计管线

```mermaid
flowchart LR
    subgraph SRC[内容来源]
        local["本地库 Song / DB"]
        online["插件 / 官方源解析<br/>MusicFree · LX · Baka · 汽水 lx://qs"]
        cloud["网盘文件<br/>CloudPlayContext"]
        link["手机联动 LinkState"]
    end

    local --> queue["QueueItem<br/>path / metadata / onlineSongJson / cloudInfoJson"]
    online --> resolver["PlayerNotifierOnline<br/>直链解析 · 解密 · 兜底换源"]
    resolver --> queue
    cloud --> direct["DirectLinkCache<br/>cloud_proxy / getShareDirectLink"]
    direct --> queue
    queue --> notifier["PlayerNotifier<br/>队列 · 播放模式 · seek · 进度"]
    notifier --> just["just_audio 播放引擎"]
    notifier --> dsp["Android DSP/AAudio 独占管线<br/>player_provider.audio_chain"]
    just --> handler["WatchAudioHandler / audio_service<br/>MediaSession · 后台通知"]
    dsp --> handler
    notifier --> cache["StreamCache<br/>URL 哈希文件缓存 · 容量淘汰"]
    notifier --> probe["online_quality_probe<br/>逐档解析/体积/切音质"]
    notifier --> session["会话持久化<br/>队列/进度/当前曲目"]
    effects["SoundEffectManager<br/>EQ/变速/混响/空间/高级"] --> dsp
    effects --> just
    effects ---|XYW1 effects / fx 镜像| link
    link --> linkSrc["LinkPlayerSource"] --> view["PlayerViewSource"] --> playUI["PlayPageBody / LyricsView"]
    local --> localSrc["LocalPlayerSource"] --> view
    notifier --> stats["ListenTimeSampler + ListenStatsNotifier<br/>事件 60s 聚合 · 队列持久化 · 云端账本"]
```

**关键设计：**

- **数据源抽象**：`PlayerViewSource` 把「本地播放器状态」与「联动手机状态」解耦，播放页/歌词页/音量页不感知后端差异。
- **播放队列**：`QueueItem` 统一本地文件、在线歌曲（`onlineSongJson`）、网盘歌曲（`cloud://` + `cloudInfoJson`）；`PlaybackState` 维护队列、索引、播放模式、当前音质/探测状态、播放位置代次 `positionEpoch` 等。
- **在线播放**：`player_provider.online` 按格式分发（Baka / MusicFree / LX / 汽水），支持下载解密加密流（QMC2 ekey / CENC cek，Rust 侧解密，限 8 个临时文件）、`plugin_dispatch` 分发、换源/重搜兜底（`source.dart`）、起播失败策略（自动换源/跳过/停止）。
- **音质**：`online_quality_probe` 维护歌曲级探测缓存与并发队列，支持逐档解析/体积查询；`player_provider.quality` 完成切换音质前预解析与回滚；`quality_label` 统一档位显示名。
- **音效**：`SoundEffectManager` 本地持久化设置；Android 且曲目来源支持时走原生 DSP（`kDspPipelineSupported = Platform.isAndroid`，Rust `*_usb_exclusive_*` 接口实际为 AAudio 共享/独占模式管线，名称沿用移动端）；其他平台/联动模式降级为 just_audio 原生变速变调或远程镜像手机音效。
- **后台播放**：`watch_audio_service.dart` 初始化 `WatchAudioHandler`，Android `AudioService` + `MediaButtonReceiver` + `FOREGROUND_SERVICE_MEDIA_PLAYBACK` 保活；`audio_session` 监听音频焦点打断，支持「被打断后自动恢复」设置。
- **听歌统计**：`ListenTimeSampler` 按「真实内容进度增量 ÷ 有效倍速（设置倍速 × 音效变速）」累计，识别 seek/切歌代次变化；`ListenStatsNotifier` 跟随 `playerProvider` 状态流，60 秒聚合幂等事件（`id`/`secs`/`ended_at`）入持久化队列，登录后以服务端账本为准，离线期间用 `pendingTotal/pendingDaily` 展示余额；切后台/销毁前冲刷不足 60s 的结余并入队。

### 6. 联动链路与原生通道

#### 6.1 联动时序

```mermaid
sequenceDiagram
    autonumber
    participant W as 手表 LinkController
    participant T as 传输层 SPP / 云中继 WSS
    participant P as 手机端 XianYu-Music-Mobile
    participant N as 原生通道 xianyu/watch_link

    W->>N: sppSupported / 权限 / 已配对设备（Android/OHOS）
    alt 有 SPP 原生通道且有配对地址
        W->>T: RFCOMM 连接（60s 蓝牙窗口，单轮 15s 看门狗）
    else 无 SPP / 60s 无果 / 配网失败
        W->>T: WebSocket 连接 watch-relay（key + tokenProvider）
        T-->>W: ready / peer_lost / replaced / closed
    end
    W->>P: hello(role=watch, ver=2) + authChallenge(nonce)（或对端先 challenge）
    P-->>W: authProof(proof)；无密钥且用户手动发起时 request=true
    W->>W: HMAC-SHA256 验签；通过后 _peerAuthed=true
    alt 用户手动发起且对端无密钥
        W->>P: authChallenge(nonce, grant=新配对密钥)
    end
    P-->>W: state / now_playing / position / lyric / effects / backupAck
    W->>P: cmd(toggle/next/prev/like/dislike/mode/seek/volume/fx)
    W->>P: backupFile / watchLogFile（等待 backupAck 回执）
    loop 保活
        W->>P: ping（每 3s）
        P-->>W: pong
    end
    Note over W,T: 10s 无帧判死 → 重建；3s 心跳；指数退避 1→15s；云上每 20s 首探/60s 周期回探蓝牙，连上即升级回 SPP
```

**协议与状态机细节：**

- **XYW1 v2 帧**：`magic(4)=XYW1 + ver(1) + type(1) + seq(2) + len(4) + payload + crc16(2)`；单帧载荷上限 4 KB，超限按 UTF-8 边界分片（`chunk` 帧 0x30），`FrameDecoder` 支持粘包/半包/魔数重同步/CRC 校验。
- **消息类型**（`protocol.dart`）：握手 `hello 0x01 / bye 0x02 / ping 0x03 / pong 0x04`；鉴权 `authChallenge 0x05 / authProof 0x06`；业务 `state 0x10 / nowPlaying 0x11 / position 0x12 / lyric 0x13 / precache 0x14`；控制 `cmd 0x20`；备份/日志 `backupFile 0x21 / backupAck 0x22 / watchLogFile 0x23`；音效 `effects 0x24`；分片 `chunk 0x30`；云绑定 `cloudBind 0x41`。
- **鉴权**：链路建立后手表发 `authChallenge`，双方用配对密钥（`link_auth.dart`，持久化在安全存储）做 HMAC-SHA256 证明；未鉴权前除 `hello/ping/pong/bye/鉴权帧` 外一律丢弃业务帧，尤其拒绝未鉴权的 `cloudBind`（防恶意中继地址/密钥注入）；鉴权超时 10s 断链重连；只有用户手动发起（选设备/接受配对/重试）才允许向无密钥对端授予新密钥。
- **连接策略**：SPP 优先（`Platform.isAndroid || await sppSupported()`），有配对地址时先走 60s 蓝牙窗口（每轮 15s 看门狗，失败立即下一轮直到窗口耗尽）；无 SPP/窗口耗尽/云端 key 存在时转云中继；云端连接期间回探蓝牙（首次 20s，之后 60s），成功即切换回 SPP 并关闭云；心跳 3s、10s 判死、重连退避 1s→15s；切独立模式 `deactivate()` 或手动断开后停止自动重连/回探/保活。
- **封面包**：`now_playing` 带 `coverData` 时写系统临时目录 `xianyu_link_cover_<sha1>.jpg`（保留最新 2 张）；`precache` 预热下一首封面与歌词 LRU。

#### 6.2 原生通道清单

| 通道 | 方向/类型 | Dart 侧 | Android 实现 | OHOS 实现 |
| --- | --- | --- | --- | --- |
| `xianyu/screen_shape` | MethodChannel | `WatchScreenShape.probe()` 查询 `isRound` | `resources.configuration.isScreenRound`（官方圆屏标志，无宽高比猜测） | 入口 Ability 按屏幕宽高比阈值近似（窄屏判定） |
| `xianyu/rotary` | EventChannel | `wearable_rotary.rotaryEvents` → `RotaryQuantizer`/`RotaryScroller` | `dispatchGenericMotionEvent` 读取表冠滚轮增量 | `onDigitalCrown` → `RotaryDispatcher` 角度归一化 |
| `xianyu/haptics` | MethodChannel | `Haptics.tick()` | 系统振动/轻触反馈 | `vibrator.startVibration` 轻触脉冲，失败由 Dart 回退系统反馈 |
| `xianyu/keep_screen` | MethodChannel | `XianYuWatchApp` 设置变更同步常亮 | 保持屏幕常亮（Window flag） | 保持屏幕常亮（窗口设置） |
| `xianyu/ambient` | EventChannel | `initAmbientListener(ref)` → `ambientModeProvider` | `AmbientLifecycleObserver` / Wear 环境模式；非 Wear 设备降级 | 当前无注册，Dart 侧安全兜底为非环境模式 |
| `xianyu/keep_alive` | MethodChannel | `LinkKeepAlive.start()/stop()` | `KeepAliveService` 前台服务（connectedDevice） | 连续任务/后台保活 |
| `xianyu/watch_link` | MethodChannel + EventChannel 回调 | `LinkClientChannel`（`rfcomm_client.dart`） | `WatchLinkClient`：RFCOMM 客户端/服务端、蓝牙权限、已配对设备、配对接受/拒绝、`notifyNowPlaying` 全屏高优通知拉起 | `WatchLinkDispatcher`：同名方法映射、SPP 能力探测、配对连接与事件回调 |
| `xianyu/system_nav` | MethodChannel | `RootBackScope` 返回/退后台、`moveTaskToBack` / `restartApp` | 返回键与退后台/重启处理 | `BackDispatcher` 返回信号与退后台 |
| `xianyu/media` | MethodChannel | `OhosMedia.pickFile()` | 无（Android 走 SAF/MediaStore） | OHOS 文件选择器 |
| `audio_service` / `just_audio` / `audio_session` | 插件通道 | `WatchAudioHandler`、播放器 | `AudioService` 前台服务 + `MediaButtonReceiver` + 音频焦点 | 插件侧对应实现（见 OHOS overrides） |

**Android 权限与组件**（`AndroidManifest.xml`）：`INTERNET`、`POST_NOTIFICATIONS`、`USE_FULL_SCREEN_INTENT`、`BLUETOOTH_CONNECT/SCAN`（旧版 `BLUETOOTH/ADMIN`）、`READ_MEDIA_AUDIO`（旧版存储读）、`FOREGROUND_SERVICE` / `FOREGROUND_SERVICE_MEDIA_PLAYBACK` / `FOREGROUND_SERVICE_CONNECTED_DEVICE`、`WAKE_LOCK`、`VIBRATE`；`MainActivity` 继承 `AudioServiceActivity`；`AudioService`、`KeepAliveService`、`MediaButtonReceiver`；Wear 特性声明 `android.hardware.type.watch`，`uses-library com.google.android.wearable` 可选（兼容无 GMS 国表）。

### 7. 插件、网盘与云同步

#### 7.1 插件引擎与内容链路

```mermaid
flowchart TB
    pages["UI: PluginManagePage · OnlineSearchPage · TopListPage · DailyRecommendPage · CloudPlaylistsPage"]
    provider["PluginManager / pluginManagerProvider<br/>PluginStore · PluginPreferences · PluginSubscriptions"]
    dispatch["plugin_dispatch<br/>按 PluginFormat 统一分发"]
    engine["PluginEngine<br/>MusicFree / LX 沙箱协议 · 超时/熔断/缓存/音质"]
    baka["BakaPluginManager<br/>Baka V2 自持能力：识别/取链/音质/缓存"]
    catalog["PluginCatalogService<br/>榜单 / 歌单 / 搜索 / 歌手 / 专辑 / 封面"]
    fallback["plugin_host_fallback + host_sheet_import<br/>宿主直连兜底（酷狗/QQ/网易/酷我/咪咕/汽水等）"]
    rust["Rust Core: plugin_engine_*<br/>QuickJS 沙箱 + HTTP 代理 + 加密/解析"]
    updates["PluginUpdateService<br/>版本比较 / 订阅 / 墓碑 / 更新检查"]
    alerts["lx_update_alerts<br/>插件自报更新事件流 + 弹窗队列"]
    vars["plugin_user_vars + plugin_sync_crypto<br/>用户变量与同步加密"]
    cloud["plugin/cloud_source_prefs<br/>已绑定网盘伪音源开关"]

    pages --> provider
    pages --> catalog
    pages --> updates
    pages --> cloud
    provider --> dispatch
    dispatch --> engine
    dispatch --> baka
    catalog --> engine
    catalog --> baka
    catalog --> fallback
    engine --> rust
    engine --> fallback
    engine --> alerts
    provider --> vars
    provider --> updates
```

- **脚本格式**：`PluginFormat` 支持 `musicfree` / `lx` / `baka`（含 Baka V2 规范）/ `anime` 等；`PluginEngine` 通过 Rust FRB 调用 `plugin_engine_init/load_lx/load_musicfree/call/destroy/destroy_all/store_import/cookie_header_for_domain/store_snapshot` 在 QuickJS 沙箱中执行，并对插件错误做关键词识别、鉴权/能力/确定性失败熔断与重试。
- **Baka**：`BakaPluginManager` 单例自持 Baka 能力，不挂在 `PluginEngine` 上；`plugin_dispatch` 是唯一交汇点。
- **宿主兜底**：`plugin_host_fallback` 在插件缺失/失败时直接按平台调用 Rust 宿主接口（歌单/榜单/搜索/歌词/封面/时长），`host_sheet_import` 提供统一歌单导入薄壳；`fallback_modules` 缓存并验签 Core 兜底模块。
- **插件管理**：`PluginManager` 管理安装、启停、删除、更新、订阅（`plugin_subscriptions`）、Baka/内置源、网盘伪音源；`PluginUpdateTombstones` 保证删除可跨设备传播；`plugin_sync_crypto` 负责用户变量同步的加密封装。
- **在线内容流**：`PluginSearchService` 聚合已启用源搜索；`PluginCatalogService`（`plugin_catalog_toplist/search/internal/helpers` 四个 part）提供榜单列表/详情/封面回填、歌单详情与全量补齐、搜索、歌手/专辑、歌曲详情；`DailyRecommendNotifier` 以前置探活精简、8 并发与软预算收集插件搜索候选后提交账号服务端 `score_daily_recommend` 统一打分/去重/多样性重排，并按服务端返回顺序缓存/展示（旧缓存优先展示，后台静默更新）。

#### 7.2 网盘 Provider 一览（11 家）

| Provider id | 显示名 | 登录范式（`CloudLoginKind`） | 说明/默认直链 TTL |
| --- | --- | --- | --- |
| `baidu` | 百度网盘 | `qrCode` | 扫码登录；直链默认 8h |
| `aliyun` | 阿里云盘 | `webviewToken` | 网页登录捕获 token（腕上无 WebView，提示手机端绑定并同步凭据）；直链 4h |
| `quark` | 夸克网盘 | `qrCode` | 复用 `quark_uc_base`；扫码登录；直链 2h |
| `uc` | UC 网盘 | `qrCode` | 复用 `quark_uc_base`；扫码登录；直链 2h |
| `ecloud189` | 天翼云盘 | `smsPassword` | 账号密码 + 设备短信二次校验；直链 30min |
| `mobile139` | 移动云盘 | `smsPassword` | 自绘短信/服务密码登录 + 网页登录兜底；直链默认 TTL |
| `thunder` | 迅雷云盘 | `httpPassword` | 账密/接口登录；直链 30min |
| `pan123` | 123 云盘 | `qrCode` | 扫码主通道 + 账密兜底；直链 1h |
| `pikpak` | PikPak | `httpPassword` | 账密登录；直链 30min |
| `lanzou` | 蓝奏云 | `httpPassword` | 账密/接口登录；直链 20min |
| `weiyun` | 腾讯微云 | `webviewToken` | 网页登录捕获 token（腕上提示手机端绑定）；默认 TTL |

**网盘播放标识**：`cloud://<provider>/<accountId>/<urlEncodedFileJson>`（同时保存 `QueueItem.cloudInfoJson = CloudPlayContext` 记录分享上下文）；直链缓存按此 path 缓存，起播异常时失效重取一次；账号凭据经 `CloudCredentialsStore` 加密并参与同步。

#### 7.3 账号云同步、备份与更新

| 能力 | 负责模块 | 同步/数据范围与规则 |
| --- | --- | --- |
| **设置同步** | `sync_provider` + `settings_sync` + `settings_section_map.generated` | 公共层字段逐字段 LWW（`settings_common`）；腕上平台层 `hubEntryOrder` 单节 LWW（`settings_watch`）；`__sectionTs__` 分节账本；本地 `__ts__` 与云端时间双钟门控，避免同步风暴；`markWatchSettingsChanged` 用户变更打点；`saveAll(markChanged:false)` 恢复/合并不误标本地变更。 |
| **云盘凭据同步** | `CloudCredentialsStore.exportForSync/importFromSync` + sync | 账号派生密钥 AES 密封串；v2 `__ts__` 双钟 LWW 整体替换（解绑可传播）；目录选择 `__fsel__` 与名称 `__fnames__` 随包同步；v1 旧串回退并集兼容；双钟 `needsUpload` 上传门控。 |
| **收藏同步** | `FavoritesManager` + sync | 下载合并/删除列表/上传；本地 `FavoritesState` 上限 2000；备份中导出。 |
| **插件同步** | `PluginManager` + `PluginSubscriptions` + `PluginUserVarValues` + sync | 下载云端插件列表、脚本、订阅、用户变量（加密块）、删除墓碑；上传时按指纹/变更逐条上传；`pluginHasHttpSource` 判定与 Core 对齐；删除通过 `PluginUpdateTombstones` 传播。 |
| **歌单同步** | `CloudPlaylistStore` + `playlist_source_service` + sync | 云歌单下载/上传（`file_sync_*` 协议），歌单内源 url 更新可走插件重搜。 |
| **本地备份** | `backup/watch_backup.dart` | schema v2 JSON：收藏、云歌单、插件（source+script）、设置（含 `hubEntryOrder`/`scanFormats`）；可保存到应用文档目录或推送手机（联动通道 `backupFile` + 回执）；恢复后返回收藏/歌单/插件/设置数量。 |
| **日志** | `core/application_logger.dart` | 内存环形日志（含 DEBUG/INFO/WARN/ERROR 分类）；`watchLogExportProvider` 导出到文档目录；可经联动通道 `watchLogFile` 推送手机并等待回执。 |
| **版本更新/内测** | `update/app_update.dart` + `auth/auth_provider.dart` | 对比语义化版本、同版本只提示一次、更新说明页/提示去手机端；release beta 版本启动时联网验签内测资格，验证失败/无缓存 fail-closed 锁屏，仅允许重试或退出。 |

### 8. Rust FFI 与 Core 层

- **构建形态**：
  - `rust/`（crate `xianyu_watch`，`lib` 名 `xianyu_core`）产出 `rlib/staticlib/cdylib`，经 `flutter_rust_bridge 2.12.0` 生成 `lib/src/rust/frb_generated*.dart` 与 `rust/src/frb_generated.rs`；
  - `rust/core/` 是共享子模块 **XianYu-Music-Core**（`xianyu_core` 纯逻辑 rlib），移动端/桌面/腕上同源；
  - Android 由 `scripts/gradle-rust-hook.ps1` / `.sh` 自动编译并按 ABI 放入 `jniLibs`（`v8`/`v7`/`x64` 由 `XIANMU_RUST_ABI` 控制）；OHOS 由 `scripts/ohos/build-rust-ohos.*` 构建，Dart 侧 `ExternalLibrary.open('libxianyu_core.so')` 加载；Windows 测试/开发回退加载 `rust/target/debug/xianyu_core.dll`。
- **FFI 接口（`rust/src/api/mod.rs`，共 140 个）**：统一 JSON 字符串入参/出参，主要分组：
  - 歌词解析/在线抓取/歌词边界规整、解密插件歌词；
  - 音乐 URL 直链解析策略、音质档位/候选/规范化（与移动端 Core 单点）；
  - 歌单导入（`fetch_playlist_from_source` 等，移植 playlist_fetcher）；
  - WebDAV 连接/浏览/远程源管理与增强；
  - 响度归一化与响度目标设置；
  - 听歌统计事件/快照/重置/分布；
  - 音乐库扫描、缓存查询（歌曲/目录/歌手/专辑/文件夹树/封面缩略图）、曲库管理；
  - 账号认证请求（`auth_authed_request` 与凭据保存/读取/清理）；
  - 封面缓存管理/清理、文件操作（写文本/删除/下载历史/转码/内嵌元数据等）；
  - 播放会话保存/加载/进度更新；
  - 工具箱（`host_weapi_encrypt`、识曲 `recognize_with_pcm`、版本比较、分享链接解析、网易云图片 ID 加密、简繁转换、推荐 DSL、媒体头规整等）；
  - **Android AAudio DSP 管线**（函数名保留 `usb_exclusive` 前缀：启动/停止/暂停/恢复/seek/音量/均衡器/音效/设备信息/跳过静音等，仅 Android 使用）；
  - 插件 / 识曲：`plugin_engine_*`（QuickJS 沙箱、store 导入、cookie、快照）、插件签名与兜底模块验签；
  - 在线流式缓存（`stream_cache_read_url` / 清理 / 信息查询）、LX 封面/换源/缓存清理、下载工具链（探针/下载/歌词/历史）、网盘统一代理 `cloud_proxy`（11 盘业务入口）、设置统一后端 KV（`settings_kv_get_all/set/delete`）。
- **Dart 侧约定**：Dart 只通过 `lib/src/rust/api.dart` 调用（不直接引用生成文件内部类型）；所有 FFI JSON 解码经 `core/json_parse.dart` 做形态校验；Rust 不可用（测试/未初始化）时关键路径有 Dart 兜底或明确降级，不阻塞 UI。
- **生成文件治理**：`lib/src/rust/**` 在 `analysis_options.yaml` 中排除 lint；`dart format` 仍覆盖以保持 CI 确定性；`rust/core` 子模块内部代码不在本仓库直接修改（改动应回 Core 仓库并推进子模块）。

### 9. 平台原生层

| 平台 | 文件 | 职责 |
| --- | --- | --- |
| **Android** | `android/app/src/main/kotlin/com/xianyumusic/watch/MainActivity.kt` | 入口 Activity（`AudioServiceActivity`）；注册 `xianyu/screen_shape`、`xianyu/rotary`、`xianyu/haptics`、`xianyu/keep_screen`、`xianyu/ambient`、`xianyu/keep_alive`、`xianyu/system_nav` 等通道；Wear `AmbientLifecycleObserver` 回调；表冠 `dispatchGenericMotionEvent`；圆屏判断；蓝牙运行时权限请求转发；边缘返回手势抑制。 |
| **Android** | `WatchLinkClient.kt` | `xianyu/watch_link` 服务端：RFCOMM 客户端/服务端、读线程、已配对设备、连接/断开/发送、配对请求 accept/reject、蓝牙权限检查与事件通知、`notifyNowPlaying` 在后台/未前台时发高优全屏通知拉起 App。 |
| **Android** | `KeepAliveService.kt` | 联动模式前台服务（`connectedDevice` 类型），降低系统回收概率；`onTaskRemoved` 兜底。 |
| **OHOS** | `ohos/entry/src/main/ets/entryability/EntryAbility.ets` | `FlutterAbility` 入口；注册 `xianyu/keep_screen`、`xianyu/keep_alive`、`xianyu/screen_shape`、`xianyu/rotary`、`xianyu/system_nav`、`xianyu/media`；生命周期与通道转发。 |
| **OHOS** | `RotaryDispatcher.ets` | 接收 `onDigitalCrown` 角度，按协议换算后经 `xianyu/rotary` EventSink 分发。 |
| **OHOS** | `WatchLinkDispatcher.ets` | `xianyu/watch_link` 同名方法映射与事件回调；能力探测 `sppSupported`、蓝牙权限、配对/连接/断开/收发。 |
| **OHOS** | `BackDispatcher.ets` | 系统返回信号转发到 Flutter 侧（配合 `RootBackScope`）。 |
| **OHOS** | `pages/Index.ets`、`plugins/GeneratedPluginRegistrant.ets` | Flutter 页面容器与 OHOS 插件注册脚手架。 |
| **vendored** | `third_party/wearable_rotary/` | 表冠插件封装：单例 `xianyu/rotary` EventChannel 广播流（多页面共用，避免重复订阅）。 |
| **vendored** | `third_party/flutter_secure_storage_ohos/` | OHOS 安全存储 `MethodChannel` 原生实现（Android 使用官方 `flutter_secure_storage`）。 |

### 10. 工程结构、依赖与质量门禁

```text
XianYu-Music-Watch/
├─ lib/
│  ├─ main.dart / app.dart              # 启动入口 + 全局 MaterialApp 壳层
│  └─ src/
│     ├─ core/ auth/ link/ player/ effects/ lyrics/ library/ favorites/
│     ├─ home/ sync/ cloud/ plugin/ backup/ update/ i18n/
│     ├─ ui/{account,cloud,common,controller,home,link,local,online,pair,player,settings}/
│     └─ rust/                          # FRB 生成绑定（不手改）
├─ android/                             # Kotlin: MainActivity / WatchLinkClient / KeepAliveService
├─ ohos/                                # ArkTS: EntryAbility / Rotary / WatchLink / BackDispatcher
├─ rust/                                # xianyu_watch 薄壳 FFI crate + core 子模块
├─ test/                                # 22 个测试文件（协议/fixture/设置/备份/回归/安全加固/架构不变量/Widget）
├─ tool/                                # check.ps1 / check.sh / sync_version.dart
├─ scripts/                             # 开发、Gradle Rust hook、OHOS 构建/签名/补丁脚本
├─ third_party/                         # wearable_rotary、flutter_secure_storage_ohos
├─ .github/                             # CI workflow + dependabot
└─ bin/flutter                          # 项目扩展 flutter 命令包装（dev/apk/hap 等，见构建章节）
```

**核心依赖（`pubspec.yaml`）**：

| 能力 | 依赖 |
| --- | --- |
| UI / 状态 | Flutter 3.47（Material 3）、`flutter_riverpod ^2.6.1` |
| 播放与媒体 | `just_audio ^0.9.0`、`audio_session ^0.1.25`、`audio_service ^0.18.18` |
| Rust 桥接 | `flutter_rust_bridge 2.12.0`（精确锁定） + 本地 `rust/` crate |
| 表冠 | `wearable_rotary`（`path: third_party/wearable_rotary`，统一 `xianyu/rotary` 通道） |
| 存储与安全 | `shared_preferences`、`flutter_secure_storage`、OHOS vendor `flutter_secure_storage_ohos`、`crypto`、`encrypt`、`pointycastle` |
| 其他 | `path_provider`、`path`、`permission_handler`、`url_launcher`、`qr_flutter`、`cupertino_icons` |

**规范与质量门禁**：

- `analysis_options.yaml`：在 `flutter_lints` 上启用严格规则（`discarded_futures`、`unawaited_futures`、`use_build_context_synchronously`、`prefer_final_locals`、`prefer_const_constructors`、`directives_ordering`、`lines_longer_than_80_chars`、`cascade_invocations`、`use_colored_box` 等）；排除 `build/`、`android/`、`ios/`、`ohos/`、`third_party/`、`lib/src/rust/**` 等生成/平台/第三方目录。
- **格式化**：`dart format --output=none --set-exit-if-changed lib test tool`；词典数据文件对长行使用 `ignore_for_file: lines_longer_than_80_chars`。
- **静态检查**：`flutter analyze --no-pub` 零问题。
- **测试**：`flutter test --no-pub`，当前 172 个用例全部通过（协议/分片/CRC、Core fixture 对齐、凭据账本、设置读写与分节映射、备份恢复、前端回归、安全加固（重定向脱敏/中继校验/GCM 本地密封/备份 clamp）、架构不变量（禁裸 `as`、直接 `showSnackBar`、同步文件 I/O、静默 catch、分层依赖方向/无环）、Widget/Provider 页面与持久化测试）。新增 Widget 测试在 `test/watch_pages_widget_test.dart`，安全回归在 `test/hardening_regression_test.dart`，规范与分层门禁在 `test/architecture_invariants_test.dart`。
- **安全加固摘要**：迅雷网盘账密登录改由服务端 `thunder_login` 中转（客户端不再内置 `client_secret`，需服务端配置 `THUNDER_CLIENT_SECRET`）；联动 `cloudBind` 下发的云中继地址仅允许 `wss` 且与认证后端同主机；外部链接经 `parseSafeExternalUri` 限制为 `http/https`；Android 明文流量改为媒体/CDN 白名单；`appRequest` 跨源重定向剥离敏感头并拒绝携带请求体的跨域跳转；本地登录 token/网盘凭据使用 AES-256-GCM（`xy2:`，兼容读取历史 `xy1:`）。
- **CI / 本地门禁**：`.github/workflows/ci.yml` 在 Ubuntu 上执行 `flutter pub get` → 格式检查 → `flutter analyze --no-pub` → `flutter test --no-pub`；本地可用 `tool/check.ps1` / `tool/check.sh`（与 CI 一致）。`dependabot.yml` 按月检查 pub 与 GitHub Actions 更新。
- **代码规范约定**：
  - 业务层/UI 层错误统一使用 `AppException`（UI 出口经 `localizeError` 本地化），避免裸 `throw String`；
  - 异步 fire-and-forget 必须显式 `unawaited(...)`，生命周期内定时器/订阅必须在 `dispose`/销毁路径收口；
  - UI 不直接访问 `*Store.instance` 或本地文件 IO，统一通过 provider（如 `cloudCredentialsStoreProvider`、`streamCacheProvider`、`watchBackupStorageProvider`、`watchLogExportProvider`）注入；
  - 颜色统一取 `ui/common/theme_colors.dart` 常量，不在页面散落 `Color(0x...)`；
  - 轻提示统一走 `showWatchToast`；
  - 原先超千行的页面/服务已拆分到同库 part 文件；新增页面/服务按职责拆 part，公共组件抽到 `ui/common/`；
  - JSON 解析统一走 `core/json_parse.dart` 的 `decodeJsonMap` / `decodeJsonList` / `asJsonMap` / `asJsonList` 或带类型检查的读取，避免裸 `as` 强制转换。

---

*更新日期：2026-12-21*

## 官方构建渠道

- 社区自编译（默认）：直接执行 `flutter build apk` / `flutter build hap`，渠道为 `community`，默认账号服务器地址为空，需在应用内填写自部署服务器地址与 API 密钥。
- 官方打包：构建前设置 `XY_BUILD_CHANNEL=official`、`XY_OFFICIAL_API_SECRET`（官方 `API_SECRET`，仅放 CI/本地环境变量，禁止入 Git）、`XY_BUILD_COMMIT`（可选）。环境变量会由 Gradle 钩子传给 Cargo。
