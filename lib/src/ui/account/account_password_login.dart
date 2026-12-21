part of 'account_view.dart';

class _PasswordLoginForm extends ConsumerStatefulWidget {
  const _PasswordLoginForm({super.key, required this.onSwitchMode});

  /// 切换回扫码登录（由外层 _AccountView 决定 flip _passwordMode）
  final VoidCallback onSwitchMode;

  @override
  ConsumerState<_PasswordLoginForm> createState() => _PasswordLoginFormState();
}

class _PasswordLoginFormState extends ConsumerState<_PasswordLoginForm> {
  final _idCtrl = TextEditingController();
  final _pwdCtrl = TextEditingController();
  final _answerCtrl = TextEditingController();

  bool _configLoading = true;
  bool _providerMode = false;
  HumanCaptcha? _captcha;
  String? _captchaError;

  @override
  void initState() {
    super.initState();
    unawaited(_loadCaptcha());
  }

  @override
  void dispose() {
    _idCtrl.dispose();
    _pwdCtrl.dispose();
    _answerCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadCaptcha() async {
    setState(() {
      _configLoading = true;
      _captchaError = null;
    });
    try {
      final notifier = ref.read(authProvider.notifier);
      final cfg = await notifier.fetchCaptchaConfig();
      if (!mounted) return;
      if (cfg.isProviderEnabled) {
        setState(() {
          _providerMode = true;
          _configLoading = false;
        });
        return;
      }
      final c = await notifier.fetchCaptcha();
      if (!mounted) return;
      setState(() {
        _captcha = c;
        _configLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _captcha = null;
        _configLoading = false;
        _captchaError = tr('验证题加载失败，请稍后重试');
      });
    }
  }

  Future<void> _submit() async {
    FocusScope.of(context).unfocus();
    final id = _idCtrl.text.trim();
    final pwd = _pwdCtrl.text;
    if (id.isEmpty || pwd.isEmpty) {
      ref.read(authProvider.notifier).setFormError(tr('请输入弦予号和密码'));
      return;
    }
    final captcha = _captcha;
    HumanCaptchaPayload? payload;
    if (captcha != null && captcha.captchaId.isNotEmpty) {
      final answer = _answerCtrl.text.trim();
      if (answer.isEmpty) {
        ref.read(authProvider.notifier).setFormError(tr('请输入验证答案'));
        return;
      }
      payload = HumanCaptchaPayload(
        captchaId: captcha.captchaId,
        captchaAnswer: answer,
      );
    }
    try {
      if (payload != null) {
        await ref.read(authProvider.notifier).verifyCaptcha(payload);
      }
    } on AuthException catch (e) {
      if (!mounted) return;
      ref.read(authProvider.notifier).setFormError(e.message);
      if (e.message.contains('人机验证')) await _loadCaptcha();
      return;
    } catch (e) {
      if (!mounted) return;
      ref
          .read(authProvider.notifier)
          .setFormError(tr('登录失败：{e}', {'e': localizeError(e)}));
      return;
    }
    if (!mounted) return;
    await ref
        .read(authProvider.notifier)
        .login(ciyuanxiId: id, password: pwd, captcha: payload);
  }

  /// 撑满列表槽位的全宽胶囊行（SteppedListView 的 itemBuilder 需自行占满宽高）
  Widget _fullRow(
    double s, {
    required Widget leading,
    required Widget child,
    VoidCallback? onTap,
    Color? color,
  }) {
    return SizedBox(
      width: double.infinity,
      height: double.infinity,
      child: SteppedPill(
        color: color,
        onTap: onTap,
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: 12 * s, vertical: 2 * s),
          child: Row(
            children: [
              leading,
              SizedBox(width: 12 * s),
              Expanded(child: child),
            ],
          ),
        ),
      ),
    );
  }

  /// 输入框行：胶囊底 + 前置圆图标 + 无感输入框（底色由胶囊提供）
  Widget _fieldPill(
    double s, {
    required Color circleColor,
    required IconData icon,
    required TextField field,
  }) {
    return _fullRow(
      s,
      leading: SteppedLeadCircle(
        color: circleColor,
        child: Icon(icon, size: 20 * s, color: Colors.white),
      ),
      child: field,
    );
  }

  /// 胶囊内 TextField 的裸装饰：无边框无底色，避免双层胶囊
  InputDecoration _bareField(String hint) {
    final s = context.watchScale();
    return InputDecoration(
      hintText: hint,
      isDense: true,
      border: InputBorder.none,
      contentPadding: EdgeInsets.symmetric(vertical: 8 * s, horizontal: 2 * s),
    );
  }

  Widget _centerRow(Widget child) => SizedBox(
    width: double.infinity,
    height: double.infinity,
    child: Center(child: child),
  );

  Widget _loginRow(double s, AuthState auth) {
    final canSubmit = !auth.loading && !_configLoading && !_providerMode;
    return SizedBox(
      width: double.infinity,
      height: double.infinity,
      child: SteppedPill(
        color: kAccent,
        onTap: canSubmit ? _submit : null,
        child: Center(
          child: auth.loading
              ? SizedBox(
                  width: 18 * s,
                  height: 18 * s,
                  child: CircularProgressIndicator(
                    strokeWidth: 2 * s,
                    color: Colors.white,
                  ),
                )
              : Text(
                  tr('登录'),
                  style: TextStyle(
                    fontSize: 15 * s,
                    fontWeight: FontWeight.w700,
                  ),
                ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watchScale();
    final auth = ref.watch(authProvider);
    final rows = <Widget>[
      _fieldPill(
        s,
        circleColor: kBlue,
        icon: Icons.badge_rounded,
        field: TextField(
          controller: _idCtrl,
          style: TextStyle(fontSize: 14 * s),
          decoration: _bareField(tr('弦予号')),
          textInputAction: TextInputAction.next,
        ),
      ),
      _fieldPill(
        s,
        circleColor: kGreen,
        icon: Icons.lock_rounded,
        field: TextField(
          controller: _pwdCtrl,
          obscureText: true,
          style: TextStyle(fontSize: 14 * s),
          decoration: _bareField(tr('密码')),
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => _submit(),
        ),
      ),
    ];
    if (_configLoading) {
      rows.add(
        _centerRow(
          SizedBox(
            width: 16 * s,
            height: 16 * s,
            child: CircularProgressIndicator(
              strokeWidth: 2 * s,
              color: kAccent,
            ),
          ),
        ),
      );
    } else if (_providerMode) {
      rows.add(
        _centerRow(
          Text(
            tr('服务端启用了网页人机验证，腕上端不支持。\n请返回使用扫码登录。'),
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 11 * s,
              height: 1.4,
              color: Colors.white.withValues(alpha: 0.7),
            ),
          ),
        ),
      );
    } else {
      rows
        ..add(
          _fullRow(
            s,
            leading: SteppedLeadCircle(
              color: kGold,
              child: Icon(
                Icons.help_rounded,
                size: 20 * s,
                color: Colors.white,
              ),
            ),
            child: Text(
              _captcha?.question ?? tr('验证题加载失败'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 13 * s,
                fontWeight: FontWeight.w600,
                color: kAccentSoft,
              ),
            ),
            onTap: _loadCaptcha,
          ),
        )
        ..add(
          _fieldPill(
            s,
            circleColor: kIndigoSoft,
            icon: Icons.pin_rounded,
            field: TextField(
              controller: _answerCtrl,
              keyboardType: TextInputType.number,
              style: TextStyle(fontSize: 14 * s),
              textAlign: TextAlign.center,
              decoration: _bareField(tr('答案')),
              onSubmitted: (_) => _submit(),
            ),
          ),
        );
    }
    if (_captchaError != null) {
      rows.add(_centerRow(_smallError(_captchaError!, s)));
    }
    if (auth.error != null) {
      rows.add(_centerRow(_smallError(auth.error!, s)));
    }
    rows
      ..add(
        _centerRow(
          Text(
            tr('没有账号？请在手机端注册'),
            style: TextStyle(
              fontSize: 10 * s,
              color: Colors.white.withValues(alpha: 0.35),
            ),
          ),
        ),
      )
      ..add(_loginRow(s, auth))
      ..add(
        SizedBox(
          width: double.infinity,
          height: double.infinity,
          child: Center(
            child: TextButton(
              onPressed: widget.onSwitchMode,
              child: Text(
                tr('使用扫码登录'),
                style: TextStyle(fontSize: 12 * s, color: kAccentSoft),
              ),
            ),
          ),
        ),
      );
    return SteppedListView(
      header: PageTitleHeader(tr('账号'), showBack: true),
      itemCount: rows.length,
      itemBuilder: (context, i) => rows[i],
    );
  }

  Widget _smallError(String text, double s) => Text(
    text,
    textAlign: TextAlign.center,
    style: TextStyle(fontSize: 11 * s, color: kDanger),
  );
}
