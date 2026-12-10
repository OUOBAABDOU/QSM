import 'package:flutter/material.dart';

import '../../core/theme/qsm_colors.dart';

class QsmStatCard extends StatelessWidget {
  const QsmStatCard({
    super.key,
    required this.label,
    required this.value,
    required this.icon,
    this.detail,
    this.tone = QsmTone.info,
  });

  final String label;
  final String value;
  final IconData icon;
  final String? detail;
  final QsmTone tone;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ExcludeSemantics(
              child: Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: tone.background,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(icon, color: tone.foreground, size: 20),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(label,
                      style: text.bodyMedium?.copyWith(color: QsmColors.muted)),
                  const SizedBox(height: 4),
                  Text(
                    value,
                    style: text.titleLarge?.copyWith(
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  if (detail case final String description) ...[
                    const SizedBox(height: 4),
                    Text(description, style: text.bodySmall),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
