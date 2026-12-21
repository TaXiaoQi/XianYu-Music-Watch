import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/application_logger.dart';
import '../../core/watch_fit.dart';
import '../../i18n/i18n.dart';
import '../../link/link_provider.dart';
import '../../link/rfcomm_client.dart';
import '../common/stepped_list.dart';
import '../common/theme_colors.dart';

/// 蓝牙配对设备页。
class PairView extends ConsumerStatefulWidget {
  const PairView({super.key});

  @override
  ConsumerState<PairView> createState() => _PairViewState();
}

class _PairViewState extends ConsumerState<PairView> {
  List<BondedDevice>? _devices;
  bool _needsPermission = false;
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_reload());
  }

  Future<void> _reload() async {
    if (mounted && !_loading) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final controller = ref.read(linkControllerProvider.notifier);
      final granted = await controller.hasBluetoothPermission();
      if (!mounted) return;
      if (!granted) {
        setState(() {
          _needsPermission = true;
          _loading = false;
        });
        return;
      }
      final devices = await controller.loadPairedDevices();
      if (!mounted) return;
      setState(() {
        _devices = devices;
        _needsPermission = false;
        _loading = false;
        _error = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _needsPermission = false;
        _devices = const [];
        _error = tr('加载已配对设备失败：{e}', {'e': localizeError(e)});
      });
    }
  }

  Future<void> _requestPermission() async {
    try {
      await ref
          .read(linkControllerProvider.notifier)
          .requestBluetoothPermission();
      await Future<void>.delayed(const Duration(milliseconds: 400));
    } catch (e) {
      AppLog.debug('pair', '请求蓝牙权限异常，仍尝试刷新状态: $e');
    }
    await _reload();
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watchScale();
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: EdgeInsets.symmetric(vertical: 8 * s),
          child: _loading
              ? Center(child: CircularProgressIndicator(strokeWidth: 3 * s))
              : _needsPermission
              ? Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.bluetooth_disabled_rounded,
                        size: 36 * s,
                        color: Colors.white.withValues(alpha: 0.4),
                      ),
                      SizedBox(height: 10 * s),
                      Text(
                        tr('需要蓝牙权限\n以连接手机'),
                        textAlign: TextAlign.center,
                        style: TextStyle(fontSize: 13 * s, height: 1.4),
                      ),
                      SizedBox(height: 14 * s),
                      FilledButton(
                        onPressed: _requestPermission,
                        child: Text(tr('授予权限')),
                      ),
                    ],
                  ),
                )
              : _error != null
              ? Center(
                  child: SingleChildScrollView(
                    padding: EdgeInsets.all(16 * s),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          _error!,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 12 * s,
                            height: 1.5,
                            color: Colors.white.withValues(alpha: 0.6),
                          ),
                        ),
                        SizedBox(height: 10 * s),
                        FilledButton(onPressed: _reload, child: Text(tr('重试'))),
                      ],
                    ),
                  ),
                )
              : (_devices ?? const []).isEmpty
              ? Center(
                  child: Text(
                    tr('暂无已配对设备\n请先在系统设置中配对手机'),
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 13 * s,
                      height: 1.5,
                      color: Colors.white.withValues(alpha: 0.55),
                    ),
                  ),
                )
              : SteppedListView(
                  itemCount: _devices!.length,
                  header: PageTitleHeader(tr('选择手机')),
                  itemBuilder: (context, i) {
                    final dev = _devices![i];
                    return SteppedTile(
                      leading: SteppedLeadCircle(
                        color: kBlueBright,
                        child: Icon(
                          Icons.smartphone_rounded,
                          size: 20 * s,
                          color: Colors.white,
                        ),
                      ),
                      title: dev.name,
                      subtitle: dev.address,
                      onTap: () {
                        unawaited(
                          ref
                              .read(linkControllerProvider.notifier)
                              .selectDevice(dev),
                        );
                        Navigator.of(context).popUntil((r) => r.isFirst);
                      },
                    );
                  },
                ),
        ),
      ),
    );
  }
}
