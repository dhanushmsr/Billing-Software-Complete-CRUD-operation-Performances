import 'package:flutter/material.dart';
import '../../../core/theme/app_colors.dart';

class StatusBadge extends StatelessWidget {
  final String status;
  final String? label;

  const StatusBadge({
    super.key,
    required this.status,
    this.label,
  });

  @override
  Widget build(BuildContext context) {
    final s = status.toUpperCase();
    Color bg;
    Color border;
    Color text;

    if (s == 'ACTIVE' || s == 'PAID' || s == 'SUCCESS' || s == 'COMPLETED') {
      bg = AppColors.successLight;
      border = AppColors.successBorder;
      text = AppColors.success;
    } else if (s == 'TRIAL' || s == 'PENDING' || s == 'PENDING_APPROVAL' || s == 'WARNING' || s == 'LOW_STOCK') {
      bg = AppColors.warningLight;
      border = AppColors.warningBorder;
      text = AppColors.warning;
    } else if (s == 'SUSPENDED' || s == 'REJECTED' || s == 'EXPIRED' || s == 'FAILED' || s == 'CANCELLED' || s == 'REVOKED') {
      bg = AppColors.dangerLight;
      border = AppColors.dangerBorder;
      text = AppColors.danger;
    } else if (s == 'PRO_MAX' || s == 'ENTERPRISE') {
      bg = AppColors.purpleLight;
      border = AppColors.purpleBorder;
      text = AppColors.purple;
    } else if (s == 'PRO') {
      bg = AppColors.primaryLight;
      border = AppColors.primaryBorder;
      text = AppColors.primary;
    } else {
      bg = AppColors.slate100;
      border = AppColors.slate200;
      text = AppColors.slate600;
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: border, width: 1),
      ),
      child: Text(
        label ?? s,
        style: TextStyle(
          color: text,
          fontSize: 11,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.3,
        ),
      ),
    );
  }
}
