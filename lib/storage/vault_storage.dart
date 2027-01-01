import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import '../crypto/recovery_service.dart';

class FuinSyncState {
  const FuinSyncState({
    required this.generation,
    required this.snapshotHash,
    required this.sessionId,
    required this.timestamp,
    required this.hasLocalEdits,
  });

  factory FuinSyncState.initial() => FuinSyncState(
        generation: 0,
        snapshotHash: '0' * 64,
        sessionId: '',
        timestamp: 0,
        hasLocalEdits: false,
      );

  factory FuinSyncState.fromJson(Map<String, dynamic> json) {
    return FuinSyncState(
      generation: (json['generation'] as num?)?.toInt() ?? 0,
      snapshotHash: (json['snapshotHash'] as String?) ?? ('0' * 64),
      sessionId: (json['sessionId'] as String?) ?? '',
      timestamp: (json['timestamp'] as num?)?.toInt() ?? 0,
      hasLocalEdits: json['hasLocalEdits'] == true,
    );
  }

  final int generation;
  final String snapshotHash;
  final String sessionId;
  final int timestamp;
  final bool hasLocalEdits;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'generation': generation,
        'snapshotHash': snapshotHash,
        'sessionId': sessionId,
        'timestamp': timestamp,
        'hasLocalEdits': hasLocalEdits,
      };

  FuinSyncState copyWith({
    int? generation,
    String? snapshotHash,
    String? sessionId,
    int? timestamp,
    bool? hasLocalEdits,
  }) {
    return FuinSyncState(
      generation: generation ?? this.generation,
      snapshotHash: snapshotHash ?? this.snapshotHash,
      sessionId: sessionId ?? this.sessionId,
      timestamp: timestamp ?? this.timestamp,
      hasLocalEdits: hasLocalEdits ?? this.hasLocalEdits,
    );
  }
}

class FuinKeyfileMeta {
  const FuinKeyfileMeta({
    required this.enabled,
    this.hashHint,
  });

  final bool enabled;
  final String? hashHint;
}

class FuinVaultBackupInfo {
  const FuinVaultBackupInfo({
    required this.fileName,
    required this.timestamp,
  });

  final String fileName;
  final int timestamp;
}

class FuinVaultStorage {
  FuinVaultStorage({
    this.baseDirectory,
    FuinSecretStore? secretStore,
  }) : _secretStore = secretStore ?? FlutterSecureSecretStore();

  static const String masterSaltKey = 'fuin_master_salt';
  static const String vaultFileName = 'fuin.enc';
  static const String keyfileMetaFileName = 'fuin_keyfile_meta.json';
  static const String syncStateFileName = 'fuin_sync_state.json';
  static const String backupDirName = 'backups';
  static const int maxBackups = 15;

  static final RegExp _backupFileNameRe = RegExp(r'^fuin-backup-\d+\.enc$');

  static const List<String> allSecretKeys = <String>[
    masterSaltKey,
    'fuin-biometric-key',
    'fuin-biometric-enabled',
    'fuin_lan_paired_device',
    'fuin_lan_pair_key',
    'fuin_lan_port',
    'fuin_lan_addresses',
    'fuin_clip_expire',
    'fuin_clip_hash',
    'fuin_clip_val',
    'fuin-recovery-code-hash',
    'fuin-recovery-data',
    'fuin-recovery-code',
    'fuin-recovery-pass',
    'fuin_fail_count',
    'fuin_lock_until',
    'fuin_lockout_mac',
    'fuin_lockout_hmac_key',
  ];

  final Directory? baseDirectory;
  final FuinSecretStore _secretStore;

  Future<Directory> _resolveBaseDir() async {
    final dir = baseDirectory ?? await getApplicationDocumentsDirectory();
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  Future<File> _vaultFile() async {
    final dir = await _resolveBaseDir();
    return File('${dir.path}${Platform.pathSeparator}$vaultFileName');
  }

  Future<Directory> _backupDir() async {
    final dir = await _resolveBaseDir();
    return Directory('${dir.path}${Platform.pathSeparator}$backupDirName');
  }

  Future<void> saveSalt(String saltHex) =>
      _secretStore.write(masterSaltKey, saltHex);

  Future<String?> loadSalt() => _secretStore.read(masterSaltKey);

  Future<void> saveVault(
    String encryptedBase64, {
    bool isNewVault = false,
  }) async {
    final targetFile = await _vaultFile();

    if (isNewVault) {
      await targetFile.writeAsString(encryptedBase64, flush: true);
      if (!await targetFile.exists() || await targetFile.length() == 0) {
        throw const FileSystemException('VERIFY_WRITE_NOT_FOUND');
      }
      return;
    }

    final ts = DateTime.now().microsecondsSinceEpoch;
    final tempFile = File('${targetFile.path}.$ts.tmp');
    final bakFile = File('${targetFile.path}.bak');

    try {
      await tempFile.writeAsString(encryptedBase64, flush: true);
      if (!await tempFile.exists() || await tempFile.length() == 0) {
        throw const FileSystemException('TEMP_WRITE_VERIFY_FAILED');
      }

      if (await targetFile.exists()) {
        try {
          if (await bakFile.exists()) {
            await bakFile.delete();
          }
          await targetFile.copy(bakFile.path);
        } catch (_) {}
      }

      var replaced = false;
      try {
        await tempFile.rename(targetFile.path);
        replaced = true;
      } catch (_) {}

      if (!replaced) {
        try {
          await tempFile.copy(targetFile.path);
          replaced = true;
        } catch (_) {}
      }

      if (!replaced) {
        await targetFile.writeAsString(encryptedBase64, flush: true);
      }

      if (!await targetFile.exists() || await targetFile.length() == 0) {
        if (await bakFile.exists()) {
          await bakFile.copy(targetFile.path);
        }
        throw const FileSystemException('TARGET_VERIFY_FAILED');
      }
    } finally {
      await _deleteFileQuietly(tempFile);
      await _deleteFileQuietly(bakFile);
    }
  }

  Future<String?> loadVault() async {
    final file = await _vaultFile();
    if (!await file.exists()) return null;
    return file.readAsString();
  }

  Future<void> saveVaultBackup(String encryptedBase64, {int? timestampMs}) async {
    try {
      final dir = await _backupDir();
      if (!await dir.exists()) {
        await dir.create(recursive: true);
      }
      final ts = timestampMs ?? DateTime.now().millisecondsSinceEpoch;
      final backupFile = File(
        '${dir.path}${Platform.pathSeparator}fuin-backup-$ts.enc',
      );
      await backupFile.writeAsString(encryptedBase64, flush: true);

      final entities = await dir.list().toList();
      final files = entities.whereType<File>().where((f) {
        final name = f.uri.pathSegments.last;
        return _backupFileNameRe.hasMatch(name);
      }).toList();

      if (files.length > maxBackups) {
        files.sort((a, b) {
          final tsA = _extractBackupTs(a.uri.pathSegments.last);
          final tsB = _extractBackupTs(b.uri.pathSegments.last);
          return tsA.compareTo(tsB);
        });
        final toDelete = files.sublist(0, files.length - maxBackups);
        for (final f in toDelete) {
          await _deleteFileQuietly(f);
        }
      }
    } catch (_) {}
  }

  Future<List<FuinVaultBackupInfo>> getVaultBackups() async {
    try {
      final dir = await _backupDir();
      if (!await dir.exists()) return <FuinVaultBackupInfo>[];
      final entities = await dir.list().toList();
      final list = <FuinVaultBackupInfo>[];
      for (final entity in entities) {
        if (entity is! File) continue;
        final name = entity.uri.pathSegments.last;
        if (!_backupFileNameRe.hasMatch(name)) continue;
        list.add(FuinVaultBackupInfo(
          fileName: name,
          timestamp: _extractBackupTs(name),
        ));
      }
      list.sort((a, b) => b.timestamp.compareTo(a.timestamp));
      return list;
    } catch (_) {
      return <FuinVaultBackupInfo>[];
    }
  }

  Future<bool> restoreVaultBackup(String fileName) async {
    try {
      if (!_backupFileNameRe.hasMatch(fileName)) return false;
      final dir = await _backupDir();
      final backupFile = File('${dir.path}${Platform.pathSeparator}$fileName');
      if (!await backupFile.exists()) return false;
      final encryptedBase64 = await backupFile.readAsString();
      await saveVault(encryptedBase64);
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<FuinSyncState> getSyncState() async {
    try {
      final dir = await _resolveBaseDir();
      final file = File('${dir.path}${Platform.pathSeparator}$syncStateFileName');
      if (!await file.exists()) return FuinSyncState.initial();
      final raw = await file.readAsString();
      final parsed = jsonDecode(raw);
      if (parsed is Map<String, dynamic>) {
        return FuinSyncState.fromJson(parsed);
      }
      if (parsed is Map) {
        return FuinSyncState.fromJson(Map<String, dynamic>.from(parsed));
      }
    } catch (_) {}
    return FuinSyncState.initial();
  }

  Future<void> setSyncState(FuinSyncState state) async {
    final dir = await _resolveBaseDir();
    final file = File('${dir.path}${Platform.pathSeparator}$syncStateFileName');
    await file.writeAsString(jsonEncode(state.toJson()), flush: true);
  }

  Future<void> setHasLocalEdits(bool value) async {
    final state = await getSyncState();
    await setSyncState(state.copyWith(hasLocalEdits: value));
  }

  Future<FuinKeyfileMeta> loadKeyfileMeta() async {
    try {
      final dir = await _resolveBaseDir();
      final file =
          File('${dir.path}${Platform.pathSeparator}$keyfileMetaFileName');
      if (!await file.exists()) {
        return const FuinKeyfileMeta(enabled: false);
      }
      final raw = await file.readAsString();
      final parsed = jsonDecode(raw);
      if (parsed is Map &&
          parsed['enabled'] == true &&
          parsed['hashHint'] is String &&
          RegExp(r'^[0-9A-Fa-f]{8}$').hasMatch(parsed['hashHint'] as String)) {
        return FuinKeyfileMeta(
          enabled: true,
          hashHint: (parsed['hashHint'] as String).toUpperCase(),
        );
      }
    } catch (_) {}
    return const FuinKeyfileMeta(enabled: false);
  }

  Future<void> saveKeyfileMeta(String hashHint) async {
    final clean = hashHint.trim().toUpperCase();
    if (!RegExp(r'^[0-9A-F]{8}$').hasMatch(clean)) {
      throw const FormatException('Invalid keyfile hash hint');
    }
    final dir = await _resolveBaseDir();
    final target =
        File('${dir.path}${Platform.pathSeparator}$keyfileMetaFileName');
    final temp = File('${target.path}.${DateTime.now().microsecondsSinceEpoch}.tmp');
    final payload = jsonEncode(<String, dynamic>{
      'version': 1,
      'enabled': true,
      'hashHint': clean,
    });
    try {
      await temp.writeAsString(payload, flush: true);
      await temp.rename(target.path);
    } finally {
      await _deleteFileQuietly(temp);
    }
  }

  Future<void> removeKeyfileMeta() async {
    final dir = await _resolveBaseDir();
    await _deleteFileQuietly(
      File('${dir.path}${Platform.pathSeparator}$keyfileMetaFileName'),
    );
  }

  Future<void> clearVault() async {
    final dir = await _resolveBaseDir();
    await _deleteFileQuietly(
      File('${dir.path}${Platform.pathSeparator}$vaultFileName'),
    );
    await _deleteFileQuietly(
      File('${dir.path}${Platform.pathSeparator}$vaultFileName.bak'),
    );
    await _deleteFileQuietly(
      File('${dir.path}${Platform.pathSeparator}$keyfileMetaFileName'),
    );
    await _deleteFileQuietly(
      File('${dir.path}${Platform.pathSeparator}$syncStateFileName'),
    );
    try {
      final backups = await _backupDir();
      if (await backups.exists()) {
        await backups.delete(recursive: true);
      }
    } catch (_) {}

    for (final key in allSecretKeys) {
      try {
        await _secretStore.delete(key);
      } catch (_) {}
    }
  }

  static int _extractBackupTs(String fileName) {
    final raw = fileName
        .replaceFirst('fuin-backup-', '')
        .replaceFirst('.enc', '');
    return int.tryParse(raw) ?? 0;
  }

  Future<void> _deleteFileQuietly(File file) async {
    try {
      if (await file.exists()) {
        await file.delete();
      }
    } catch (_) {}
  }
}
