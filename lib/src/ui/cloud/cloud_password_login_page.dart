import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../auth/auth_provider.dart';
import '../../cloud/cloud_credentials_store.dart';
import '../../cloud/cloud_provider.dart';
import '../../cloud/cloud_registry.dart';
import '../../cloud/cloud_types.dart';
import '../../cloud/providers/thunder_provider.dart';
import '../../core/application_logger.dart';
import '../../core/watch_fit.dart';
import '../../i18n/i18n.dart';
import '../common/stepped_list.dart';
import '../common/theme_colors.dart';
import '../common/watch_toast.dart';

/// 账密登录页（httpPassword / smsPassword 范式，与移动端
/// cloud_password_login_page 同构）。
///
/// 表单按 provider.loginFields 动态渲染；optional 字段（多通道互备，
/// 如 139 服务密码与短信）默认折叠、按切换入口展开；命中短信校验
/// （139 主动短信登录 / 天翼设备二次校验）时弹窗收码续登，弹窗内
/// 「发送验证码」手动触发重发。
class CloudPasswordLoginPage extends ConsumerStatefulWidget {
  const CloudPasswordLoginPage({super.key, required this.providerId});

  final String providerId;

  @override
  ConsumerState<CloudPasswordLoginPage> createState() =>
      _CloudPasswordLoginPageState();
}

class _CloudPasswordLoginPageState
    extends ConsumerState<CloudPasswordLoginPage> {
  late final CloudProvider _provider;
  final Map<String, TextEditingController> _ctrls = {};

  /// optional 字段展开态（多通道二选一；折叠时不参与必填校验）。
  final Set<String> _expanded = {};
  bool _submitting = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _provider = requireCloudProvider(widget.providerId);
    for (final f in _provider.loginFields) {
      _ctrls[f.key] = TextEditingController();
    }
  }

  @override
  void dispose() {
    for (final c in _ctrls.values) {
      c.dispose();
    }
    super.dispose();
  }

  Map<String, String> get _fields => {
    for (final e in _ctrls.entries) e.key: e.value.text.trim(),
  };

  Future<void> _submit() async {
    if (_submitting) return;
    final fields = _fields;
    // 仅校验必填字段：optional 字段（多通道互备）折叠/留空时由 provider
    // 自行选择通道（如 139 密码留空走短信）。
    final missing = _provider.loginFields.any(
      (f) => !f.optional && (fields[f.key] ?? '').isEmpty,
    );
    if (missing) {
      setState(() => _error = tr('请填写完整'));
      return;
    }
    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      // 迅雷账密登录的 client_secret 仅存服务端：客户端走服务器中转，
      // 避免把迅雷 client_secret 写进客户端源码/二进制。
      final account = _provider is ThunderProvider
          ? await ThunderProvider.loginViaServer(
              (action, body) =>
                  ref.read(authProvider.notifier).requestAction(action, body),
              fields,
            )
          : await _provider.loginWithFields(fields);
      await ref.read(cloudCredentialsStoreProvider).saveAccount(account);
      if (!mounted) return;
      showWatchToast(context, tr('绑定成功'));
      Navigator.of(context).pop();
    } on CloudSmsRequiredException catch (e) {
      // 要求短信校验：弹窗收码续登；发码由弹窗内按钮手动触发。
      if (!mounted) return;
      setState(() => _submitting = false);
      await _promptSmsCode(e.username, e.hint);
    } catch (e) {
      AppLog.warn('cloud', '${_provider.id} 账密登录失败: $e');
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _error = e is CloudException
            ? localizeMessage(e.message)
            : tr('登录失败，请重试');
      });
    }
  }

  /// 验证码输入弹窗，确认后提交校验完成绑定。[hint] 为说明文案
  ///（不传用「新设备登录」默认）。
  Future<void> _promptSmsCode(String username, String? hint) async {
    final code = await showDialog<String>(
      context: context,
      builder: (_) =>
          _SmsCodeDialog(provider: _provider, username: username, hint: hint),
    );
    if (code == null || code.isEmpty || !mounted) return;
    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      final account = await _provider.submitSmsCode(username, code);
      await ref.read(cloudCredentialsStoreProvider).saveAccount(account);
      if (!mounted) return;
      showWatchToast(context, tr('绑定成功'));
      Navigator.of(context).pop();
    } catch (e) {
      AppLog.warn('cloud', '${_provider.id} 验证码校验失败: $e');
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _error = e is CloudException
            ? localizeMessage(e.message)
            : tr('登录失败，请重试');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watchScale();
    final rows = <Widget>[
      SizedBox(
        width: double.infinity,
        child: Text(
          tr('登录{name}后即可播放网盘内的音乐', {'name': tr(_provider.displayName)}),
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 11 * s,
            height: 1.4,
            color: Colors.white.withValues(alpha: 0.6),
          ),
        ),
      ),
    ];

    for (final f in _provider.loginFields) {
      // optional 字段折叠态：整行切换入口（点击展开输入框）。
      if (f.optional && f.switchLabel != null && !_expanded.contains(f.key)) {
        rows.add(
          _switchPill(s, f.switchLabel!, () {
            setState(() => _expanded.add(f.key));
          }),
        );
        continue;
      }
      rows.add(_fieldPill(s, f));
      if (f.collapseLabel != null) {
        rows.add(
          _switchPill(s, f.collapseLabel!, () {
            _ctrls[f.key]?.clear();
            setState(() => _expanded.remove(f.key));
          }),
        );
      }
    }

    if (_error != null) {
      rows.add(
        SizedBox(
          width: double.infinity,
          child: Text(
            _error!,
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 11 * s, color: kDanger),
          ),
        ),
      );
    }

    rows.add(
      SizedBox(
        width: double.infinity,
        height: double.infinity,
        child: SteppedPill(
          color: kAccent,
          onTap: _submitting ? null : _submit,
          child: Center(
            child: _submitting
                ? SizedBox(
                    width: 18 * s,
                    height: 18 * s,
                    child: CircularProgressIndicator(
                      strokeWidth: 2 * s,
                      color: Colors.white,
                    ),
                  )
                : Text(
                    tr('登录并绑定'),
                    style: TextStyle(
                      fontSize: 14 * s,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
          ),
        ),
      ),
    );

    return SteppedListView(
      header: PageTitleHeader(tr(_provider.displayName), showBack: true),
      itemCount: rows.length,
      itemBuilder: (context, i) => rows[i],
    );
  }

  /// optional 字段折叠/展开切换行（次级样式的胶囊按钮）。
  Widget _switchPill(double s, String label, VoidCallback onTap) {
    return SizedBox(
      width: double.infinity,
      height: double.infinity,
      child: SteppedPill(
        onTap: onTap,
        child: Center(
          child: Text(
            tr(label),
            style: TextStyle(
              fontSize: 12.5 * s,
              color: Colors.white.withValues(alpha: 0.55),
            ),
          ),
        ),
      ),
    );
  }

  /// 输入框行：胶囊底 + 无边框输入框。
  Widget _fieldPill(double s, CloudLoginField f) {
    return SizedBox(
      width: double.infinity,
      height: double.infinity,
      child: SteppedPill(
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: 12 * s, vertical: 2 * s),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _ctrls[f.key],
                  obscureText: f.obscure,
                  autocorrect: false,
                  enableSuggestions: !f.obscure,
                  keyboardType: f.isPhone
                      ? TextInputType.phone
                      : (f.obscure
                            ? TextInputType.visiblePassword
                            : TextInputType.text),
                  style: TextStyle(fontSize: 13.5 * s),
                  decoration: InputDecoration(
                    hintText: tr(f.label),
                    isDense: true,
                    border: InputBorder.none,
                    contentPadding: EdgeInsets.symmetric(
                      vertical: 8 * s,
                      horizontal: 2 * s,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 短信验证码输入弹窗（独立 State）：控制器与重发冷却定时器随弹窗生命周期
/// 创建/销毁，弹窗取消后不会再有 setState-after-dispose 或控制器提前释放。
class _SmsCodeDialog extends StatefulWidget {
  const _SmsCodeDialog({
    required this.provider,
    required this.username,
    this.hint,
  });

  final CloudProvider provider;
  final String username;
  final String? hint;

  @override
  State<_SmsCodeDialog> createState() => _SmsCodeDialogState();
}

class _SmsCodeDialogState extends State<_SmsCodeDialog> {
  final TextEditingController _codeCtrl = TextEditingController();
  Timer? _cooldown;
  int _resendIn = 0;
  bool _resendBusy = false;
  String? _resendError;

  @override
  void dispose() {
    _cooldown?.cancel();
    _codeCtrl.dispose();
    super.dispose();
  }

  Future<void> _resend() async {
    if (_resendBusy || _resendIn > 0) return;
    setState(() {
      _resendBusy = true;
      _resendError = null;
    });
    try {
      await widget.provider.resendDeviceSms(widget.username);
      if (!mounted) return;
      setState(() {
        _resendIn = 60;
        _resendBusy = false;
      });
      _cooldown?.cancel();
      _cooldown = Timer.periodic(const Duration(seconds: 1), (t) {
        if (!mounted) {
          t.cancel();
          return;
        }
        if (_resendIn <= 1) {
          t.cancel();
          setState(() => _resendIn = 0);
        } else {
          setState(() => _resendIn -= 1);
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _resendBusy = false;
        _resendError = e is CloudException
            ? localizeMessage(e.message)
            : tr('发送失败，请稍后再试');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watchScale();
    final hint = widget.hint;
    return AlertDialog(
      backgroundColor: kSurfaceElevated,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16 * s),
      ),
      title: Text(
        tr('输入短信验证码'),
        style: TextStyle(fontSize: 14 * s, fontWeight: FontWeight.w700),
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              hint != null && hint.isNotEmpty
                  ? hint
                  : tr('检测到新设备登录，验证码已发送至 {username}', {
                      'username': widget.username,
                    }),
              style: TextStyle(
                fontSize: 11.5 * s,
                height: 1.4,
                color: Colors.white.withValues(alpha: 0.6),
              ),
            ),
            SizedBox(height: 10 * s),
            TextField(
              controller: _codeCtrl,
              autofocus: true,
              keyboardType: TextInputType.number,
              maxLength: 6,
              style: TextStyle(fontSize: 14 * s, letterSpacing: 2 * s),
              decoration: InputDecoration(
                hintText: tr('短信验证码'),
                counterText: '',
                isDense: true,
                focusedBorder: const UnderlineInputBorder(
                  borderSide: BorderSide(color: kAccent),
                ),
              ),
              onSubmitted: (v) => Navigator.of(context).pop(v),
            ),
            if (_resendError != null) ...[
              SizedBox(height: 6 * s),
              Text(
                _resendError!,
                style: TextStyle(fontSize: 11 * s, color: kDanger),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _resendBusy || _resendIn > 0 ? null : _resend,
          child: Text(
            _resendBusy
                ? tr('发送中…')
                : _resendIn > 0
                ? '${tr('发送验证码')}($_resendIn s)'
                : tr('发送验证码'),
            style: TextStyle(
              fontSize: 12 * s,
              color: _resendBusy || _resendIn > 0
                  ? Colors.white.withValues(alpha: 0.4)
                  : kAccent,
            ),
          ),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(
            tr('取消'),
            style: TextStyle(
              fontSize: 12 * s,
              color: Colors.white.withValues(alpha: 0.5),
            ),
          ),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(_codeCtrl.text.trim()),
          child: Text(
            tr('确定'),
            style: TextStyle(
              fontSize: 12 * s,
              fontWeight: FontWeight.w700,
              color: kAccent,
            ),
          ),
        ),
      ],
    );
  }
}
