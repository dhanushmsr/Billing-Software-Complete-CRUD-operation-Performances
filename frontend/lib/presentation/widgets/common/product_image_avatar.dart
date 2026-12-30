import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import '../../../core/theme/app_colors.dart';

class ProductImageAvatar extends StatelessWidget {
  final String imageUrl;
  final String fallbackLabel;
  final double size;
  final double borderRadius;

  const ProductImageAvatar({
    super.key,
    required this.imageUrl,
    required this.fallbackLabel,
    this.size = 44,
    this.borderRadius = 10,
  });

  Uint8List? _decodeDataUri(String uri) {
    try {
      final commaIdx = uri.indexOf(',');
      if (commaIdx == -1) return null;
      return base64Decode(uri.substring(commaIdx + 1));
    } catch (_) {
      return null;
    }
  }

  Widget _fallback() {
    final initial = fallbackLabel.trim().isNotEmpty ? fallbackLabel.trim()[0].toUpperCase() : 'P';
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: AppColors.primaryLight,
        borderRadius: BorderRadius.circular(borderRadius),
        border: Border.all(color: AppColors.primaryBorder),
      ),
      alignment: Alignment.center,
      child: Text(
        initial,
        style: TextStyle(
          fontSize: size * 0.4,
          fontWeight: FontWeight.w800,
          color: AppColors.primary,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final trimmed = imageUrl.trim();
    if (trimmed.isEmpty) return _fallback();

    Widget img;
    if (trimmed.toLowerCase().startsWith('data:image/')) {
      final bytes = _decodeDataUri(trimmed);
      if (bytes == null) return _fallback();
      img = Image.memory(
        bytes,
        width: size,
        height: size,
        fit: BoxFit.cover,
        errorBuilder: (_, __, ___) => _fallback(),
      );
    } else if (trimmed.toLowerCase().startsWith('http://') || trimmed.toLowerCase().startsWith('https://')) {
      img = Image.network(
        trimmed,
        width: size,
        height: size,
        fit: BoxFit.cover,
        errorBuilder: (_, __, ___) => _fallback(),
      );
    } else {
      return _fallback();
    }

    return ClipRRect(
      borderRadius: BorderRadius.circular(borderRadius),
      child: Container(
        width: size,
        height: size,
        color: AppColors.slate100,
        child: img,
      ),
    );
  }
}
