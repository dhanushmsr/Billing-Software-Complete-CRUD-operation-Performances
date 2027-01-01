import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../../../core/theme/app_colors.dart';

enum SkeletonLayoutMode {
  fullPage,
  dashboard,
  list,
  grid,
}

/// Animated currency notes wiping/fanning across each other like counting crisp banknotes.
class CurrencyNotesWipeAnimation extends StatefulWidget {
  final String? label;
  final String currencySymbol;

  const CurrencyNotesWipeAnimation({
    super.key,
    this.label,
    this.currencySymbol = '₹',
  });

  @override
  State<CurrencyNotesWipeAnimation> createState() => _CurrencyNotesWipeAnimationState();
}

class _CurrencyNotesWipeAnimationState extends State<CurrencyNotesWipeAnimation>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1600),
    )..repeat();
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 18),
      decoration: BoxDecoration(
        color: const Color(0xFF0D0D10).withValues(alpha: 0.96),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: AppColors.slate200),
        boxShadow: [
          BoxShadow(
            color: AppColors.slate900.withValues(alpha: 0.08),
            blurRadius: 24,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: 140,
            height: 76,
            child: AnimatedBuilder(
              animation: _ctrl,
              builder: (context, _) {
                final t = _ctrl.value;
                return Stack(
                  alignment: Alignment.center,
                  children: [
                    // Back stack note (subtle anchor)
                    Transform.translate(
                      offset: const Offset(-6, 4),
                      child: Transform.rotate(
                        angle: -0.06,
                        child: _BanknoteCard(
                          symbol: widget.currencySymbol,
                          primary: Color(0xFF0F766E),
                          accent: const Color(0xFFCCFBF1),
                        ),
                      ),
                    ),
                    // Middle note wiping across
                    _buildWipingNote(
                      t: t,
                      phase: 0.0,
                      primary: Color(0xFF4F46E5),
                      accent: const Color(0xFFE0E7FF),
                    ),
                    // Top note wiping across in staggered rhythm
                    _buildWipingNote(
                      t: t,
                      phase: 0.5,
                      primary: Color(0xFF059669),
                      accent: const Color(0xFFD1FAE5),
                    ),
                  ],
                );
              },
            ),
          ),
          if (widget.label != null && widget.label!.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(
              widget.label!,
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: AppColors.slate700,
                letterSpacing: 0.2,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildWipingNote({
    required double t,
    required double phase,
    required Color primary,
    required Color accent,
  }) {
    final p = (t + phase) % 1.0;
    // Smooth ease-in-out wipe from left-center to right with lift & fade at the end
    final slide = Curves.easeInOutCubic.transform(p);
    final dx = -16.0 + (slide * 42.0);
    final dy = -math.sin(slide * math.pi) * 10.0;
    final angle = -0.05 + (slide * 0.24);
    final opacity = p < 0.15
        ? (p / 0.15).clamp(0.0, 1.0)
        : (p > 0.78 ? ((1.0 - p) / 0.22).clamp(0.0, 1.0) : 1.0);

    return Opacity(
      opacity: opacity,
      child: Transform.translate(
        offset: Offset(dx, dy),
        child: Transform.rotate(
          angle: angle,
          child: _BanknoteCard(
            symbol: widget.currencySymbol,
            primary: primary,
            accent: accent,
          ),
        ),
      ),
    );
  }
}

class _BanknoteCard extends StatelessWidget {
  final String symbol;
  final Color primary;
  final Color accent;

  const _BanknoteCard({
    required this.symbol,
    required this.primary,
    required this.accent,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 96,
      height: 52,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      decoration: BoxDecoration(
        color: accent,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: primary.withValues(alpha: 0.75), width: 1.5),
        boxShadow: [
          BoxShadow(
            color: primary.withValues(alpha: 0.18),
            blurRadius: 6,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Column(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 14,
                height: 3,
                decoration: BoxDecoration(color: primary.withValues(alpha: 0.5), borderRadius: BorderRadius.circular(2)),
              ),
              Container(
                width: 22,
                height: 3,
                decoration: BoxDecoration(color: primary.withValues(alpha: 0.35), borderRadius: BorderRadius.circular(2)),
              ),
            ],
          ),
          Container(
            width: 28,
            height: 28,
            decoration: BoxDecoration(
              color: primary,
              shape: BoxShape.circle,
            ),
            alignment: Alignment.center,
            child: Text(
              symbol,
              style: const TextStyle(
                color: Color(0xFF0D0D10),
                fontWeight: FontWeight.w900,
                fontSize: 14,
              ),
            ),
          ),
          Column(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Container(
                width: 12,
                height: 3,
                decoration: BoxDecoration(color: primary.withValues(alpha: 0.5), borderRadius: BorderRadius.circular(2)),
              ),
              Container(
                width: 18,
                height: 3,
                decoration: BoxDecoration(color: primary.withValues(alpha: 0.35), borderRadius: BorderRadius.circular(2)),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Shimmering skeleton placeholder + centered CurrencyNotesWipeAnimation.
class BillingSkeletonLoader extends StatefulWidget {
  final SkeletonLayoutMode mode;
  final String? label;

  const BillingSkeletonLoader({
    super.key,
    this.mode = SkeletonLayoutMode.list,
    this.label,
  });

  @override
  State<BillingSkeletonLoader> createState() => _BillingSkeletonLoaderState();
}

class _BillingSkeletonLoaderState extends State<BillingSkeletonLoader>
    with SingleTickerProviderStateMixin {
  late final AnimationController _shimmerCtrl;

  @override
  void initState() {
    super.initState();
    _shimmerCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1200),
    )..repeat(reverse: true);
  }

  @override
  void dispose() {
    _shimmerCtrl.dispose();
    super.dispose();
  }

  Widget _box({double? width, double height = 14, double radius = 8}) {
    return AnimatedBuilder(
      animation: _shimmerCtrl,
      builder: (_, __) {
        final color = Color.lerp(AppColors.slate100, AppColors.slate200, _shimmerCtrl.value)!;
        return Container(
          width: width,
          height: height,
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(radius),
          ),
        );
      },
    );
  }

  Widget _buildSkeletonBody() {
    switch (widget.mode) {
      case SkeletonLayoutMode.fullPage:
        return Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  _box(width: 220, height: 24, radius: 10),
                  _box(width: 130, height: 34, radius: 10),
                ],
              ),
              const SizedBox(height: 20),
              Row(
                children: [
                  Expanded(child: _box(height: 110, radius: 14)),
                  const SizedBox(width: 14),
                  Expanded(child: _box(height: 110, radius: 14)),
                  const SizedBox(width: 14),
                  Expanded(child: _box(height: 110, radius: 14)),
                ],
              ),
              const SizedBox(height: 20),
              Expanded(child: _buildListRows(6)),
            ],
          ),
        );
      case SkeletonLayoutMode.dashboard:
        return Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            children: [
              Row(
                children: [
                  Expanded(child: _box(height: 100, radius: 14)),
                  const SizedBox(width: 14),
                  Expanded(child: _box(height: 100, radius: 14)),
                  const SizedBox(width: 14),
                  Expanded(child: _box(height: 100, radius: 14)),
                ],
              ),
              const SizedBox(height: 16),
              _buildListRows(4),
            ],
          ),
        );
      case SkeletonLayoutMode.grid:
        return Padding(
          padding: const EdgeInsets.all(12),
          child: GridView.builder(
            physics: const NeverScrollableScrollPhysics(),
            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 230,
              crossAxisSpacing: 10,
              mainAxisSpacing: 10,
              mainAxisExtent: 140,
            ),
            itemCount: 9,
            itemBuilder: (_, __) => Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Color(0xFF0D0D10),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: AppColors.slate200),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    children: [
                      _box(width: 40, height: 40, radius: 8),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            _box(height: 12),
                            const SizedBox(height: 6),
                            _box(width: 70, height: 10),
                          ],
                        ),
                      ),
                    ],
                  ),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      _box(width: 60, height: 14),
                      _box(width: 26, height: 26, radius: 6),
                    ],
                  ),
                ],
              ),
            ),
          ),
        );
      case SkeletonLayoutMode.list:
        return Padding(
          padding: const EdgeInsets.all(16),
          child: _buildListRows(7),
        );
    }
  }

  Widget _buildListRows(int count) {
    return ListView.separated(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      itemCount: count,
      separatorBuilder: (_, __) => const SizedBox(height: 10),
      itemBuilder: (_, __) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: Color(0xFF0D0D10),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: AppColors.slate200),
        ),
        child: Row(
          children: [
            _box(width: 40, height: 40, radius: 10),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _box(width: 180, height: 13),
                  const SizedBox(height: 6),
                  _box(width: 120, height: 10),
                ],
              ),
            ),
            const SizedBox(width: 12),
            _box(width: 68, height: 22, radius: 12),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      alignment: Alignment.center,
      children: [
        Positioned.fill(
          child: IgnorePointer(
            child: ClipRect(child: _buildSkeletonBody()),
          ),
        ),
        Center(
          child: CurrencyNotesWipeAnimation(label: widget.label),
        ),
      ],
    );
  }
}
