part of 'account_view.dart';

class _QrLoginPanel extends ConsumerStatefulWidget {
  const _QrLoginPanel({super.key, required this.auth});

  final AuthState auth;

  @override
  ConsumerState<_QrLoginPanel> createState() => _QrLoginPanelState();
}

class _QrLoginPanelState extends ConsumerState<_QrLoginPanel> {
  String? _code;
  int? _expireAtMs;
  String _status = 'loading';
  String _error = '';
  Timer? _pollTimer;
  bool _polling = false;

  @override
  void initState() {
    super.initState();
    unawaited(_start());
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    super.dispose();
  }

  Future<void> _start() async {
    _pollTimer?.cancel();
    setState(() {
      _status = 'loading';
      _code = null;
      _error = '';
    });
    try {
      final (code, expireSeconds) = await ref
          .read(authProvider.notifier)
          .createQrLogin();
      if (!mounted) return;
      setState(() {
        _code = code;
        _expireAtMs =
            DateTime.now().millisecondsSinceEpoch + expireSeconds * 1000;
        _status = 'pending';
      });
      _startPolling();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _status = 'error';
        _error = localizeError(e);
      });
    }
  }

  void _startPolling() {
    _pollTimer?.cancel();
    _pollTimer = Timer.periodic(const Duration(seconds: 2), (t) async {
      if (!mounted || _code == null || _polling) return;
      if (DateTime.now().millisecondsSinceEpoch > (_expireAtMs ?? 0)) {
        t.cancel();
        if (mounted) setState(() => _status = 'expired');
        return;
      }
      _polling = true;
      try {
        final user = await ref
            .read(authProvider.notifier)
            .pollQrLogin(
              code: _code!,
              onStatus: (s) {
                if (mounted && (s == 'scanned' || s == 'invalid')) {
                  if (s == 'invalid') t.cancel();
                  setState(
                    () => _status = s == 'invalid' ? 'expired' : 'scanned',
                  );
                }
              },
            );
        if (user != null && mounted) {
          t.cancel();
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(tr('登录成功，欢迎 {name}', {'name': user.nickname})),
              duration: const Duration(seconds: 2),
            ),
          );
        }
      } finally {
        _polling = false;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watchScale();
    final hint = switch (_status) {
      'loading' => tr('二维码生成中…'),
      'pending' => tr('打开手机端 弦予音乐 扫码'),
      'scanned' => tr('已扫码，请在手机上确认登录'),
      'expired' => tr('二维码已过期'),
      _ => tr('二维码获取失败'),
    };
    return Column(
      children: [
        Container(
          width: 148 * s,
          height: 148 * s,
          padding: EdgeInsets.all(8 * s),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(12 * s),
          ),
          child: Center(
            child: switch (_status) {
              'loading' => CircularProgressIndicator(
                color: kAccent,
                strokeWidth: 2.5 * s,
              ),
              'expired' || 'error' => Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.qr_code_2_rounded,
                    size: 30 * s,
                    color: Colors.black.withValues(alpha: 0.35),
                  ),
                  SizedBox(height: 5 * s),
                  FilledButton.tonal(
                    onPressed: _start,
                    style: FilledButton.styleFrom(
                      backgroundColor: kAccent,
                      foregroundColor: Colors.white,
                      minimumSize: Size(0, 28 * s),
                      padding: EdgeInsets.symmetric(
                        horizontal: 14 * s,
                        vertical: 4 * s,
                      ),
                    ),
                    child: Text(
                      tr('刷新二维码'),
                      style: TextStyle(fontSize: 11 * s),
                    ),
                  ),
                ],
              ),
              'scanned' => Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.task_alt_rounded, size: 34 * s, color: kSuccess),
                  SizedBox(height: 6 * s),
                  Text(
                    tr('已扫描'),
                    style: TextStyle(
                      fontSize: 14 * s,
                      fontWeight: FontWeight.w700,
                      color: Colors.black.withValues(alpha: 0.85),
                    ),
                  ),
                  SizedBox(height: 3 * s),
                  Text(
                    tr('等待手机端确认登录'),
                    style: TextStyle(
                      fontSize: 10.5 * s,
                      color: Colors.black.withValues(alpha: 0.45),
                    ),
                  ),
                ],
              ),
              _ => QrImageView(
                data: 'xianyumusic://tvlogin/$_code',
                size: 132 * s,
                errorCorrectionLevel: QrErrorCorrectLevel.M,
                backgroundColor: Colors.white,
              ),
            },
          ),
        ),
        SizedBox(height: 8 * s),
        Text(
          hint,
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 11.5 * s,
            color: _status == 'scanned'
                ? kSuccessSoft
                : Colors.white.withValues(alpha: 0.6),
          ),
        ),
        if (_status == 'error' && _error.isNotEmpty) ...[
          SizedBox(height: 3.5 * s),
          Text(
            _error,
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 9.5 * s, color: kDanger),
          ),
        ],
      ],
    );
  }
}
