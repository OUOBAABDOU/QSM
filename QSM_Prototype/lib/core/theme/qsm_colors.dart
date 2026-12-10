import 'package:flutter/material.dart';

abstract final class QsmColors {
  static const navy = Color(0xFF0B2545);
  static const emerald = Color(0xFF10B981);
  static const canvas = Color(0xFFF8FAFC);
  static const surface = Colors.white;
  static const border = Color(0xFFE2E8F0);
  static const ink = Color(0xFF0F172A);
  static const muted = Color(0xFF475569);
  static const outline = Color(0xFF64748B);
}

enum QsmTone {
  neutral(Color(0xFF334155), Color(0xFFF1F5F9)),
  info(Color(0xFF1E40AF), Color(0xFFEFF6FF)),
  success(Color(0xFF065F46), Color(0xFFECFDF5)),
  warning(Color(0xFF92400E), Color(0xFFFFFBEB)),
  danger(Color(0xFF991B1B), Color(0xFFFEF2F2));

  const QsmTone(this.foreground, this.background);

  final Color foreground;
  final Color background;
}
