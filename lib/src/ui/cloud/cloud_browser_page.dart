import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../cloud/cloud_credentials_store.dart';
import '../../cloud/cloud_provider.dart';
import '../../cloud/cloud_registry.dart';
import '../../cloud/cloud_types.dart';
import '../../core/watch_fit.dart';
import '../../i18n/i18n.dart';
import '../../player/player_provider.dart';
import '../common/full_dialog.dart';
import '../common/rotary_input.dart';
import '../common/theme_colors.dart';
import '../common/watch_toast.dart';
import '../local/local_music_hub.dart' show openHubPlayer;

/// 网盘浏览页：目录浏览 + 点播音频文件（手表小屏排布）。
///
/// 路径语义各盘不同（fid / 真实路径 / folderId），导航键取
/// 「条目 path 非空且不等于当前目录时用 path，否则用 id」——覆盖
/// path 型盘（百度）与 id 型盘（其余）两种声明。
class CloudBrowserPage extends ConsumerStatefulWidget {
  const CloudBrowserPage({super.key, required this.providerId, this.accountId});

  final String providerId;

  /// 指定账号 id；缺省取该盘第一个已绑定账号。
  final String? accountId;

  @override
  ConsumerState<CloudBrowserPage> createState() => _CloudBrowserPageState();
}

class _Crumb {
  const _Crumb(this.path, this.name);
  final String path;
  final String name;
}

class _CloudBrowserPageState extends ConsumerState<CloudBrowserPage> {
  late final CloudProvider _provider;
  List<CloudAccount> _accounts = const [];
  String? _accountId;
  bool _noAccount = false;

  final List<_Crumb> _stack = [];
  List<CloudFile> _files = const [];
  String? _cursor;
  bool _loading = true;
  bool _appending = false;
  bool _starting = false;

  /// 加载代次：切换目录/账号后自增，旧请求回来时据此丢弃，避免污染新目录状态
  int _loadSeq = 0;

  final ScrollController _scroll = ScrollController();
  late final RotaryScroller _rotary;

  @override
  void initState() {
    super.initState();
    _provider = requireCloudProvider(widget.providerId);
    _rotary = RotaryScroller(
      controller: _scroll,
      shouldHandle: () => mounted && ModalRoute.of(context)?.isCurrent == true,
    )..attach();
    unawaited(_init());
  }

  @override
  void dispose() {
    _rotary.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _init() async {
    List<CloudAccount> accounts;
    try {
      accounts = await ref
          .read(cloudCredentialsStoreProvider)
          .accountsFor(_provider.id);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _noAccount = true;
      });
      showWatchToast(
        context,
        e is CloudException ? localizeMessage(e.message) : tr('目录加载失败'),
      );
      return;
    }
    if (!mounted) return;
    if (accounts.isEmpty) {
      setState(() {
        _noAccount = true;
        _loading = false;
      });
      return;
    }
    final id = widget.accountId ?? accounts.first.accountId;
    // 传入账号已解绑时回退第一个
    final valid = accounts.any((a) => a.accountId == id)
        ? id
        : accounts.first.accountId;
    setState(() {
      _accounts = accounts;
      _accountId = valid;
      _stack
        ..clear()
        ..add(_Crumb(_provider.rootPath, tr('全部文件')));
    });
    unawaited(_load());
  }

  Future<Map<String, String>> _cred() async {
    final id = _accountId;
    if (id != null) {
      final cred = await ref
          .read(cloudCredentialsStoreProvider)
          .credFor(_provider.id, id);
      if (cred != null) return cred;
    }
    final sole = await ref
        .read(cloudCredentialsStoreProvider)
        .soleCredFor(_provider.id);
    return sole ?? const {};
  }

  /// 进入子目录：path 型盘条目携带绝对路径，id 型盘回退用 id。
  void _enter(CloudFile dir) {
    final cur = _stack.last.path;
    final path = dir.path;
    final next = (path != null && path.isNotEmpty && path != cur)
        ? path
        : dir.id;
    setState(() => _stack.add(_Crumb(next, dir.name)));
    unawaited(_load());
  }

  void _jumpTo(int index) {
    if (index == _stack.length - 1) return;
    setState(() => _stack.removeRange(index + 1, _stack.length));
    unawaited(_load());
  }

  Future<void> _load({bool more = false}) async {
    if (more && (_cursor == null || _appending)) return;
    if (_stack.isEmpty || !mounted) return;
    final path = _stack.last.path;
    final cursor = more ? _cursor : null;
    final seq = ++_loadSeq;
    setState(() {
      if (more) {
        _appending = true;
      } else {
        _loading = true;
        _files = const [];
        _cursor = null;
        // 新目录/账号的整页加载会把在途的「加载更多」作废，这里一并复位，
        // 否则旧请求被代次丢弃后 _appending 永远为 true
        _appending = false;
      }
    });
    try {
      final cred = await _cred();
      final r = await _provider.listDir(cred, path, cursor: cursor);
      if (!mounted || seq != _loadSeq) return;
      setState(() {
        _files = more ? [..._files, ...r.files] : r.files;
        _cursor = r.nextCursor;
        _loading = false;
        _appending = false;
      });
    } catch (e) {
      if (!mounted || seq != _loadSeq) return;
      setState(() {
        _loading = false;
        _appending = false;
      });
      showWatchToast(
        context,
        e is CloudException ? localizeMessage(e.message) : tr('目录加载失败'),
      );
    }
  }

  Future<void> _switchAccount(String id) async {
    if (id == _accountId) return;
    setState(() {
      _accountId = id;
      _stack
        ..clear()
        ..add(_Crumb(_provider.rootPath, tr('全部文件')));
    });
    unawaited(_load());
  }

  String _sizeText(int size) {
    if (size <= 0) return '';
    if (size < 1024 * 1024) return '${(size / 1024).toStringAsFixed(0)} KB';
    if (size < 1024 * 1024 * 1024) {
      return '${(size / 1024 / 1024).toStringAsFixed(1)} MB';
    }
    return '${(size / 1024 / 1024 / 1024).toStringAsFixed(2)} GB';
  }

  Future<void> _play(CloudFile f) async {
    if (_starting) return;
    CloudAccount? account;
    for (final a in _accounts) {
      if (a.accountId == _accountId) {
        account = a;
        break;
      }
    }
    if (account == null) {
      showWatchToast(context, tr('网盘账号未绑定或已失效'));
      return;
    }
    final ctx = CloudPlayContext(
      provider: _provider.id,
      accountId: account.accountId,
      file: f,
    );
    _starting = true;
    try {
      await ref.read(playerProvider.notifier).playQueue([
        cloudPlayQueueItem(ctx, artist: tr(_provider.displayName)),
      ]);
      if (!mounted) return;
      openHubPlayer(context);
    } catch (e) {
      if (!mounted) return;
      showWatchToast(context, tr('播放失败：{e}', {'e': localizeError(e)}));
    } finally {
      _starting = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watchScale();
    return Scaffold(
      body: SafeArea(
        child: Stack(
          children: [
            Column(
              children: [
                Padding(
                  padding: EdgeInsets.symmetric(
                    horizontal: 10 * s,
                    vertical: 2 * s,
                  ),
                  child: Row(
                    children: [
                      const BackButton(),
                      SizedBox(width: 4 * s),
                      Expanded(
                        child: Text(
                          tr(_provider.displayName),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 15 * s,
                            fontWeight: FontWeight.w700,
                            color: Colors.white.withValues(alpha: 0.9),
                          ),
                        ),
                      ),
                      if (_accounts.length > 1)
                        IconButton(
                          onPressed: _pickAccount,
                          visualDensity: VisualDensity.compact,
                          padding: EdgeInsets.all(6 * s),
                          constraints: BoxConstraints(
                            minWidth: 32 * s,
                            minHeight: 32 * s,
                          ),
                          icon: Icon(
                            Icons.switch_account_rounded,
                            size: 19 * s,
                            color: kAccentSoft,
                          ),
                          tooltip: tr('切换账号'),
                        ),
                    ],
                  ),
                ),
                _breadcrumb(s),
                Expanded(child: _list(s)),
              ],
            ),
            if (_noAccount) _noAccountView(s),
          ],
        ),
      ),
    );
  }

  Future<void> _pickAccount() async {
    final picked = await showFullPicker<String>(
      context,
      title: tr('切换账号'),
      options: [
        for (final a in _accounts)
          (a.accountId, a.nickname.isEmpty ? a.accountId : a.nickname),
      ],
      current: _accountId,
    );
    if (picked != null) unawaited(_switchAccount(picked));
  }

  Widget _breadcrumb(double s) {
    return SizedBox(
      height: 26 * s,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: EdgeInsets.symmetric(horizontal: 14 * s),
        shrinkWrap: true,
        children: [
          Center(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (var i = 0; i < _stack.length; i++) ...[
                  if (i > 0)
                    Icon(
                      Icons.chevron_right_rounded,
                      size: 13 * s,
                      color: Colors.white.withValues(alpha: 0.4),
                    ),
                  GestureDetector(
                    onTap: () => _jumpTo(i),
                    child: Text(
                      _stack[i].name,
                      style: TextStyle(
                        fontSize: 11.5 * s,
                        fontWeight: i == _stack.length - 1
                            ? FontWeight.w600
                            : FontWeight.w400,
                        color: i == _stack.length - 1
                            ? Colors.white.withValues(alpha: 0.9)
                            : kAccentSoft,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _list(double s) {
    if (_loading) {
      return Center(
        child: CircularProgressIndicator(strokeWidth: 2.5 * s, color: kAccent),
      );
    }
    if (_files.isEmpty) {
      return Center(
        child: Text(
          tr('空目录'),
          style: TextStyle(
            fontSize: 12.5 * s,
            color: Colors.white.withValues(alpha: 0.5),
          ),
        ),
      );
    }
    final dirs = _files.where((f) => f.isDir).toList()
      ..sort((a, b) => a.name.compareTo(b.name));
    final audio = _files.where((f) => !f.isDir && f.isAudio).toList()
      ..sort((a, b) => a.name.compareTo(b.name));
    final others = _files.where((f) => !f.isDir && !f.isAudio).toList()
      ..sort((a, b) => a.name.compareTo(b.name));
    final ordered = [...dirs, ...audio, ...others];

    return ListView.builder(
      controller: _scroll,
      padding: EdgeInsets.symmetric(horizontal: 12 * s, vertical: 4 * s),
      itemCount: ordered.length + (_cursor != null ? 1 : 0),
      itemBuilder: (context, i) {
        if (i >= ordered.length) {
          return InkWell(
            borderRadius: BorderRadius.circular(8 * s),
            onTap: _appending ? null : () => _load(more: true),
            child: SizedBox(
              height: 40 * s,
              child: Center(
                child: _appending
                    ? SizedBox(
                        width: 15 * s,
                        height: 15 * s,
                        child: CircularProgressIndicator(
                          strokeWidth: 2 * s,
                          color: kAccent,
                        ),
                      )
                    : Text(
                        tr('加载更多'),
                        style: TextStyle(fontSize: 12 * s, color: kAccentSoft),
                      ),
              ),
            ),
          );
        }
        final f = ordered[i];
        final playable = f.isDir || f.isAudio;
        return InkWell(
          borderRadius: BorderRadius.circular(8 * s),
          onTap: () {
            if (f.isDir) {
              _enter(f);
            } else if (f.isAudio) {
              unawaited(_play(f));
            }
          },
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: 6 * s, vertical: 7 * s),
            child: Row(
              children: [
                Icon(
                  f.isDir
                      ? Icons.folder_rounded
                      : (f.isAudio
                            ? Icons.music_note_rounded
                            : Icons.insert_drive_file_rounded),
                  size: 18 * s,
                  color: f.isDir
                      ? kAccentSoft
                      : (f.isAudio
                            ? kAccentSoft
                            : Colors.white.withValues(alpha: 0.35)),
                ),
                SizedBox(width: 9 * s),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        f.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12.5 * s,
                          color: playable
                              ? Colors.white.withValues(alpha: 0.9)
                              : Colors.white.withValues(alpha: 0.4),
                        ),
                      ),
                      if (!f.isDir && f.size > 0) ...[
                        SizedBox(height: 1 * s),
                        Text(
                          _sizeText(f.size),
                          style: TextStyle(
                            fontSize: 9.5 * s,
                            color: Colors.white.withValues(alpha: 0.45),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                if (!f.isDir && f.isAudio)
                  Icon(
                    Icons.play_circle_outline_rounded,
                    size: 17 * s,
                    color: kAccentSoft,
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _noAccountView(double s) {
    return Positioned.fill(
      child: ColoredBox(
        color: kBackgroundDeep.withValues(alpha: 0.96),
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.cloud_off_rounded,
                size: 36 * s,
                color: Colors.white.withValues(alpha: 0.4),
              ),
              SizedBox(height: 10 * s),
              Text(
                tr('尚未绑定{name}', {'name': tr(_provider.displayName)}),
                style: TextStyle(
                  fontSize: 12.5 * s,
                  color: Colors.white.withValues(alpha: 0.7),
                ),
              ),
              SizedBox(height: 12 * s),
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                style: TextButton.styleFrom(
                  padding: EdgeInsets.symmetric(horizontal: 14 * s),
                  minimumSize: Size(0, 32 * s),
                ),
                child: Text(
                  tr('返回'),
                  style: TextStyle(fontSize: 12.5 * s, color: kAccentSoft),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
