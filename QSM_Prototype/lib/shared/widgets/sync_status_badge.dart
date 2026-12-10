import 'package:flutter/material.dart';

import '../../core/theme/qsm_colors.dart';

enum QsmConnectionStatus {
  offline,
  lan,
  cloud,
  lanAndCloud,
}

enum QsmSyncStatus {
  pending,
  synchronized,
  conflict,
}

class SyncStatusBadge extends StatelessWidget {
  const SyncStatusBadge.connection(QsmConnectionStatus status, {super.key})
      : _status = status;

  const SyncStatusBadge.operation(QsmSyncStatus status, {super.key})
      : _status = status;

  // The constructors keep connection and operation states separate.
  final Enum _status;

  @override
  Widget build(BuildContext context) {
    final (label, icon, tone) = switch (_status) {
      QsmConnectionStatus.offline => (
          'Hors ligne',
          Icons.cloud_off_outlined,
          QsmTone.neutral
        ),
      QsmConnectionStatus.lan => (
          'LAN disponible',
          Icons.lan_outlined,
          QsmTone.info
        ),
      QsmConnectionStatus.cloud => (
          'Cloud disponible',
          Icons.cloud_outlined,
          QsmTone.info
        ),
      QsmConnectionStatus.lanAndCloud => (
          'LAN et Cloud disponibles',
          Icons.cloud_outlined,
          QsmTone.info
        ),
      QsmSyncStatus.pending => (
          'En attente sync',
          Icons.schedule_outlined,
          QsmTone.warning
        ),
      QsmSyncStatus.synchronized => (
          'Synchronisé',
          Icons.check_circle_outline,
          QsmTone.success
        ),
      QsmSyncStatus.conflict => (
          'Conflit à valider',
          Icons.report_problem_outlined,
          QsmTone.danger
        ),
      _ => throw StateError('État de synchronisation inconnu.'),
    };
    return _StatusPill(label: label, icon: icon, tone: tone);
  }
}

class QsmDataScopeBadge extends StatelessWidget {
  const QsmDataScopeBadge.local({super.key}) : _asOf = null;

  const QsmDataScopeBadge.consolidated({super.key, required DateTime asOf})
      : _asOf = asOf;

  final DateTime? _asOf;

  @override
  Widget build(BuildContext context) {
    final date = _asOf?.toLocal();
    if (date == null) {
      return const _StatusPill(
        label: 'Données de ce poste',
        icon: Icons.devices_outlined,
        tone: QsmTone.neutral,
      );
    }
    final localizations = MaterialLocalizations.of(context);
    final day = localizations.formatShortDate(date);
    final time = localizations.formatTimeOfDay(
      TimeOfDay.fromDateTime(date),
      alwaysUse24HourFormat: true,
    );
    return _StatusPill(
      label: 'Données consolidées · $day à $time',
      icon: Icons.storage_outlined,
      tone: QsmTone.info,
    );
  }
}

class _StatusPill extends StatelessWidget {
  const _StatusPill(
      {required this.label, required this.icon, required this.tone});

  final String label;
  final IconData icon;
  final QsmTone tone;

  @override
  Widget build(BuildContext context) => DecoratedBox(
        decoration: BoxDecoration(
          color: tone.background,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              ExcludeSemantics(
                  child: Icon(icon, size: 16, color: tone.foreground)),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  label,
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                        color: tone.foreground,
                      ),
                ),
              ),
            ],
          ),
        ),
      );
}
