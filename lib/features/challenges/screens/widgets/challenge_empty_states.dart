import 'dart:async';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:iconsax_flutter/iconsax_flutter.dart';
import 'package:matricmate/utils/constants/colors.dart';
import 'package:matricmate/utils/constants/sizes.dart';

class ChallengeOfflineStatusBadge extends StatelessWidget {
  const ChallengeOfflineStatusBadge({
    super.key,
    this.onColoredAppBar = true,
    this.size = 30,
  });

  final bool onColoredAppBar;
  final double size;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final iconColor = onColoredAppBar
        ? const Color(0xFFFDE68A)
        : (dark ? const Color(0xFFFCD34D) : const Color(0xFFD97706));
    final bgColor = onColoredAppBar
        ? Colors.amber.withValues(alpha: 0.22)
        : Colors.amber.withValues(alpha: dark ? 0.18 : 0.12);
    final borderColor = onColoredAppBar
        ? Colors.amber.withValues(alpha: 0.45)
        : Colors.amber.withValues(alpha: 0.35);

    return Tooltip(
      message: 'Offline mode',
      child: Center(
        child: Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            color: bgColor,
            shape: BoxShape.circle,
            border: Border.all(color: borderColor, width: 1),
          ),
          child: Center(
            child: Icon(
              Icons.wifi_off_rounded,
              size: size * 0.5,
              color: iconColor,
            ),
          ),
        ),
      ),
    );
  }
}

class ChallengeEmptyState extends StatelessWidget {
  const ChallengeEmptyState({
    super.key,
    required this.title,
    required this.subtitle,
    required this.dark,
    this.icon,
  });

  final String title;
  final String subtitle;
  final bool dark;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(AppSizes.xl),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 72,
              height: 72,
              decoration: BoxDecoration(
                color: AppColors.primary.withValues(alpha: dark ? 0.18 : 0.08),
                borderRadius: BorderRadius.circular(22),
                border: Border.all(
                  color: AppColors.primary.withValues(alpha: dark ? 0.30 : 0.18),
                  width: 1.5,
                ),
              ),
              child: Center(
                child: Icon(
                  icon ?? Iconsax.cup_copy,
                  size: 36,
                  color: AppColors.primary,
                ),
              ),
            ),
            const SizedBox(height: AppSizes.md),
            Text(
              title,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontWeight: FontWeight.w800,
                fontSize: 16,
                letterSpacing: -0.2,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              subtitle,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 12.5,
                height: 1.45,
                color: dark ? AppColors.darkGrey : AppColors.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class ChallengeOfflineState extends StatefulWidget {
  const ChallengeOfflineState({
    super.key,
    required this.dark,
    required this.onRefresh,
    this.isRefreshing,
    this.rxRefreshing,
    this.icon = Icons.wifi_off_rounded,
    this.description,
    this.timeout = const Duration(seconds: 12),
  });

  final bool dark;
  final FutureOr<void> Function() onRefresh;
  final bool? isRefreshing;
  final RxBool? rxRefreshing;
  final IconData icon;
  final String? description;
  final Duration timeout;

  @override
  State<ChallengeOfflineState> createState() => _ChallengeOfflineStateState();
}

class _ChallengeOfflineStateState extends State<ChallengeOfflineState> {
  bool _isLocalRefreshing = false;
  Timer? _timeoutTimer;

  bool get _isSpinning {
    final parentRefreshing =
        widget.rxRefreshing?.value ?? widget.isRefreshing ?? false;
    return parentRefreshing || _isLocalRefreshing;
  }

  @override
  void didUpdateWidget(ChallengeOfflineState oldWidget) {
    super.didUpdateWidget(oldWidget);
    final parentStopped =
        (widget.isRefreshing != null && !widget.isRefreshing!) ||
        (widget.rxRefreshing != null && !widget.rxRefreshing!.value);
    if (parentStopped && _isLocalRefreshing) {
      _timeoutTimer?.cancel();
      setState(() {
        _isLocalRefreshing = false;
      });
    }
  }

  @override
  void dispose() {
    _timeoutTimer?.cancel();
    super.dispose();
  }

  Future<void> _handleRefresh() async {
    if (_isSpinning) return;
    setState(() {
      _isLocalRefreshing = true;
    });

    // Hard safety timeout: Guaranteed to stop spinner after widget.timeout
    _timeoutTimer?.cancel();
    _timeoutTimer = Timer(widget.timeout, () {
      if (mounted) {
        setState(() {
          _isLocalRefreshing = false;
        });
      }
    });

    try {
      await Future.sync(widget.onRefresh).timeout(widget.timeout);
    } catch (_) {
    } finally {
      _timeoutTimer?.cancel();
      if (mounted) {
        setState(() {
          _isLocalRefreshing = false;
        });
      }
    }
  }

  Widget _buildSpinnerOrButton(Color refreshColor) {
    Widget buildContent(bool spinning) {
      return spinning
          ? SizedBox(
              width: 22,
              height: 22,
              child: CircularProgressIndicator(
                strokeWidth: 2.2,
                valueColor: AlwaysStoppedAnimation<Color>(refreshColor),
              ),
            )
          : IconButton(
              onPressed: _handleRefresh,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(
                minWidth: 40,
                minHeight: 40,
              ),
              icon: Icon(
                Icons.refresh_rounded,
                size: 26,
                color: refreshColor,
              ),
              tooltip: 'Refresh',
            );
    }

    if (widget.rxRefreshing != null) {
      return Obx(() {
        final spinning = widget.rxRefreshing!.value || _isLocalRefreshing;
        return buildContent(spinning);
      });
    }

    return buildContent(_isSpinning);
  }

  @override
  Widget build(BuildContext context) {
    final offlineIconColor =
        widget.dark ? AppColors.darkGrey : AppColors.textSecondary;
    final refreshColor = widget.dark ? Colors.white : Colors.black;

    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: AppSizes.lg),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            // 1. No internet icon
            Icon(
              widget.icon,
              size: 46,
              color: offlineIconColor,
            ),
            const SizedBox(height: 12),

            // 2. Short description
            Text(
              widget.description ?? "You're offline. Check your connection.",
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w500,
                color:
                    widget.dark ? AppColors.darkGrey : AppColors.textSecondary,
              ),
            ),
            const SizedBox(height: 14),

            // 3. Refresh icon / circular loading in place
            SizedBox(
              width: 40,
              height: 40,
              child: Center(
                child: _buildSpinnerOrButton(refreshColor),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
