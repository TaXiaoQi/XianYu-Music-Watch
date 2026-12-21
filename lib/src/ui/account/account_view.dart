import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../auth/auth_provider.dart';
import '../../core/application_logger.dart';
import '../../core/watch_fit.dart';
import '../../i18n/i18n.dart';
import '../../player/listen_stats.dart';
import '../../sync/sync_provider.dart';
import '../common/full_dialog.dart';
import '../common/rotary_input.dart';
import '../common/stepped_list.dart';
import '../common/theme_colors.dart';

part 'account_avatar.dart';
part 'account_password_login.dart';
part 'account_qr_login.dart';
part 'account_stats_sync.dart';

/// 账号页（登录、身份、听歌统计与同步中心）。
class AccountView extends ConsumerStatefulWidget {
  const AccountView({super.key});

  @override
  ConsumerState<AccountView> createState() => _AccountViewState();
}

class _AccountViewState extends ConsumerState<AccountView> {
  bool _passwordMode = false;

  /// 扫码登录页是本页唯一的裸 ListView（登录态/密码登录走 SteppedListView，
  /// 表冠滚动由其内建处理），这里单独接表冠。
  final ScrollController _qrScroll = ScrollController();
  late final RotaryScroller _rotary;

  @override
  void initState() {
    super.initState();
    // 表冠旋转滚动扫码页：未登录/密码态下 _qrScroll 无挂载（hasClients=false），事件自然忽略。
    _rotary = RotaryScroller(
      controller: _qrScroll,
      shouldHandle: () => mounted && ModalRoute.of(context)?.isCurrent == true,
    )..attach();
  }

  @override
  void dispose() {
    _rotary.dispose();
    _qrScroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watchScale();
    final auth = ref.watch(authProvider);

    if (auth.sessionExpired) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (!ref.read(authProvider).sessionExpired) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(tr('登录已过期，请重新登录')),
            duration: const Duration(seconds: 2),
          ),
        );
        ref.read(authProvider.notifier).consumeSessionExpired();
      });
    }

    return Scaffold(
      body: SafeArea(
        child: auth.isLoggedIn
            ? SteppedListView(
                itemCount: 5,
                header: PageTitleHeader(tr('账号'), showBack: true),
                rowExtent: (i) => const [96.0, 100.0, 178.0, 48.0, 42.0][i],
                itemBuilder: (context, i) => switch (i) {
                  0 => _identityCard(auth.user!),
                  1 => const _ListenStatsCard(),
                  2 => const _SyncCard(),
                  3 => _logoutButton(),
                  _ => _deleteAccountButton(),
                },
              )
            : AnimatedSwitcher(
                duration: const Duration(milliseconds: 180),
                switchInCurve: Curves.easeOut,
                switchOutCurve: Curves.easeIn,
                child: _passwordMode
                    ? _PasswordLoginForm(
                        key: const ValueKey('pwd'),
                        onSwitchMode: () =>
                            setState(() => _passwordMode = false),
                      )
                    : ListView(
                        key: const ValueKey('qr'),
                        controller: _qrScroll,
                        padding: EdgeInsets.symmetric(
                          horizontal: 22 * s,
                          vertical: 6 * s,
                        ),
                        children: [
                          Row(
                            children: [
                              const BackButton(),
                              SizedBox(width: 4 * s),
                              Text(
                                tr('账号'),
                                style: TextStyle(
                                  fontSize: 15 * s,
                                  fontWeight: FontWeight.w700,
                                  color: Colors.white.withValues(alpha: 0.9),
                                ),
                              ),
                            ],
                          ),
                          SizedBox(height: 10 * s),
                          _QrLoginPanel(
                            key: const ValueKey('qrContent'),
                            auth: auth,
                          ),
                          SizedBox(height: 12 * s),
                          TextButton(
                            onPressed: () =>
                                setState(() => _passwordMode = true),
                            child: Text(
                              tr('使用密码登录'),
                              style: TextStyle(
                                fontSize: 12 * s,
                                color: kAccentSoft,
                              ),
                            ),
                          ),
                        ],
                      ),
              ),
      ),
    );
  }

  Widget _identityCard(AuthUser user) {
    final avatar = _AvatarImage.of(user.avatar);
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        CircleAvatar(
          radius: 24 * _identityS,
          backgroundColor: kAccent,
          backgroundImage: avatar,
          child: avatar == null
              ? Icon(
                  Icons.person_rounded,
                  size: 24 * _identityS,
                  color: Colors.white,
                )
              : null,
        ),
        SizedBox(height: 6 * _identityS),
        Text(
          user.nickname.isNotEmpty ? user.nickname : user.username,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 14 * _identityS,
            fontWeight: FontWeight.w700,
          ),
        ),
        SizedBox(height: 2 * _identityS),
        Text(
          tr('弦予号 {id}', {'id': user.ciyuanxiId ?? user.username}),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 10 * _identityS,
            color: Colors.white.withValues(alpha: 0.55),
          ),
        ),
        if (user.email.isNotEmpty)
          Text(
            user.email,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 9.5 * _identityS,
              color: Colors.white.withValues(alpha: 0.4),
            ),
          ),
      ],
    );
  }

  double get _identityS => context.watchScale();

  Widget _logoutButton() {
    final s = context.watchScale();
    return Center(
      child: OutlinedButton.icon(
        onPressed: () async {
          await ref.read(authProvider.notifier).logout();
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(tr('已退出登录')),
                duration: const Duration(seconds: 1),
              ),
            );
          }
        },
        style: OutlinedButton.styleFrom(
          foregroundColor: kAccent,
          side: const BorderSide(color: kAccent),
          padding: EdgeInsets.symmetric(horizontal: 22 * s, vertical: 6 * s),
        ),
        icon: Icon(Icons.logout_rounded, size: 16 * s),
        label: Text(tr('退出登录'), style: TextStyle(fontSize: 13 * s)),
      ),
    );
  }

  Widget _deleteAccountButton() {
    final s = context.watchScale();
    return Center(
      child: TextButton(
        onPressed: _showDeleteAccountGuide,
        child: Text(
          tr('注销账号'),
          style: TextStyle(
            fontSize: 11 * s,
            color: Colors.white.withValues(alpha: 0.45),
          ),
        ),
      ),
    );
  }

  void _showDeleteAccountGuide() {
    unawaited(
      showFullConfirm(
        context,
        title: tr('注销账号'),
        message: tr(
          '注销需密码和邮箱验证码双重确认，请到手机端或桌面端操作：\n\n手机端 · 账号页 → 注销账号\n桌面端 · 账号设置 → 注销账号',
        ),
        okLabel: tr('知道了'),
        okOnly: true,
      ),
    );
  }
}
