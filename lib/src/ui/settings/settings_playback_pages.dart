part of 'settings_view.dart';

/// 语言设置：标准阶梯列表 + 选择行（替代原自绘弹窗选项列表）
class _LanguagePage extends ConsumerWidget {
  const _LanguagePage();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings =
        ref.watch(settingsProvider).valueOrNull ?? const AppSettings();
    final options = <(String, String)>[
      ('system', tr('跟随系统')),
      ('zhCN', tr('简体中文')),
      ('zhTW', tr('繁體中文')),
      ('en', 'English'),
    ];
    return _SteppedPage(
      title: tr('语言'),
      rows: [
        for (final (value, label) in options)
          _SettingsChoiceRow(
            title: label,
            selected: settings.language == value,
            onTap: () {
              unawaited(Haptics.tick());
              unawaited(ref.read(settingsProvider.notifier).setLanguage(value));
            },
          ),
      ],
    );
  }
}

class _PlaybackPage extends ConsumerWidget {
  const _PlaybackPage();

  static List<String> _playModeLabels() => [tr('顺序循环'), tr('单曲循环'), tr('随机播放')];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = context.watchScale();
    final settings =
        ref.watch(settingsProvider).valueOrNull ?? const AppSettings();
    return _SteppedPage(
      title: tr('播放'),
      rows: [
        _switchRow(
          s: s,
          title: tr('保持屏幕常亮'),
          subtitle: tr('播放时屏幕不自动熄灭'),
          value: settings.keepScreenOn,
          onChanged: (v) =>
              ref.read(settingsProvider.notifier).setKeepScreenOn(v),
        ),
        _switchRow(
          s: s,
          title: tr('被打断后自动恢复'),
          subtitle: tr('来电、导航语音等临时打断结束后自动继续'),
          value: settings.autoResumeAfterInterruption,
          onChanged: (v) => ref
              .read(settingsProvider.notifier)
              .setAutoResumeAfterInterruption(v),
        ),
        _switchRow(
          s: s,
          title: tr('显示真实音质体积'),
          subtitle: tr('开启后每首歌对音源多发约 5~8 次请求，可能触发限流；关闭时仅按需解析，体积显示插件自报值'),
          value: settings.showRealQualitySizes,
          onChanged: (v) =>
              ref.read(settingsProvider.notifier).setShowRealQualitySizes(v),
        ),
        _actionRow(
          s: s,
          icon: Icon(Icons.volume_up_rounded, size: 24 * s),
          title: tr('默认音量'),
          subtitle: tr('新会话起始音量，表冠可随时微调'),
          trailing: Text(
            '${(settings.volume.clamp(0.0, 1.0) * 100).round()}%',
            style: TextStyle(
              fontSize: 12 * s,
              color: Colors.white.withValues(alpha: 0.7),
            ),
          ),
          onTap: () => _openDefaultVolume(context, ref, settings),
        ),
        _actionRow(
          s: s,
          icon: Icon(Icons.repeat_rounded, size: 24 * s),
          title: tr('播放模式'),
          trailing: Text(
            _playModeLabels()[settings.playMode.clamp(0, 2)],
            style: TextStyle(
              fontSize: 12 * s,
              color: Colors.white.withValues(alpha: 0.7),
            ),
          ),
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(builder: (_) => const _PlayModePage()),
          ),
        ),
        _actionRow(
          s: s,
          icon: Icon(Icons.high_quality_rounded, size: 24 * s),
          title: tr('音质偏好'),
          subtitle: tr('在线播放音质'),
          trailing: Text(
            qualityLabel(settings.onlineQuality),
            style: TextStyle(
              fontSize: 12 * s,
              color: Colors.white.withValues(alpha: 0.7),
            ),
          ),
          onTap: () => Navigator.of(
            context,
          ).push(MaterialPageRoute<void>(builder: (_) => const _QualityPage())),
        ),
        _actionRow(
          s: s,
          icon: Icon(Icons.speed_rounded, size: 24 * s),
          title: tr('播放倍速'),
          subtitle: tr('独立播放生效，联动由手机端自控'),
          trailing: Text(
            '${_speedLabel(settings.playbackSpeed)}x',
            style: TextStyle(
              fontSize: 12 * s,
              color: Colors.white.withValues(alpha: 0.7),
            ),
          ),
          onTap: () => Navigator.of(
            context,
          ).push(MaterialPageRoute<void>(builder: (_) => const _SpeedPage())),
        ),
        _actionRow(
          s: s,
          icon: Icon(Icons.swap_horiz_rounded, size: 24 * s),
          title: tr('起播失败'),
          subtitle: tr('在线歌曲起播失败时的处理'),
          trailing: Text(
            switch (settings.onlineFailureBehavior) {
              'autoswitch' => tr('自动换源'),
              'skip' => tr('跳到下一首'),
              _ => tr('停止'),
            },
            style: TextStyle(
              fontSize: 12 * s,
              color: Colors.white.withValues(alpha: 0.7),
            ),
          ),
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => const _FailureBehaviorPage(),
            ),
          ),
        ),
        _actionRow(
          s: s,
          icon: Icon(Icons.save_alt_rounded, size: 24 * s),
          title: tr('流缓存'),
          subtitle: tr('在线播放边下边存，重播秒开'),
          trailing: Text(
            settings.streamCacheSizeMB <= 0
                ? tr('关闭')
                : '${settings.streamCacheSizeMB} MB',
            style: TextStyle(
              fontSize: 12 * s,
              color: Colors.white.withValues(alpha: 0.7),
            ),
          ),
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(builder: (_) => const _StreamCachePage()),
          ),
        ),
        _actionRow(
          s: s,
          icon: Icon(Icons.cleaning_services_rounded, size: 24 * s),
          title: tr('清除流缓存'),
          subtitle: tr('删除已缓存的在线音频'),
          onTap: () =>
              _clearStreamCache(context, ref.read(streamCacheProvider)),
        ),
      ],
    );
  }

  static String _speedLabel(double v) =>
      v == v.truncateToDouble() ? v.toStringAsFixed(1) : v.toString();
}

/// 默认音量：直接复用播放页的音量调节页（PlayerVolumePage）。
/// 拖动回调按播放页同款 250ms 防抖写入（_save 为全量落盘，逐帧写太重），
/// 关页时补写最终值，保证最后一次调整不丢。
Future<void> _openDefaultVolume(
  BuildContext context,
  WidgetRef ref,
  AppSettings settings,
) async {
  final notifier = ref.read(settingsProvider.notifier);
  Timer? saveTimer;
  double? pending;
  await Navigator.of(context).push<void>(
    MaterialPageRoute<void>(
      builder: (_) => PlayerVolumePage(
        initial: settings.volume.clamp(0.0, 1.0),
        onChanged: (v) {
          pending = v;
          saveTimer?.cancel();
          saveTimer = Timer(const Duration(milliseconds: 250), () {
            unawaited(notifier.setVolume(v));
          });
        },
      ),
    ),
  );
  saveTimer?.cancel();
  final last = pending;
  if (last != null) {
    await notifier.setVolume(last);
  }
}

/// 播放模式：标准阶梯列表 + 选择行（替代原自绘弹窗选项列表）
class _PlayModePage extends ConsumerWidget {
  const _PlayModePage();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings =
        ref.watch(settingsProvider).valueOrNull ?? const AppSettings();
    final labels = _PlaybackPage._playModeLabels();
    return _SteppedPage(
      title: tr('播放模式'),
      rows: [
        for (var i = 0; i < labels.length; i++)
          _SettingsChoiceRow(
            title: labels[i],
            selected: settings.playMode.clamp(0, 2) == i,
            onTap: () {
              unawaited(Haptics.tick());
              unawaited(ref.read(settingsProvider.notifier).setPlayMode(i));
            },
          ),
      ],
    );
  }
}

/// 音质偏好：标准阶梯列表 + 选择行（替代原自绘弹窗选项列表）
class _QualityPage extends ConsumerWidget {
  const _QualityPage();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings =
        ref.watch(settingsProvider).valueOrNull ?? const AppSettings();
    // 与移动端设置页同款 12 档（kQualityLadder 全梯）
    return _SteppedPage(
      title: tr('在线音质'),
      rows: [
        for (final (value, label) in const [
          ('mgg', '低清 · 96k 极速试听'),
          ('128k', '普通 · 128kbps'),
          ('192k', '中等 · 192kbps'),
          ('320k', 'HQ · 高品质 320k'),
          ('flac', 'SQ · 无损 FLAC'),
          ('flac24bit', 'Hi-Res · FLAC 24bit'),
          ('hires', '高解析度 · Hi-Res'),
          ('vinyl', '黑胶音色 · 无损'),
          ('dolby', '杜比全景声'),
          ('dts', 'DTS音质'),
          ('atmos', '臻品音质 · 立体空间声场'),
          ('atmos_plus', '臻品全景声'),
          ('atmos_pro', '臻品全景声 916'),
          ('master', '臻品母带'),
        ])
          _SettingsChoiceRow(
            title: tr(label),
            selected: settings.onlineQuality == value,
            onTap: () {
              unawaited(Haptics.tick());
              unawaited(
                ref.read(settingsProvider.notifier).setOnlineQuality(value),
              );
            },
          ),
      ],
    );
  }
}

/// 播放倍速：标准阶梯列表 + 选择行（替代原自绘弹窗选项列表）
class _SpeedPage extends ConsumerWidget {
  const _SpeedPage();

  static const List<double> _steps = [0.75, 1.0, 1.25, 1.5, 2.0];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings =
        ref.watch(settingsProvider).valueOrNull ?? const AppSettings();
    return _SteppedPage(
      title: tr('播放倍速'),
      rows: [
        for (final step in _steps)
          _SettingsChoiceRow(
            title: '${_PlaybackPage._speedLabel(step)}x',
            selected: settings.playbackSpeed == step,
            onTap: () {
              unawaited(Haptics.tick());
              unawaited(
                ref.read(settingsProvider.notifier).setPlaybackSpeed(step),
              );
            },
          ),
      ],
    );
  }
}

class _LyricsPage extends ConsumerWidget {
  const _LyricsPage();

  static List<String> _fontSizeLabels() => [
    tr('小'),
    tr('标准'),
    tr('大'),
    tr('特大'),
  ];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = context.watchScale();
    final settings =
        ref.watch(settingsProvider).valueOrNull ?? const AppSettings();
    return _SteppedPage(
      title: tr('歌词'),
      rows: [
        _switchRow(
          s: s,
          title: tr('显示翻译'),
          subtitle: tr('外语歌词下方显示译文行'),
          value: settings.showLyricsTranslation,
          onChanged: (v) =>
              ref.read(settingsProvider.notifier).setShowLyricsTranslation(v),
        ),
        _actionRow(
          s: s,
          icon: Icon(Icons.format_size_rounded, size: 24 * s),
          title: tr('歌词字号'),
          trailing: Text(
            _fontSizeLabels()[settings.lyricFontSize.clamp(0, 3)],
            style: TextStyle(
              fontSize: 12 * s,
              color: Colors.white.withValues(alpha: 0.7),
            ),
          ),
          onTap: () => _pickLyricFontSize(context, settings),
        ),
        _actionRow(
          s: s,
          icon: Icon(Icons.schedule_rounded, size: 24 * s),
          title: tr('同步偏移'),
          subtitle: tr('蓝牙耳机延迟时可整体校准'),
          trailing: Text(
            _offsetLabel(settings.lyricOffsetMs),
            style: TextStyle(
              fontSize: 12 * s,
              color: Colors.white.withValues(alpha: 0.7),
            ),
          ),
          onTap: () => _pickLyricOffset(context, settings),
        ),
      ],
    );
  }

  static String _offsetLabel(int v) => v > 0
      ? '+$v ms'
      : v < 0
      ? '$v ms'
      : '0 ms';
}

Future<void> _pickLyricFontSize(BuildContext context, AppSettings s) async {
  final container = ProviderScope.containerOf(context, listen: false);
  final labels = _LyricsPage._fontSizeLabels();
  final v = await showFullPicker<int>(
    context,
    title: tr('歌词字号'),
    current: s.lyricFontSize,
    options: [for (var i = 0; i < labels.length; i++) (i, labels[i])],
  );
  if (v != null) {
    await container.read(settingsProvider.notifier).setLyricFontSize(v);
  }
}

Future<void> _pickLyricOffset(BuildContext context, AppSettings s) async {
  final container = ProviderScope.containerOf(context, listen: false);
  final value = s.lyricOffsetMs.toDouble();
  final ok = await showFullSlider(
    context,
    title: tr('同步偏移'),
    initial: value,
    min: -100,
    max: 100,
    divisions: 40,
    label: (v) => v.round() > 0
        ? '+${v.round()} ms'
        : v.round() < 0
        ? '${v.round()} ms'
        : '0 ms',
    hint: tr('正=歌词更晚，负=歌词更早'),
  );
  if (ok != null) {
    await container
        .read(settingsProvider.notifier)
        .setLyricOffsetMs(ok.round());
  }
}

/// 起播失败行为：标准阶梯列表 + 选择行（替代原自绘弹窗选项列表）
class _FailureBehaviorPage extends ConsumerWidget {
  const _FailureBehaviorPage();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings =
        ref.watch(settingsProvider).valueOrNull ?? const AppSettings();
    return _SteppedPage(
      title: tr('起播失败'),
      rows: [
        for (final (value, label) in [
          ('autoswitch', tr('自动换源')),
          ('skip', tr('跳到下一首')),
          ('stop', tr('停止播放')),
        ])
          _SettingsChoiceRow(
            title: label,
            selected: settings.onlineFailureBehavior == value,
            onTap: () {
              unawaited(Haptics.tick());
              unawaited(
                ref
                    .read(settingsProvider.notifier)
                    .setOnlineFailureBehavior(value),
              );
            },
          ),
      ],
    );
  }
}

/// 流缓存上限：标准阶梯列表 + 选择行（替代原自绘弹窗选项列表）
class _StreamCachePage extends ConsumerWidget {
  const _StreamCachePage();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings =
        ref.watch(settingsProvider).valueOrNull ?? const AppSettings();
    return _SteppedPage(
      title: tr('流缓存'),
      rows: [
        for (final (value, label) in [
          (0, tr('关闭')),
          (100, tr('{n} MB', {'n': 100})),
          (200, tr('{n} MB', {'n': 200})),
          (500, tr('{n} MB', {'n': 500})),
        ])
          _SettingsChoiceRow(
            title: label,
            selected: settings.streamCacheSizeMB == value,
            onTap: () {
              unawaited(Haptics.tick());
              unawaited(
                ref.read(settingsProvider.notifier).setStreamCacheSizeMB(value),
              );
            },
          ),
      ],
    );
  }
}

Future<void> _clearStreamCache(BuildContext context, StreamCache cache) async {
  int sizeMB;
  try {
    sizeMB = (await cache.sizeBytes() / 1048576).round();
    await cache.clearAll();
  } catch (e) {
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(tr('清除失败：{e}', {'e': localizeError(e)})),
        duration: const Duration(seconds: 2),
      ),
    );
    return;
  }
  if (!context.mounted) return;
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      content: Text(
        sizeMB > 0 ? tr('已清除 {n}MB 缓存', {'n': sizeMB}) : tr('缓存为空'),
      ),
      duration: const Duration(seconds: 1),
    ),
  );
}
