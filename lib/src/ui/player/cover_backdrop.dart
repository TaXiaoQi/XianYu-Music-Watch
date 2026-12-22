import 'dart:io';
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/ambient.dart';
import '../../core/file_probe.dart';
import 'player_source.dart' show CoverRef;

/// 封面模糊背景组件。
class CoverBackdrop extends ConsumerStatefulWidget {
  const CoverBackdrop({super.key, required this.cover});

  final CoverRef cover;

  @override
  ConsumerState<CoverBackdrop> createState() => _CoverBackdropState();
}

class _CoverBackdropState extends ConsumerState<CoverBackdrop> {
  String? _cachedKey;
  Widget? _cached;

  @override
  Widget build(BuildContext context) {
    if (ref.watch(ambientModeProvider) || widget.cover.isEmpty) {
      return const SizedBox.expand();
    }
    final filePath = widget.cover.filePath;
    final localExists = filePath != null && filePath.isNotEmpty
        ? (ref.watch(localFileExistsProvider(filePath)).valueOrNull ?? false)
        : false;
    final key =
        '${widget.cover.filePath ?? ''}|${widget.cover.url ?? ''}|$localExists';
    if (_cached == null || key != _cachedKey) {
      _cachedKey = key;
      _cached = _buildBackdrop(widget.cover, localExists: localExists);
    }
    return _cached!;
  }

  Widget _buildBackdrop(CoverRef cover, {required bool localExists}) {
    ImageProvider? provider;
    final filePath = cover.filePath;
    if (localExists && filePath != null && filePath.isNotEmpty) {
      provider = FileImage(File(filePath));
    }
    final url = cover.url;
    provider ??= (url != null && url.isNotEmpty) ? NetworkImage(url) : null;
    if (provider == null) return const SizedBox.expand();

    return SizedBox.expand(
      child: RepaintBoundary(
        child: ImageFiltered(
          imageFilter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
          child: Stack(
            fit: StackFit.expand,
            children: [
              Image(
                image: ResizeImage(provider, width: 72),
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => const SizedBox.shrink(),
              ),
              Container(color: Colors.black.withValues(alpha: 0.45)),
              const DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    stops: [0.0, 0.25, 0.75, 1.0],
                    colors: [
                      Colors.black54,
                      Colors.transparent,
                      Colors.transparent,
                      Colors.black54,
                    ],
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
