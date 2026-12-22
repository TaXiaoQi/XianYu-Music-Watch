import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/app_mode.dart';
import '../i18n/i18n.dart';
import '../ui/common/full_dialog.dart';
import '../ui/common/stepped_list.dart';
import '../ui/common/theme_colors.dart';
import '../ui/common/watch_fit.dart';
import '../ui/controller/watch_controller_page.dart';
import '../ui/link/link_page.dart';

/// 联动模式主壳。
class LinkageShell extends ConsumerStatefulWidget {
  const LinkageShell({super.key});

  @override
  ConsumerState<LinkageShell> createState() => _LinkageHomeState();
}

class _LinkageHomeState extends ConsumerState<LinkageShell> {
  Future<void> _toStandalone() async {
    final ok = await showFullConfirm(
      context,
      title: tr('切换到独立模式'),
      message: tr(
        '将停止联动并进入完整的独立音乐服务。当前手机联动会话会被'
        '中断。',
      ),
      okLabel: tr('立即切换'),
    );
    if (ok != true || !mounted) return;
    await ref.read(appModeProvider.notifier).change(appModeStandalone);
  }

  Widget _functionPage({required bool Function() isCurrent}) {
    final s = context.watchScale();
    return ColoredBox(
      color: kBackgroundDark,
      child: SafeArea(
        child: SteppedListView(
          header: PageTitleHeader(tr('联动')),
          headerExtent: 46,
          rotaryGuard: isCurrent,
          itemCount: 2,
          itemBuilder: (context, i) {
            if (i == 0) return const LinkEntryTile();
            return SteppedTile(
              leading: SteppedLeadCircle(
                color: kAccent,
                child: Icon(
                  Icons.rocket_launch_rounded,
                  size: 22 * s,
                  color: Colors.white,
                ),
              ),
              title: tr('启动独立模式'),
              subtitle: tr('完整独立播放 · 立即生效'),
              trailing: Icon(
                Icons.chevron_right_rounded,
                size: 22 * s,
                color: Colors.white.withValues(alpha: 0.38),
              ),
              onTap: _toStandalone,
            );
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return WatchControllerPage(isRootHome: true, frontBuilder: _functionPage);
  }
}
