import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/app_mode.dart';
import '../../core/settings.dart';
import '../../core/watch_fit.dart';
import '../../i18n/i18n.dart';
import '../../link/link_provider.dart';
import '../common/full_dialog.dart';
import '../common/press_scale.dart';
import '../common/stepped_list.dart';
import '../common/theme_colors.dart';
import '../controller/watch_controller_page.dart';
import '../pair/pair_view.dart';

/// 联动首页入口瓦片。
class LinkEntryTile extends ConsumerWidget {
  const LinkEntryTile({
    super.key,
    this.titleColor,
    this.subtitleColor,
    this.backgroundColor,
  });

  final Color? titleColor;
  final Color? subtitleColor;
  final Color? backgroundColor;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = context.watchScale();
    final settings =
        ref.watch(settingsProvider).valueOrNull ?? const AppSettings();
    final link = ref.watch(linkControllerProvider);
    final isStandalone = ref.watch(appModeProvider) == appModeStandalone;

    String subtitle;
    if (!settings.watchLinkageEnabled) {
      subtitle = tr('已关闭');
    } else {
      switch (link.phase) {
        case LinkPhase.connected:
          subtitle = tr('已连接 {name}', {'name': link.pairedName ?? ''});
        case LinkPhase.connecting:
          subtitle = tr('正在连接…');
        case LinkPhase.disconnected:
          if (isStandalone) {
            subtitle = tr('独立模式 · 点击手动连接');
          } else {
            subtitle = link.pairedAddress == null
                ? tr('点此配对手机')
                : tr('未连接，点此连接设备');
          }
      }
    }

    final connected = link.phase == LinkPhase.connected;
    return SteppedTile(
      titleColor: titleColor,
      subtitleColor: subtitleColor,
      backgroundColor: backgroundColor,
      leading: SteppedLeadCircle(
        color: kBlue,
        child: Icon(
          connected ? Icons.watch_rounded : Icons.watch_off_rounded,
          size: 22 * s,
          color: Colors.white,
        ),
      ),
      title: tr('联动'),
      subtitle: subtitle,
      trailing: Icon(
        Icons.chevron_right_rounded,
        size: 22 * s,
        color:
            titleColor?.withValues(alpha: 0.38) ??
            Colors.white.withValues(alpha: 0.38),
      ),
      onTap: () => Navigator.of(
        context,
      ).push(MaterialPageRoute<void>(builder: (_) => const LinkagePage())),
    );
  }
}

/// 联动设备管理/连接页。
class LinkagePage extends ConsumerWidget {
  const LinkagePage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = context.watchScale();
    final settings =
        ref.watch(settingsProvider).valueOrNull ?? const AppSettings();
    final link = ref.watch(linkControllerProvider);
    final isStandalone = ref.watch(appModeProvider) == appModeStandalone;
    final rows = <Widget>[
      _switchRow(
        s: s,
        title: tr('联动'),
        subtitle: !settings.watchLinkageEnabled
            ? tr('已关闭，不自动连接手机')
            : (isStandalone
                  ? tr('独立模式默认不自动连接，点击下方设备手动连接')
                  : tr('连接手机后可远程控制播放')),
        value: settings.watchLinkageEnabled,
        onChanged: (v) =>
            ref.read(settingsProvider.notifier).setWatchLinkageEnabled(v),
      ),
      if (isStandalone) _toLinkModeRow(context, ref, s),
      // 独立模式默认不自动启动联动通道，但允许在此手动连接设备
      ..._linkRows(context, ref, link, s),
    ];
    return Scaffold(
      body: SafeArea(
        child: Stack(
          children: [
            SteppedListView(
              header: PageTitleHeader(tr('联动')),
              headerExtent: 46,
              itemCount: rows.length,
              itemBuilder: (context, i) => rows[i],
            ),
            Positioned(top: 2 * s, left: 2 * s, child: const BackChip()),
          ],
        ),
      ),
    );
  }
}

List<Widget> _linkRows(
  BuildContext context,
  WidgetRef ref,
  LinkState link,
  double s,
) {
  final rows = <Widget>[];
  switch (link.phase) {
    case LinkPhase.connected:
      rows.add(_connectedRow(context, link, s));
    case LinkPhase.connecting:
      rows.add(_connectingRow(context, ref, link, s));
    case LinkPhase.disconnected:
      if (link.pairedAddress != null) {
        rows
          ..add(
            SteppedTile(
              leading: SteppedLeadCircle(
                color: kBlue,
                child: Icon(
                  Icons.watch_off_rounded,
                  size: 22 * s,
                  color: Colors.white,
                ),
              ),
              title: tr('未连接 {name}', {'name': link.pairedName ?? ''}),
              subtitle: tr('点此连接设备'),
              trailing: Icon(
                Icons.chevron_right_rounded,
                size: 22 * s,
                color: Colors.white.withValues(alpha: 0.38),
              ),
              onTap: () {
                unawaited(ref.read(linkControllerProvider.notifier).retry());
              },
            ),
          )
          ..add(
            SteppedTile(
              leading: SteppedLeadCircle(
                color: kGreen,
                child: Icon(
                  Icons.swap_horiz_rounded,
                  size: 22 * s,
                  color: Colors.white,
                ),
              ),
              title: tr('更换设备'),
              subtitle: tr('连接到另一台手机'),
              trailing: Icon(
                Icons.chevron_right_rounded,
                size: 22 * s,
                color: Colors.white.withValues(alpha: 0.38),
              ),
              onTap: () => Navigator.of(
                context,
              ).push(MaterialPageRoute<void>(builder: (_) => const PairView())),
            ),
          );
      } else {
        rows.add(
          SteppedTile(
            leading: SteppedLeadCircle(
              color: kAccent,
              child: Icon(
                Icons.watch_rounded,
                size: 22 * s,
                color: Colors.white,
              ),
            ),
            title: tr('选择设备'),
            subtitle: tr('点击配对连接手机'),
            trailing: Icon(
              Icons.chevron_right_rounded,
              size: 22 * s,
              color: Colors.white.withValues(alpha: 0.38),
            ),
            onTap: () => Navigator.of(
              context,
            ).push(MaterialPageRoute<void>(builder: (_) => const PairView())),
          ),
        );
      }
  }
  return rows;
}

Widget _toLinkModeRow(BuildContext context, WidgetRef ref, double s) {
  return SteppedTile(
    leading: SteppedLeadCircle(
      color: kTealGreen,
      child: Icon(Icons.watch_rounded, size: 22 * s, color: Colors.white),
    ),
    title: tr('切换到联动模式'),
    subtitle: tr('轻量联动 · 立即生效'),
    trailing: Icon(
      Icons.chevron_right_rounded,
      size: 22 * s,
      color: Colors.white.withValues(alpha: 0.38),
    ),
    onTap: () => _switchToLinkMode(context, ref),
  );
}

Future<void> _switchToLinkMode(BuildContext context, WidgetRef ref) async {
  final ok = await showFullConfirm(
    context,
    title: tr('切换到联动模式'),
    message: tr(
      '将进入轻量联动模式。该模式更省电、常驻后台，手机一播放即可'
      '推送到手表；独立播放功能需在联动页切换回来。',
    ),
    okLabel: tr('立即切换'),
  );
  if (ok != true || !context.mounted) return;
  await ref.read(appModeProvider.notifier).change(appModeLink);
}

Widget _connectedRow(BuildContext context, LinkState link, double s) {
  return SteppedTile(
    leading: SteppedLeadCircle(
      color: kTealGreen,
      child: Icon(Icons.watch_rounded, size: 22 * s, color: Colors.white),
    ),
    title: tr('已连接 {name}', {'name': link.pairedName ?? ''}),
    subtitle: link.viaCloud ? tr('云中继 · 点击进入设备管理') : tr('蓝牙连接 · 点击进入设备管理'),
    trailing: Icon(
      Icons.chevron_right_rounded,
      size: 22 * s,
      color: Colors.white.withValues(alpha: 0.38),
    ),
    onTap: () => Navigator.of(
      context,
    ).push(MaterialPageRoute<void>(builder: (_) => const LinkDevicePage())),
  );
}

Widget _connectingRow(
  BuildContext context,
  WidgetRef ref,
  LinkState link,
  double s,
) {
  final controller = ref.read(linkControllerProvider.notifier);
  return SteppedPill(
    child: Padding(
      padding: EdgeInsets.symmetric(horizontal: 3 * s),
      child: Row(
        children: [
          SizedBox(
            width: 20 * s,
            height: 20 * s,
            child: CircularProgressIndicator(strokeWidth: 2 * s),
          ),
          SizedBox(width: 12 * s),
          Expanded(
            child: Text(
              tr('正在连接 {name}', {'name': link.pairedName ?? ''}),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 14 * s),
            ),
          ),
          PressableScale(
            pressScale: 0.88,
            child: TextButton(
              onPressed: () {
                // 独立模式下手动取消连接：停用联动通道，避免回前台又自动重连
                if (ref.read(appModeProvider) == appModeStandalone) {
                  unawaited(controller.deactivate());
                } else {
                  unawaited(controller.disconnectManually());
                }
              },
              style: TextButton.styleFrom(
                padding: EdgeInsets.symmetric(horizontal: 8 * s),
                minimumSize: Size(0, 32 * s),
                textStyle: TextStyle(fontSize: 12 * s),
              ),
              child: Text(tr('取消')),
            ),
          ),
        ],
      ),
    ),
  );
}

/// 联动设备详情页。
class LinkDevicePage extends ConsumerWidget {
  const LinkDevicePage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = context.watchScale();
    final link = ref.watch(linkControllerProvider);
    final controller = ref.read(linkControllerProvider.notifier);
    const accent = kAccent;
    final rows = <Widget>[
      SteppedTile(
        leading: SteppedLeadCircle(
          color: kTealGreen,
          child: Icon(Icons.watch_rounded, size: 22 * s, color: Colors.white),
        ),
        title: tr('已连接 {name}', {'name': link.pairedName ?? ''}),
        subtitle: link.viaCloud ? tr('云中继连接') : tr('蓝牙连接'),
      ),
      SteppedTile(
        leading: SteppedLeadCircle(
          color: kBlue,
          child: Icon(
            Icons.play_circle_rounded,
            size: 22 * s,
            color: Colors.white,
          ),
        ),
        title: tr('播放控制'),
        subtitle: tr('远程控制手机播放'),
        trailing: Icon(
          Icons.chevron_right_rounded,
          size: 22 * s,
          color: Colors.white.withValues(alpha: 0.38),
        ),
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute<void>(builder: (_) => const WatchControllerPage()),
        ),
      ),
      SteppedTile(
        leading: SteppedLeadCircle(
          color: accent,
          child: Icon(
            Icons.link_off_rounded,
            size: 22 * s,
            color: Colors.white,
          ),
        ),
        title: tr('断开连接'),
        subtitle: tr('停止联动并回到未连接'),
        trailing: Icon(
          Icons.chevron_right_rounded,
          size: 22 * s,
          color: Colors.white.withValues(alpha: 0.38),
        ),
        onTap: () async {
          // 独立模式下手动断开：同时停用联动通道，之后不再自动重连（除非再次手动连接）
          if (ref.read(appModeProvider) == appModeStandalone) {
            await controller.deactivate();
          } else {
            await controller.disconnectManually();
          }
          if (context.mounted) Navigator.of(context).maybePop();
        },
      ),
      SteppedTile(
        leading: SteppedLeadCircle(
          color: kGreen,
          child: Icon(
            Icons.swap_horiz_rounded,
            size: 22 * s,
            color: Colors.white,
          ),
        ),
        title: tr('更换设备'),
        subtitle: tr('连接到另一台手机'),
        trailing: Icon(
          Icons.chevron_right_rounded,
          size: 22 * s,
          color: Colors.white.withValues(alpha: 0.38),
        ),
        onTap: () => Navigator.of(
          context,
        ).push(MaterialPageRoute<void>(builder: (_) => const PairView())),
      ),
    ];
    return Scaffold(
      body: SafeArea(
        child: Stack(
          children: [
            SteppedListView(
              header: PageTitleHeader(tr('联动')),
              headerExtent: 46,
              itemCount: rows.length,
              itemBuilder: (context, i) => rows[i],
            ),
            Positioned(top: 2 * s, left: 2 * s, child: const BackChip()),
          ],
        ),
      ),
    );
  }
}

Widget _switchRow({
  required double s,
  required String title,
  required String subtitle,
  required bool value,
  required ValueChanged<bool> onChanged,
}) {
  return SteppedPill(
    child: Padding(
      padding: EdgeInsets.symmetric(horizontal: 3 * s),
      child: Row(
        children: [
          Padding(
            padding: EdgeInsets.only(left: 4 * s),
            child: SteppedLeadCircle(
              color: kAccent,
              child: Icon(
                Icons.sync_alt_rounded,
                size: 20 * s,
                color: Colors.white,
              ),
            ),
          ),
          SizedBox(width: 12 * s),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 16 * s,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                SizedBox(height: 2 * s),
                Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11.5 * s,
                    color: Colors.white.withValues(alpha: 0.5),
                  ),
                ),
              ],
            ),
          ),
          SizedBox(
            width: 48 * s,
            child: Switch(
              value: value,
              activeThumbColor: kAccent,
              onChanged: onChanged,
            ),
          ),
        ],
      ),
    ),
  );
}
