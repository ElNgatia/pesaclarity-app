import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/backup/backup.dart';
import '../../../data/database/database_providers.dart';
import '../../../data/repositories/restore_check.dart';
import '../data/backup_sharing.dart';

/// Marks the open space to check once whether a payment between spaces
/// lost a side after a restore of a backup made at [backupAt] (decision
/// 0027, section 7).
Future<void> markRestoreCheck(WidgetRef ref, DateTime? backupAt) =>
    RestoreCheck.mark(() => ref.read(appDatabaseProvider), backupAt);

/// The recovery key [key] as a printable PDF, dated [createdAt].
Future<Uint8List> recoveryKeyPdfBytes(RecoveryKey key, DateTime createdAt) =>
    recoveryKeyPdf(key, createdAt);

/// The recovery key [key] as plain text to share, dated [createdAt].
String recoveryKeyShareText(RecoveryKey key, DateTime createdAt) =>
    recoveryKeyText(key, createdAt);
