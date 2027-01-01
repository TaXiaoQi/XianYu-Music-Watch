import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:xianyu_client_shared/storage_models.dart';

import '../../auth/auth_provider.dart';
import '../../backup/watch_backup.dart';
import '../../core/app_version.dart';
import '../../core/application_logger.dart';
import '../../core/haptics.dart';
import '../../core/json_parse.dart';
import '../../core/safe_url.dart';
import '../../core/settings.dart';
import '../../core/storage_management_service.dart';
import '../../i18n/i18n.dart';
import '../../library/library_provider.dart';
import '../../link/link_provider.dart';
import '../../player/stream_cache.dart';
import '../../plugin/plugin_provider.dart';
import '../../update/app_update.dart';
import '../cloud/cloud_bind_page.dart';
import '../common/full_dialog.dart';
import '../common/press_scale.dart';
import '../common/rotary_input.dart';
import '../common/stepped_list.dart';
import '../common/theme_colors.dart';
import '../common/watch_fit.dart';
import '../common/watch_toast.dart';
import '../online/plugin_manage_page.dart';
import '../player/play_page_body.dart';
import '../player/quality_label.dart';
import '../update/update_flow.dart';

part 'settings_about_page.dart';
part 'settings_backup_logs.dart';
part 'settings_common_widgets.dart';
part 'settings_library_pages.dart';
part 'settings_playback_pages.dart';
part 'settings_storage_page.dart';

const String kWatchProjectUrl =
    'https://github.com/TaXiaoQi/XianYu-Music-Watch';

/// 设置中心主页。
class SettingsView extends ConsumerWidget {
  const SettingsView({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = context.watchScale();

    final rows = <Widget>[
      _categoryRow(
        s: s,
        color: kAccent,
        icon: Icons.play_circle_rounded,
        title: tr('播放'),
        subtitle: tr('常亮 / 模式 / 音质 / 缓存'),
        onTap: () => Navigator.of(
          context,
        ).push(MaterialPageRoute<void>(builder: (_) => const _PlaybackPage())),
      ),
      _categoryRow(
        s: s,
        color: kCyan,
        icon: Icons.lyrics_rounded,
        title: tr('歌词'),
        subtitle: tr('翻译 / 字号 / 偏移'),
        onTap: () => Navigator.of(
          context,
        ).push(MaterialPageRoute<void>(builder: (_) => const _LyricsPage())),
      ),
      _categoryRow(
        s: s,
        color: kAmber,
        icon: Icons.library_music_rounded,
        title: tr('本地库'),
        subtitle: tr('扫描 / 格式 / 时长'),
        onTap: () => Navigator.of(
          context,
        ).push(MaterialPageRoute<void>(builder: (_) => const _LibraryPage())),
      ),
      _categoryRow(
        s: s,
        color: kTeal,
        icon: Icons.storage_rounded,
        title: tr('存储空间'),
        subtitle: tr('分类缓存清理 / 数据库压缩'),
        onTap: () => Navigator.of(
          context,
        ).push(MaterialPageRoute<void>(builder: (_) => const _StoragePage())),
      ),
      _categoryRow(
        s: s,
        color: kViolet,
        icon: Icons.extension_rounded,
        title: tr('插件'),
        subtitle: _pluginSubtitle(ref),
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute<void>(builder: (_) => const PluginManagePage()),
        ),
      ),
      _categoryRow(
        s: s,
        color: kMint,
        icon: Icons.cloud_rounded,
        title: tr('网盘'),
        subtitle: tr('绑定 / 浏览 / 链接导入'),
        onTap: () => Navigator.of(
          context,
        ).push(MaterialPageRoute<void>(builder: (_) => const CloudBindPage())),
      ),
      _categoryRow(
        s: s,
        color: kSkyBlue,
        icon: Icons.palette_rounded,
        title: tr('外观设置'),
        subtitle: tr('功能页排序'),
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute<void>(builder: (_) => const _AppearancePage()),
        ),
      ),
      _categoryRow(
        s: s,
        color: kOrange,
        icon: Icons.settings_backup_restore_rounded,
        title: tr('备份'),
        subtitle: tr('推送给手机 / 保存到本地'),
        onTap: () => Navigator.of(
          context,
        ).push(MaterialPageRoute<void>(builder: (_) => const _BackupPage())),
      ),
      _categoryRow(
        s: s,
        color: kTeal,
        icon: Icons.article_outlined,
        title: tr('日志'),
        subtitle: tr('推送给手机 / 保存到本地'),
        onTap: () => Navigator.of(
          context,
        ).push(MaterialPageRoute<void>(builder: (_) => const _LogsPage())),
      ),
      _categoryRow(
        s: s,
        color: kBlueIndigo,
        icon: Icons.translate_rounded,
        title: tr('语言'),
        subtitle: _languageLabel(ref),
        onTap: () => Navigator.of(
          context,
        ).push(MaterialPageRoute<void>(builder: (_) => const _LanguagePage())),
      ),
      _categoryRow(
        s: s,
        color: kGreen,
        icon: Icons.info_rounded,
        title: tr('关于'),
        subtitle: tr('v{version} · {name}', {
          'version': kAppVersion,
          'name': tr('弦予音乐 腕上版'),
        }),
        onTap: () => Navigator.of(
          context,
        ).push(MaterialPageRoute<void>(builder: (_) => const _AboutPage())),
      ),
    ];

    return _SteppedPage(title: tr('设置'), rows: rows);
  }

  String _pluginSubtitle(WidgetRef ref) {
    final plugins = ref.watch(pluginManagerProvider).sources;
    if (plugins.isEmpty) return tr('未安装');
    final enabled = plugins.where((p) => p.enabled).length;
    return tr('{enabled}/{total} 个已启用', {
      'enabled': enabled,
      'total': plugins.length,
    });
  }

  String _languageLabel(WidgetRef ref) {
    final v = ref.watch(
      settingsProvider.select((s) => s.valueOrNull?.language ?? 'system'),
    );
    return switch (v) {
      'zhCN' => tr('简体中文'),
      'zhTW' => tr('繁體中文'),
      'en' => 'English',
      _ => tr('跟随系统'),
    };
  }
}
