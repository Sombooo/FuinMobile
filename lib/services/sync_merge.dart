import 'dart:convert';
import 'dart:math';

import '../models/vault_entry.dart';
import 'attachment_service.dart';

class SyncMergeStats {
  const SyncMergeStats({
    required this.total,
    required this.addedFromRemote,
    required this.addedFromLocal,
    required this.conflictsResolved,
    required this.identicalMatches,
  });

  final int total;
  final int addedFromRemote;
  final int addedFromLocal;
  final int conflictsResolved;
  final int identicalMatches;
}

class SyncMergeResult {
  const SyncMergeResult({
    required this.mergedEntries,
    required this.stats,
  });

  final List<Map<String, dynamic>> mergedEntries;
  final SyncMergeStats stats;
}

/// Two-way conflict-free deterministic vault merge engine (1:1 parity with Desktop & RN `sync-merge.js`).
class SyncMergeEngine {
  SyncMergeEngine._();

  static const Set<String> _allowedCardBrands = <String>{
    'troy',
    'visa',
    'mastercard',
    'amex',
    'discover',
    'jcb',
    'maestro',
    'unionpay',
    'diners',
    'generic',
  };

  static const Set<String> _forbiddenKeys = <String>{
    '__proto__',
    'constructor',
    'prototype',
  };

  static String _sanitizeCardBrand(Object? val) {
    if (val is! String) return '';
    final cleaned = val.trim().toLowerCase();
    return _allowedCardBrands.contains(cleaned) ? cleaned : '';
  }

  static List<String> _sanitizeTags(Object? raw) {
    if (raw is! List) return const <String>[];
    final seen = <String>{};
    final out = <String>[];
    for (final item in raw) {
      if (item is! String) continue;
      var cleaned = item
          .replaceFirst(RegExp(r'^#+'), '')
          .replaceAll(RegExp(r'[\u0000-\u001f\u007f]'), '')
          .trim();
      if (cleaned.length > 32) cleaned = cleaned.substring(0, 32);
      if (cleaned.isEmpty) continue;
      final lower = cleaned.toLowerCase();
      if (!seen.add(lower)) continue;
      out.add(cleaned);
      if (out.length >= 15) break;
    }
    return out;
  }

  static List<Map<String, dynamic>> _sanitizeCustomFields(Object? raw) {
    if (raw is! List) return const <Map<String, dynamic>>[];
    final out = <Map<String, dynamic>>[];
    for (final item in raw) {
      if (item is! Map) continue;
      final rawLabel = item['label'];
      var label = rawLabel is String
          ? rawLabel.replaceAll(RegExp(r'[\u0000-\u001f\u007f]'), '').trim()
          : '';
      if (label.length > 64) label = label.substring(0, 64);
      if (label.isEmpty || _forbiddenKeys.contains(label)) continue;
      final value = item['value']?.toString() ?? '';
      out.add(<String, dynamic>{
        'label': label,
        'value': value,
        'hidden': item['hidden'] == true,
      });
      if (out.length >= 20) break;
    }
    return out;
  }

  static int? _parseTimestamp(Object? val) {
    if (val is int) return val;
    if (val is num && val.isFinite) return val.toInt();
    if (val is String && val.trim().isNotEmpty) {
      final dt = DateTime.tryParse(val.trim());
      if (dt != null) return dt.millisecondsSinceEpoch;
      final n = num.tryParse(val.trim());
      if (n != null && n.isFinite) return n.toInt();
    }
    return null;
  }

  static Map<String, dynamic>? normalizeEntry(
    Map<String, dynamic> entry, {
    int? nowMs,
  }) {
    final now = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    final maxAllowedTs = now + 300000; // +5 min clock-skew ceiling

    final rawId = entry['id'];
    final idStr = rawId is String
        ? (rawId.trim().isNotEmpty ? rawId : '')
        : (rawId != null && rawId.toString().trim().isNotEmpty
            ? rawId.toString()
            : '');
    final id = idStr.isNotEmpty
        ? idStr
        : '$now-${Random.secure().nextInt(0x7fffffff).toRadixString(36)}';

    final rawUpdatedAt = _parseTimestamp(entry['updatedAt']) ??
        _parseTimestamp(entry['updated']) ??
        _parseTimestamp(entry['createdAt']) ??
        _parseTimestamp(entry['created']) ??
        now;
    var updatedAt = min(rawUpdatedAt, maxAllowedTs);

    final rawDeletedAt = _parseTimestamp(entry['deletedAt']);
    var deletedAt =
        rawDeletedAt != null ? min(rawDeletedAt, maxAllowedTs) : null;
    if (deletedAt == null && entry['isDeleted'] == true) {
      deletedAt = updatedAt;
    }
    if (deletedAt != null && deletedAt > updatedAt) {
      updatedAt = deletedAt;
    }
    final isDeleted = deletedAt != null;

    final safeBase = <String, dynamic>{};
    for (final kv in entry.entries) {
      if (!_forbiddenKeys.contains(kv.key)) {
        safeBase[kv.key] = kv.value;
      }
    }

    if (safeBase.containsKey('cardBrand')) {
      safeBase['cardBrand'] = _sanitizeCardBrand(safeBase['cardBrand']);
    }
    if (safeBase.containsKey('tags')) {
      safeBase['tags'] = _sanitizeTags(safeBase['tags']);
    }
    if (safeBase.containsKey('customFields')) {
      safeBase['customFields'] =
          _sanitizeCustomFields(safeBase['customFields']);
    }
    if (safeBase.containsKey('attachments')) {
      safeBase['attachments'] =
          AttachmentService.normalizeAttachments(safeBase['attachments']);
    }

    final rawHistory = entry['history'];
    final historyCopy = rawHistory is List
        ? rawHistory
            .whereType<Map>()
            .map((m) => Map<String, dynamic>.from(m))
            .toList()
        : <Map<String, dynamic>>[];

    return <String, dynamic>{
      ...safeBase,
      'id': id,
      'site': entry['site'] is String ? entry['site'] : '',
      'updatedAt': updatedAt,
      'updated': updatedAt,
      'deletedAt': deletedAt,
      'isDeleted': isDeleted,
      'history': historyCopy,
    };
  }

  static Map<String, dynamic> _createHistorySnapshot(
    Map<String, dynamic> entry,
    int archivedAtMs,
  ) {
    final snap = Map<String, dynamic>.from(entry)
      ..remove('history')
      ..remove('attachments');
    snap['archivedAt'] = archivedAtMs;
    return snap;
  }

  static List<Map<String, dynamic>> _mergeHistories(
    Object? winnerHistory,
    Object? loserHistory,
    Map<String, dynamic>? loserEntry,
    int nowMs,
  ) {
    final combined = <Map<String, dynamic>>[];
    final seen = <String>{};

    void addSnapshot(Object? rawSnap) {
      if (rawSnap is! Map) return;
      final snap = Map<String, dynamic>.from(rawSnap);
      final safeSite = snap['site'] is String ? snap['site'] as String : '';
      final ts = snap['updatedAt'] ?? snap['updated'] ?? 0;
      final type = snap['type'] ?? 'login';
      final del =
          snap['deletedAt'] ?? (snap['isDeleted'] == true ? 'del' : 'act');
      final key =
          '${ts}_${type}_${safeSite}_${snap['username'] ?? ''}_${snap['password'] ?? ''}_${snap['cardNumber'] ?? ''}_${snap['secureNote'] ?? ''}_${snap['note'] ?? ''}_${snap['totp'] ?? ''}_$del';
      if (seen.add(key)) {
        snap.remove('history');
        if (snap.containsKey('site')) {
          snap['site'] = safeSite;
        }
        if (snap.containsKey('cardBrand')) {
          snap['cardBrand'] = _sanitizeCardBrand(snap['cardBrand']);
        }
        combined.add(snap);
      }
    }

    if (winnerHistory is List) {
      for (final h in winnerHistory) {
        addSnapshot(h);
      }
    }
    if (loserHistory is List) {
      for (final h in loserHistory) {
        addSnapshot(h);
      }
    }
    if (loserEntry != null) {
      addSnapshot(_createHistorySnapshot(loserEntry, nowMs));
    }

    combined.sort((a, b) {
      final tsB = _parseTimestamp(b['updatedAt']) ??
          _parseTimestamp(b['updated']) ??
          0;
      final tsA = _parseTimestamp(a['updatedAt']) ??
          _parseTimestamp(a['updated']) ??
          0;
      return tsB.compareTo(tsA);
    });
    return combined;
  }

  static String _str(Map<String, dynamic> m, String k) =>
      m[k] is String ? m[k] as String : (m[k]?.toString() ?? '');

  static String _normCat(Map<String, dynamic> m) {
    final c = _str(m, 'category').trim();
    return c.isEmpty ? 'Diğer' : c;
  }

  static String _normNote(Map<String, dynamic> m) {
    final notes = _str(m, 'notes');
    return notes.isNotEmpty ? notes : _str(m, 'note');
  }

  static bool _areCoreFieldsEqual(
    Map<String, dynamic> a,
    Map<String, dynamic> b,
  ) {
    return _str(a, 'site') == _str(b, 'site') &&
        _str(a, 'username') == _str(b, 'username') &&
        _str(a, 'password') == _str(b, 'password') &&
        _normCat(a) == _normCat(b) &&
        _normNote(a) == _normNote(b) &&
        _str(a, 'url') == _str(b, 'url') &&
        _str(a, 'totp') == _str(b, 'totp') &&
        (_str(a, 'type').isEmpty ? 'login' : _str(a, 'type')) ==
            (_str(b, 'type').isEmpty ? 'login' : _str(b, 'type')) &&
        _str(a, 'cardholderName') == _str(b, 'cardholderName') &&
        _str(a, 'cardNumber') == _str(b, 'cardNumber') &&
        _str(a, 'cardExpiry') == _str(b, 'cardExpiry') &&
        _str(a, 'cardCvv') == _str(b, 'cardCvv') &&
        _str(a, 'cardPin') == _str(b, 'cardPin') &&
        _str(a, 'secureNote') == _str(b, 'secureNote') &&
        _str(a, 'sshAlgorithm') == _str(b, 'sshAlgorithm') &&
        _str(a, 'sshKeyType') == _str(b, 'sshKeyType') &&
        _str(a, 'sshPublicKey') == _str(b, 'sshPublicKey') &&
        _str(a, 'sshPrivateKey') == _str(b, 'sshPrivateKey') &&
        _str(a, 'sshFingerprint') == _str(b, 'sshFingerprint') &&
        _str(a, 'passkeyRpId') == _str(b, 'passkeyRpId') &&
        _str(a, 'passkeyCredentialId') == _str(b, 'passkeyCredentialId') &&
        _str(a, 'passkeyUserName') == _str(b, 'passkeyUserName') &&
        (_parseTimestamp(a['passkeySignCount']) ?? 0) ==
            (_parseTimestamp(b['passkeySignCount']) ?? 0) &&
        _str(a, 'passkeyPrivateKey') == _str(b, 'passkeyPrivateKey') &&
        jsonEncode(a['tags'] ?? const <Object>[]) ==
            jsonEncode(b['tags'] ?? const <Object>[]) &&
        jsonEncode(a['customFields'] ?? const <Object>[]) ==
            jsonEncode(b['customFields'] ?? const <Object>[]) &&
        AttachmentService.signatureList(a['attachments']) ==
            AttachmentService.signatureList(b['attachments']) &&
        (a['fav'] == true) == (b['fav'] == true) &&
        a['deletedAt'] == b['deletedAt'] &&
        (a['isDeleted'] == true) == (b['isDeleted'] == true);
  }

  static String _normalizeSite(Object? s) {
    final str = s is String ? s : '';
    return str
        .trim()
        .toLowerCase()
        .replaceFirst(RegExp(r'^https?://'), '')
        .replaceFirst(RegExp(r'^www\.'), '')
        .replaceFirst(RegExp(r'/+$'), '');
  }

  static String _getCredentialKey(Map<String, dynamic> e) {
    if (e['isDeleted'] == true || e['deletedAt'] != null) return '';
    final type = _str(e, 'type').trim().toLowerCase();
    final effectiveType = type.isEmpty ? 'login' : type;
    final site = _normalizeSite(e['site']);

    switch (effectiveType) {
      case 'card':
        final digits = _str(e, 'cardNumber').replaceAll(RegExp(r'\D'), '');
        if (site.isNotEmpty && digits.isNotEmpty) {
          return 'card||$site||$digits';
        }
        final last4 = _str(e, 'cardLastFour').trim();
        final exp = _str(e, 'cardExpiry').trim();
        if (site.isNotEmpty && last4.isNotEmpty) {
          return 'card4||$site||$last4||$exp';
        }
        return '';
      case 'note':
        final secNote = _str(e, 'secureNote').trim();
        final body = secNote.isNotEmpty ? secNote : _normNote(e).trim();
        if (site.isNotEmpty && body.isNotEmpty) {
          return 'note||$site||$body';
        }
        return site.isNotEmpty ? 'note_t||$site' : '';
      case 'ssh_key':
        final fp = _str(e, 'sshFingerprint').trim();
        if (fp.isNotEmpty) return 'ssh_fp||$fp';
        final pub = _str(e, 'sshPublicKey').trim();
        if (site.isNotEmpty && pub.isNotEmpty) {
          return 'ssh||$site||$pub';
        }
        return '';
      case 'passkey':
        final credId = _str(e, 'passkeyCredentialId').trim();
        if (credId.isNotEmpty) return 'pk_id||$credId';
        final rpId = _str(e, 'passkeyRpId').trim().toLowerCase();
        final pkUser = _str(e, 'passkeyUserName').trim().toLowerCase();
        if (rpId.isNotEmpty && pkUser.isNotEmpty) {
          return 'pk||$rpId||$pkUser';
        }
        return '';
      default:
        final user = _str(e, 'username').trim().toLowerCase();
        if (site.isNotEmpty && user.isNotEmpty) {
          return 'login||$site||$user';
        }
        final pw = _str(e, 'password');
        if (site.isNotEmpty && pw.isNotEmpty) {
          return 'login_pw||$site||$pw';
        }
        return '';
    }
  }

  static String _canonical(Map<String, dynamic> o) {
    return jsonEncode(<Object?>[
      _str(o, 'id'),
      _str(o, 'site'),
      _str(o, 'username'),
      _str(o, 'password'),
      _str(o, 'category'),
      _str(o, 'note'),
      _str(o, 'url'),
      _str(o, 'totp'),
      _parseTimestamp(o['updatedAt']) ?? 0,
      _parseTimestamp(o['deletedAt']) ?? 0,
    ]);
  }

  static SyncMergeResult mergeVaultEntries(
    List<Map<String, dynamic>> localEntries,
    List<Map<String, dynamic>> remoteEntries, {
    int? nowMs,
    bool preferRemoteId = false,
  }) {
    final now = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    final normLocal = localEntries
        .map((e) => normalizeEntry(e, nowMs: now))
        .whereType<Map<String, dynamic>>()
        .toList();
    final normRemote = remoteEntries
        .map((e) => normalizeEntry(e, nowMs: now))
        .whereType<Map<String, dynamic>>()
        .toList();

    final localMap = <String, Map<String, dynamic>>{};
    final localKeyMap = <String, String>{};

    for (final e in normLocal) {
      final credKey = _getCredentialKey(e);
      final id = e['id'] as String;
      final eTs = e['updatedAt'] as int;

      if (credKey.isNotEmpty && localKeyMap.containsKey(credKey)) {
        final existingId = localKeyMap[credKey]!;
        final existing = localMap[existingId];
        if (existing != null && eTs > (existing['updatedAt'] as int)) {
          localMap.remove(existingId);
          localMap[id] = e;
          localKeyMap[credKey] = id;
        }
        continue;
      }

      if (localMap.containsKey(id)) {
        final prev = localMap[id]!;
        if (eTs > (prev['updatedAt'] as int)) {
          localMap[id] = e;
        }
      } else {
        localMap[id] = e;
        if (credKey.isNotEmpty) {
          localKeyMap[credKey] = id;
        }
      }
    }

    final remoteMap = <String, Map<String, dynamic>>{};
    final remoteKeyMap = <String, String>{};

    for (final e in normRemote) {
      final credKey = _getCredentialKey(e);
      final id = e['id'] as String;
      final eTs = e['updatedAt'] as int;

      if (credKey.isNotEmpty && remoteKeyMap.containsKey(credKey)) {
        final existingId = remoteKeyMap[credKey]!;
        final existing = remoteMap[existingId];
        if (existing != null && eTs > (existing['updatedAt'] as int)) {
          remoteMap.remove(existingId);
          remoteMap[id] = e;
          remoteKeyMap[credKey] = id;
        }
        continue;
      }

      // Semantic match: unify ID when remote entry matches local by semantic key under another ID.
      if (credKey.isNotEmpty &&
          localKeyMap.containsKey(credKey) &&
          !localMap.containsKey(id)) {
        final matchedLocalId = localKeyMap[credKey]!;
        if (preferRemoteId && !localMap.containsKey(id)) {
          final existingLocal = localMap.remove(matchedLocalId);
          if (existingLocal != null) {
            localMap[id] = <String, dynamic>{...existingLocal, 'id': id};
            localKeyMap[credKey] = id;
          }
          remoteMap[id] = e;
          remoteKeyMap[credKey] = id;
        } else {
          final existingRemote = remoteMap[matchedLocalId];
          if (existingRemote == null ||
              eTs > (existingRemote['updatedAt'] as int)) {
            remoteMap[matchedLocalId] = <String, dynamic>{
              ...e,
              'id': matchedLocalId,
            };
          }
          remoteKeyMap[credKey] = matchedLocalId;
        }
        continue;
      }

      if (remoteMap.containsKey(id)) {
        final prev = remoteMap[id]!;
        if (eTs > (prev['updatedAt'] as int)) {
          remoteMap[id] = e;
        }
      } else {
        remoteMap[id] = e;
        if (credKey.isNotEmpty) {
          remoteKeyMap[credKey] = id;
        }
      }
    }

    final allIds = <String>{...localMap.keys, ...remoteMap.keys};
    final mergedRaw = <Map<String, dynamic>>[];

    var addedFromRemote = 0;
    var addedFromLocal = 0;
    var conflictsResolved = 0;
    var identicalMatches = 0;

    for (final id in allIds) {
      final loc = localMap[id];
      final rem = remoteMap[id];

      if (loc != null && rem == null) {
        mergedRaw.add(loc);
        addedFromLocal++;
      } else if (loc == null && rem != null) {
        mergedRaw.add(rem);
        addedFromRemote++;
      } else if (loc != null && rem != null) {
        if (_areCoreFieldsEqual(loc, rem)) {
          final mergedHistory =
              _mergeHistories(loc['history'], rem['history'], null, now);
          mergedRaw.add(<String, dynamic>{
            ...loc,
            'history': mergedHistory,
          });
          identicalMatches++;
        } else {
          final locTs = loc['updatedAt'] as int;
          final remTs = rem['updatedAt'] as int;
          Map<String, dynamic> winner;
          Map<String, dynamic> loser;

          if (locTs > remTs) {
            winner = loc;
            loser = rem;
          } else if (remTs > locTs) {
            winner = rem;
            loser = loc;
          } else {
            if (_canonical(loc).compareTo(_canonical(rem)) >= 0) {
              winner = loc;
              loser = rem;
            } else {
              winner = rem;
              loser = loc;
            }
          }

          final mergedHistory =
              _mergeHistories(winner['history'], loser['history'], loser, now);
          mergedRaw.add(<String, dynamic>{
            ...winner,
            'history': mergedHistory,
          });
          conflictsResolved++;
        }
      }
    }

    // Post-merge semantic dedup pass so existing duplicates collapse cleanly.
    final dedupedByKey = <String, Map<String, dynamic>>{};
    final mergedEntries = <Map<String, dynamic>>[];
    for (final entry in mergedRaw) {
      final key = _getCredentialKey(entry);
      if (key.isEmpty) {
        mergedEntries.add(entry);
        continue;
      }
      final prev = dedupedByKey[key];
      if (prev == null) {
        dedupedByKey[key] = entry;
        continue;
      }
      final entryTs = entry['updatedAt'] as int;
      final prevTs = prev['updatedAt'] as int;
      late Map<String, dynamic> winner;
      late Map<String, dynamic> loser;
      if (entryTs > prevTs ||
          (entryTs == prevTs &&
              _canonical(entry).compareTo(_canonical(prev)) >= 0)) {
        winner = entry;
        loser = prev;
      } else {
        winner = prev;
        loser = entry;
      }
      final mergedHistory = _mergeHistories(
        winner['history'],
        loser['history'],
        _areCoreFieldsEqual(winner, loser) ? null : loser,
        now,
      );
      dedupedByKey[key] = <String, dynamic>{
        ...winner,
        'history': mergedHistory,
      };
    }
    mergedEntries.addAll(dedupedByKey.values);

    mergedEntries.sort((a, b) {
      final sA = _str(a, 'site').toLowerCase();
      final sB = _str(b, 'site').toLowerCase();
      final cmp = sA.compareTo(sB);
      if (cmp != 0) return cmp;
      return _str(a, 'id').compareTo(_str(b, 'id'));
    });

    return SyncMergeResult(
      mergedEntries: mergedEntries,
      stats: SyncMergeStats(
        total: mergedEntries.length,
        addedFromRemote: addedFromRemote,
        addedFromLocal: addedFromLocal,
        conflictsResolved: conflictsResolved,
        identicalMatches: identicalMatches,
      ),
    );
  }

  /// Convenience wrapper converting `VaultEntry` lists through `mergeVaultEntries`.
  static ({List<VaultEntry> entries, SyncMergeStats stats}) mergeTypedEntries(
    List<VaultEntry> local,
    List<VaultEntry> remote,
  ) {
    final result = mergeVaultEntries(
      local.map((e) => e.toMap()).toList(),
      remote.map((e) => e.toMap()).toList(),
    );
    return (
      entries: result.mergedEntries.map(VaultEntry.fromMap).toList(),
      stats: result.stats,
    );
  }
}
