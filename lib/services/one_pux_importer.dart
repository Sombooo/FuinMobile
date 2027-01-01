import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import '../crypto/fuin_crypto.dart';
import '../models/vault_entry.dart';
import 'attachment_service.dart';
import 'vault_importer.dart';

/// Pure Dart (zero new pub deps) 1Password `.1pux` ZIP + `export.data` importer.
/// Mirrors Desktop `services/importers/onePuxImporter.js` 1:1.
class OnePuxImporter {
  OnePuxImporter._();

  static const int maxZipEntries = 10000;
  static const int maxExportDataBytes = 50 * 1024 * 1024;
  static const int maxTotalArchiveBytes = 64 * 1024 * 1024;
  static const int maxCustomFields = 20;
  static const int maxPasswordHistory = 5;
  static const int maxTags = 20;

  static final Random _rng = Random.secure();

  static final Uint32List _crcTable = () {
    final table = Uint32List(256);
    for (var i = 0; i < 256; i++) {
      var c = i;
      for (var k = 0; k < 8; k++) {
        c = (c & 1) != 0 ? (0xedb88320 ^ (c >>> 1)) : (c >>> 1);
      }
      table[i] = c;
    }
    return table;
  }();

  static int crc32(Uint8List bytes) {
    var crc = 0xffffffff;
    for (var i = 0; i < bytes.length; i++) {
      crc = _crcTable[(crc ^ bytes[i]) & 0xff] ^ (crc >>> 8);
    }
    return (crc ^ 0xffffffff) & 0xffffffff;
  }

  static bool looksLikeZip(Uint8List bytes) {
    return bytes.length >= 4 &&
        bytes[0] == 0x50 &&
        bytes[1] == 0x4b &&
        bytes[2] == 0x03 &&
        bytes[3] == 0x04;
  }

  static String _newId() {
    final now = DateTime.now().millisecondsSinceEpoch;
    final rand = _rng.nextInt(0x7fffffff).toRadixString(36);
    return '1pux-$now-$rand';
  }

  static String _validateEntryName(String rawName) {
    if (rawName.isEmpty) {
      throw const VaultImportException('Geçersiz ZIP girdi adı.');
    }
    if (rawName.contains('\u0000') || rawName.contains('\\')) {
      throw VaultImportException('Güvensiz ZIP girdi yolu: $rawName');
    }
    if (rawName.startsWith('/') || RegExp(r'^[a-zA-Z]:').hasMatch(rawName)) {
      throw VaultImportException('Mutlak ZIP yolu reddedildi: $rawName');
    }
    final parts = rawName.split('/');
    final normalized = <String>[];
    for (final p in parts) {
      if (p.isEmpty || p == '.') continue;
      if (p == '..') {
        throw VaultImportException('ZIP dizin atlama (traversal) reddedildi: $rawName');
      }
      normalized.add(p);
    }
    final joined = normalized.join('/');
    if (joined.isEmpty) {
      throw const VaultImportException('Geçersiz ZIP girdi yolu.');
    }
    return rawName.endsWith('/') ? '$joined/' : joined;
  }

  static int _findEocdOffset(ByteData view, int len) {
    if (len < 22) {
      throw const VaultImportException('Geçersiz .1pux arşivi: dosya çok küçük.');
    }
    final minOff = len - 65557 > 0 ? len - 65557 : 0;
    for (var i = len - 22; i >= minOff; i--) {
      if (view.getUint32(i, Endian.little) == 0x06054b50) {
        final commentLen = view.getUint16(i + 20, Endian.little);
        if (i + 22 + commentLen == len) return i;
      }
    }
    throw const VaultImportException(
      'Geçersiz .1pux arşivi: Central Directory sonu bulunamadı.',
    );
  }

  static Uint8List _inflateRawBounded(Uint8List compressed, int maxBytes) {
    final filter = RawZLibFilter.inflateFilter(raw: true);
    final out = BytesBuilder(copy: false);
    final collectedChunks = <Uint8List>[];
    var total = 0;

    void zeroizeCollected() {
      for (final c in collectedChunks) {
        FuinCrypto.zeroize(c);
      }
      collectedChunks.clear();
    }

    try {
      const chunkSize = 16 * 1024;
      for (var off = 0; off < compressed.length; off += chunkSize) {
        final end = (off + chunkSize < compressed.length)
            ? off + chunkSize
            : compressed.length;
        filter.process(compressed, off, end);
        List<int>? chunk;
        while ((chunk = filter.processed(flush: false)) != null) {
          final u = chunk is Uint8List ? chunk : Uint8List.fromList(chunk!);
          collectedChunks.add(u);
          total += u.length;
          if (total > maxBytes) {
            zeroizeCollected();
            throw const VaultImportException(
              'Arşiv içi dosya izin verilen boyut sınırını aşıyor.',
            );
          }
          out.add(u);
        }
      }
      List<int>? tail;
      while ((tail = filter.processed(flush: true)) != null) {
        final u = tail is Uint8List ? tail : Uint8List.fromList(tail!);
        collectedChunks.add(u);
        total += u.length;
        if (total > maxBytes) {
          zeroizeCollected();
          throw const VaultImportException(
            'Arşiv içi dosya izin verilen boyut sınırını aşıyor.',
          );
        }
        out.add(u);
      }
      return out.toBytes();
    } catch (_) {
      zeroizeCollected();
      rethrow;
    }
  }

  /// Extracts `export.data` and eligible `files/*` attachments using Central Directory
  /// headers so streaming bit-3 data-descriptor `.1pux` archives work reliably.
  static ({Uint8List exportData, Map<String, Uint8List> files}) extractZipEntries(
    Uint8List archiveBytes, {
    int maxExportBytes = maxExportDataBytes,
    int maxAttachmentBytes = AttachmentService.maxAttachmentBytes,
    int maxVaultAttBytes = AttachmentService.maxVaultAttachmentBytes,
    int maxTotalDecompressedBytes = maxTotalArchiveBytes,
    int maxAttachmentAttempts = 200,
  }) {
    if (archiveBytes.isEmpty || archiveBytes.length > maxTotalArchiveBytes) {
      throw const VaultImportException('Geçersiz .1pux arşiv boyutu.');
    }

    final view = ByteData.sublistView(archiveBytes);
    final len = archiveBytes.length;
    final eocdOff = _findEocdOffset(view, len);
    final totalEntries = view.getUint16(eocdOff + 10, Endian.little);
    final cdSize = view.getUint32(eocdOff + 12, Endian.little);
    final cdOffset = view.getUint32(eocdOff + 16, Endian.little);

    if (totalEntries == 0 || totalEntries > maxZipEntries) {
      throw const VaultImportException('Geçersiz .1pux arşiv girdi sayısı.');
    }
    if (cdOffset + cdSize > eocdOff) {
      throw const VaultImportException('Bozuk .1pux Central Directory sınırları.');
    }

    Uint8List? exportData;
    final files = <String, Uint8List>{};
    final seenNames = <String>{};
    var totalAttBytes = 0;
    var totalDecompressedBytes = 0;
    var attDecompressAttempts = 0;
    final cdEnd = cdOffset + cdSize;
    var pos = cdOffset;

    try {
      for (var i = 0; i < totalEntries; i++) {
        if (pos + 46 > cdEnd) {
          throw const VaultImportException('Kesilmiş Central Directory girdisi.');
        }
        if (view.getUint32(pos, Endian.little) != 0x02014b50) {
          throw const VaultImportException('Geçersiz Central Directory imzası.');
        }

        final flags = view.getUint16(pos + 8, Endian.little);
        final method = view.getUint16(pos + 10, Endian.little);
        final expectedCrc = view.getUint32(pos + 16, Endian.little);
        final compSize = view.getUint32(pos + 20, Endian.little);
        final uncompSize = view.getUint32(pos + 24, Endian.little);
        final nameLen = view.getUint16(pos + 28, Endian.little);
        final extraLen = view.getUint16(pos + 30, Endian.little);
        final commentLen = view.getUint16(pos + 32, Endian.little);
        final lfhOff = view.getUint32(pos + 42, Endian.little);

        if (pos + 46 + nameLen + extraLen + commentLen > cdEnd) {
          throw const VaultImportException('Kesilmiş Central Directory üstverisi.');
        }
        final rawName = utf8.decode(
          archiveBytes.sublist(pos + 46, pos + 46 + nameLen),
          allowMalformed: false,
        );
        pos += 46 + nameLen + extraLen + commentLen;

        final entryName = _validateEntryName(rawName);
        if (entryName.endsWith('/')) continue;

        if ((flags & 0x01) != 0) {
          throw const VaultImportException(
            'Şifrelenmiş .1pux ZIP girdileri desteklenmiyor.',
          );
        }

        final isExportData = entryName == 'export.data';
        final isAttachment = entryName.startsWith('files/') && entryName.length > 6;
        if (!isExportData && !isAttachment) continue;

        if (!seenNames.add(entryName)) {
          throw VaultImportException('Yinelenen ZIP girdisi reddedildi: $entryName');
        }

        final sizeLimit = isExportData ? maxExportBytes : maxAttachmentBytes;
        if (uncompSize > sizeLimit) {
          if (isExportData) {
            throw const VaultImportException(
              'export.data izin verilen maksimum boyutu aşıyor.',
            );
          }
          continue;
        }
        if (isAttachment) {
          if (attDecompressAttempts >= maxAttachmentAttempts) continue;
          if (totalAttBytes + uncompSize > maxVaultAttBytes) continue;
        }
        if (totalDecompressedBytes >= maxTotalDecompressedBytes) {
          if (isExportData) {
            throw const VaultImportException(
              'Arşiv toplam açma bütçesi aşıldı.',
            );
          }
          continue;
        }
        if (method != 0 && method != 8) {
          if (isExportData) {
            throw VaultImportException('Desteklenmeyen ZIP sıkıştırma yöntemi: $method');
          }
          continue;
        }

        if (lfhOff + 30 > len || view.getUint32(lfhOff, Endian.little) != 0x04034b50) {
          throw const VaultImportException('Geçersiz Local File Header.');
        }
        final lfhNameLen = view.getUint16(lfhOff + 26, Endian.little);
        final lfhExtraLen = view.getUint16(lfhOff + 28, Endian.little);
        final dataStart = lfhOff + 30 + lfhNameLen + lfhExtraLen;
        final dataEnd = dataStart + compSize;
        if (dataStart > len || dataEnd > len || dataEnd < dataStart) {
          throw const VaultImportException('ZIP veri konumu sınırların dışında.');
        }

        final remainingBudget = maxTotalDecompressedBytes - totalDecompressedBytes;
        final effectiveLimit = sizeLimit < remainingBudget ? sizeLimit : remainingBudget;
        final compressed = Uint8List.sublistView(archiveBytes, dataStart, dataEnd);
        if (isAttachment) attDecompressAttempts++;

        Uint8List data;
        if (method == 0) {
          if (compressed.length > effectiveLimit) {
            if (isExportData) {
              throw const VaultImportException(
                'export.data izin verilen maksimum boyutu aşıyor.',
              );
            }
            totalDecompressedBytes += effectiveLimit;
            continue;
          }
          data = Uint8List.fromList(compressed);
        } else {
          try {
            data = _inflateRawBounded(compressed, effectiveLimit);
          } on VaultImportException {
            totalDecompressedBytes += effectiveLimit;
            if (isExportData) rethrow;
            continue;
          } catch (e) {
            totalDecompressedBytes += effectiveLimit;
            if (isExportData) {
              throw VaultImportException('export.data açılamadı: $e');
            }
            continue;
          }
        }

        totalDecompressedBytes += data.length;
        final actualCrc = crc32(data);
        if (actualCrc != expectedCrc) {
          FuinCrypto.zeroize(data);
          throw VaultImportException('CRC-32 uyuşmazlığı: $entryName');
        }

        if (isExportData) {
          exportData = data;
        } else {
          if (totalAttBytes + data.length > maxVaultAttBytes) {
            FuinCrypto.zeroize(data);
            continue;
          }
          totalAttBytes += data.length;
          files[entryName] = data;
        }
      }

      if (exportData == null) {
        throw const VaultImportException('.1pux arşivi içinde export.data bulunamadı.');
      }

      return (exportData: exportData, files: files);
    } catch (_) {
      FuinCrypto.zeroize(exportData);
      for (final f in files.values) {
        FuinCrypto.zeroize(f);
      }
      files.clear();
      rethrow;
    }
  }

  static Future<VaultImportResult> importFromBytes(
    Uint8List archiveBytes, {
    List<VaultEntry> existingEntries = const <VaultEntry>[],
    String defaultCategory = 'Diğer',
    int maxExportBytes = maxExportDataBytes,
  }) async {
    final extracted = extractZipEntries(
      archiveBytes,
      maxExportBytes: maxExportBytes,
    );
    try {
      final jsonText = utf8.decode(extracted.exportData, allowMalformed: false);
      return await parseExportData(
        jsonText,
        existingEntries: existingEntries,
        defaultCategory: defaultCategory,
        fileMap: extracted.files,
      );
    } finally {
      FuinCrypto.zeroize(extracted.exportData);
      for (final f in extracted.files.values) {
        FuinCrypto.zeroize(f);
      }
    }
  }

  static int _normalizeTsMs(Object? raw, int fallback) {
    if (raw is! num || !raw.isFinite || raw <= 0) return fallback;
    final v = raw.toDouble();
    return v < 1e12 ? (v * 1000).round() : v.round();
  }

  static String _deriveTitle(String url, String fallback) {
    if (fallback.trim().isNotEmpty) return fallback.trim();
    if (url.trim().isEmpty) return '1Password Item';
    final androidMatch =
        RegExp(r'^android://[^@]+@([^/\s?#]+)', caseSensitive: false)
            .firstMatch(url);
    if (androidMatch != null && androidMatch.group(1) != null) {
      return androidMatch.group(1)!;
    }
    final parsed = Uri.tryParse(url.trim());
    if (parsed != null && parsed.host.isNotEmpty) return parsed.host;
    return url.trim();
  }

  static String _normalizeCardBrand(String raw) {
    switch (raw.trim().toLowerCase()) {
      case 'mc':
      case 'mastercard':
      case 'master card':
        return 'Mastercard';
      case 'visa':
        return 'Visa';
      case 'amex':
      case 'american express':
        return 'Amex';
      case 'discover':
        return 'Discover';
      case 'troy':
        return 'Troy';
      case 'jcb':
        return 'JCB';
      case 'maestro':
        return 'Maestro';
      default:
        return '';
    }
  }

  static String _formatCardExpiry(
    Object? monthYear, [
    String monthVal = '',
    String yearVal = '',
  ]) {
    if (monthYear != null && monthYear.toString().isNotEmpty) {
      final s = monthYear.toString().replaceAll(RegExp(r'\D'), '');
      if (s.length == 6) {
        return '${s.substring(4, 6)}/${s.substring(2, 4)}';
      }
      if (s.length == 4) {
        return '${s.substring(2, 4)}/${s.substring(0, 2)}';
      }
    }
    final m = monthVal.replaceAll(RegExp(r'\D'), '');
    final y = yearVal.replaceAll(RegExp(r'\D'), '');
    if (m.isNotEmpty && y.isNotEmpty) {
      final mm = m.padLeft(2, '0');
      final yy = y.length > 2 ? y.substring(y.length - 2) : y.padLeft(2, '0');
      return '$mm/$yy';
    }
    return '';
  }

  static String _extractPrimaryUrl(Map<dynamic, dynamic> overview) {
    final direct = overview['url'];
    if (direct is String && direct.trim().isNotEmpty) return direct.trim();
    final urls = overview['urls'];
    if (urls is List) {
      for (final u in urls) {
        if (u is String && u.trim().isNotEmpty) return u.trim();
        if (u is Map && u['url'] is String && (u['url'] as String).trim().isNotEmpty) {
          return (u['url'] as String).trim();
        }
      }
    }
    return '';
  }

  static List<String> _sanitizeTags(Object? rawTags) {
    if (rawTags is! List) return const <String>[];
    final seen = <String>{};
    final out = <String>[];
    for (final t in rawTags) {
      if (out.length >= maxTags) break;
      if (t is! String) continue;
      final clean = t.trim();
      if (clean.isEmpty) continue;
      final bounded = clean.length > 48 ? clean.substring(0, 48) : clean;
      if (seen.add(bounded.toLowerCase())) out.add(bounded);
    }
    return out;
  }

  static ({
    String text,
    bool hidden,
    String totp,
    Map<String, dynamic>? sshKey,
    Map<String, dynamic>? file,
  }) _extractFieldScalar(Map<dynamic, dynamic> field) {
    final val = field['value'];
    if (val is String) {
      return (text: val, hidden: false, totp: '', sshKey: null, file: null);
    }
    if (val is num || val is bool) {
      return (text: val.toString(), hidden: false, totp: '', sshKey: null, file: null);
    }
    if (val is! Map) {
      return (text: '', hidden: false, totp: '', sshKey: null, file: null);
    }
    if (val['totp'] is String && (val['totp'] as String).trim().isNotEmpty) {
      return (text: '', hidden: true, totp: (val['totp'] as String).trim(), sshKey: null, file: null);
    }
    if (val['sshKey'] is Map) {
      return (
        text: '',
        hidden: true,
        totp: '',
        sshKey: Map<String, dynamic>.from(val['sshKey'] as Map),
        file: null,
      );
    }
    if (val['file'] is Map) {
      return (
        text: '',
        hidden: false,
        totp: '',
        sshKey: null,
        file: Map<String, dynamic>.from(val['file'] as Map),
      );
    }
    if (val['concealed'] is String) {
      return (text: val['concealed'] as String, hidden: true, totp: '', sshKey: null, file: null);
    }
    if (val['creditCardNumber'] is String) {
      return (text: val['creditCardNumber'] as String, hidden: true, totp: '', sshKey: null, file: null);
    }
    if (val['creditCardType'] is String) {
      return (text: val['creditCardType'] as String, hidden: false, totp: '', sshKey: null, file: null);
    }
    if (val['string'] is String) {
      return (text: val['string'] as String, hidden: false, totp: '', sshKey: null, file: null);
    }
    if (val['email'] is Map && (val['email'] as Map)['email_address'] is String) {
      return (
        text: (val['email'] as Map)['email_address'] as String,
        hidden: false,
        totp: '',
        sshKey: null,
        file: null,
      );
    }
    if (val['url'] is String) {
      return (text: val['url'] as String, hidden: false, totp: '', sshKey: null, file: null);
    }
    if (val['phone'] is String) {
      return (text: val['phone'] as String, hidden: false, totp: '', sshKey: null, file: null);
    }
    if (val['monthYear'] != null) {
      return (text: _formatCardExpiry(val['monthYear']), hidden: false, totp: '', sshKey: null, file: null);
    }
    return (text: '', hidden: false, totp: '', sshKey: null, file: null);
  }

  static List<VaultPasswordHistoryItem> _buildHistory(
    Map<dynamic, dynamic> details,
    int nowMs,
  ) {
    final rawHist = details['passwordHistory'];
    if (rawHist is! List) return const <VaultPasswordHistoryItem>[];
    final out = <VaultPasswordHistoryItem>[];
    for (final h in rawHist) {
      if (h is! Map) continue;
      final pw = h['value'];
      if (pw is! String || pw.isEmpty) continue;
      out.add(
        VaultPasswordHistoryItem(
          password: pw,
          date: _normalizeTsMs(h['time'], nowMs),
        ),
      );
    }
    out.sort((a, b) => b.date.compareTo(a.date));
    return out.length > maxPasswordHistory
        ? out.sublist(0, maxPasswordHistory)
        : out;
  }

  static Future<VaultAttachment?> _lookupAttachment(
    Map<String, Uint8List>? fileMap,
    String? documentId,
    String? fileName,
    int currentVaultBytes,
  ) async {
    if (fileMap == null || fileMap.isEmpty || documentId == null || documentId.isEmpty) {
      return null;
    }
    final prefix = 'files/${documentId}___';
    String? matchedKey;
    if (fileName != null && fileName.isNotEmpty) {
      final exact = '$prefix$fileName';
      if (fileMap.containsKey(exact)) matchedKey = exact;
    }
    if (matchedKey == null) {
      for (final k in fileMap.keys) {
        if (k.startsWith(prefix)) {
          matchedKey = k;
          break;
        }
      }
    }
    if (matchedKey == null) return null;
    final bin = fileMap[matchedKey]!;
    if (bin.isEmpty || bin.length > AttachmentService.maxAttachmentBytes) return null;
    if (currentVaultBytes + bin.length > AttachmentService.maxVaultAttachmentBytes) {
      return null;
    }
    final name = (fileName != null && fileName.isNotEmpty)
        ? fileName
        : matchedKey.substring(prefix.length);
    return AttachmentService.buildFromBytes(name, bin);
  }

  static String _signature(VaultEntry e) {
    if (e.isCard) {
      return 'card||${e.site.trim().toLowerCase()}||${e.cardNumber.replaceAll(RegExp(r'\D'), '')}';
    }
    if (e.isNote) {
      return 'note||${e.site.trim().toLowerCase()}||${e.secureNote.trim()}';
    }
    if (e.type == 'ssh_key') {
      if (e.sshFingerprint.isNotEmpty) return 'ssh||fp||${e.sshFingerprint}';
      if (e.sshPublicKey.isNotEmpty) return 'ssh||pub||${e.sshPublicKey}';
    }
    return '${e.type}||${e.site.trim().toLowerCase()}||${e.username.trim().toLowerCase()}||${e.password}';
  }

  static Future<VaultImportResult> parseExportData(
    String rawJson, {
    List<VaultEntry> existingEntries = const <VaultEntry>[],
    String defaultCategory = 'Diğer',
    Map<String, Uint8List>? fileMap,
  }) async {
    final clean = VaultImporter.stripBom(rawJson).trim();
    final decoded = jsonDecode(clean);
    if (decoded is! Map || decoded['accounts'] is! List) {
      throw const VaultImportException('Geçersiz 1Password .1pux export.data yapısı.');
    }

    final existingSigs = <String>{
      for (final e in existingEntries)
        if (!e.isDeleted) _signature(e),
    };
    final imported = <VaultEntry>[];
    var skipped = 0;
    var vaultAttBytes = 0;
    final nowMs = DateTime.now().millisecondsSinceEpoch;

    for (final account in decoded['accounts'] as List) {
      if (account is! Map || account['vaults'] is! List) continue;
      for (final vault in account['vaults'] as List) {
        if (vault is! Map) continue;
        final attrs = vault['attrs'] is Map ? vault['attrs'] as Map : const {};
        final vaultName = (attrs['name']?.toString() ?? '').trim();
        final category = vaultName.isNotEmpty ? vaultName : defaultCategory;
        final items = vault['items'];
        if (items is! List) continue;

        for (final rawItem in items) {
          if (rawItem is! Map) continue;
          final state = (rawItem['state']?.toString() ?? 'active').toLowerCase();
          if (state == 'trashed' || state == 'deleted') {
            skipped++;
            continue;
          }

          final overview = rawItem['overview'] is Map
              ? rawItem['overview'] as Map
              : const {};
          final details = rawItem['details'] is Map
              ? rawItem['details'] as Map
              : const {};
          final catUuid = (rawItem['categoryUuid']?.toString() ?? '').trim();
          final fav = (rawItem['favIndex'] is num && (rawItem['favIndex'] as num) > 0) ||
              rawItem['favorite'] == true;
          final created = _normalizeTsMs(rawItem['createdAt'], nowMs);
          final updated = _normalizeTsMs(rawItem['updatedAt'], created);
          final url = _extractPrimaryUrl(overview);
          final title = _deriveTitle(url, overview['title']?.toString() ?? '');
          final tags = _sanitizeTags(overview['tags']);
          final notesPlain = details['notesPlain'] is String
              ? details['notesPlain'] as String
              : '';

          final attachments = <VaultAttachment>[];
          if (details['documentAttributes'] is Map) {
            final doc = details['documentAttributes'] as Map;
            final att = await _lookupAttachment(
              fileMap,
              doc['documentId']?.toString(),
              doc['fileName']?.toString(),
              vaultAttBytes,
            );
            if (att != null) {
              attachments.add(att);
              vaultAttBytes += att.size;
            }
          }
          if (details['sections'] is List) {
            for (final sec in details['sections'] as List) {
              if (sec is! Map || sec['fields'] is! List) continue;
              for (final f in sec['fields'] as List) {
                if (attachments.length >= AttachmentService.maxAttachmentsPerEntry) break;
                if (f is! Map) continue;
                final scalar = _extractFieldScalar(f);
                if (scalar.file != null) {
                  final att = await _lookupAttachment(
                    fileMap,
                    scalar.file!['documentId']?.toString(),
                    scalar.file!['fileName']?.toString(),
                    vaultAttBytes,
                  );
                  if (att != null) {
                    attachments.add(att);
                    vaultAttBytes += att.size;
                  }
                }
              }
            }
          }

          VaultEntry? candidate;

          if (catUuid == '001' || catUuid == '005' || catUuid == 'Login' || catUuid == 'Password') {
            var username = '';
            var password = '';
            if (details['loginFields'] is List) {
              for (final f in details['loginFields'] as List) {
                if (f is! Map) continue;
                final desig = (f['designation']?.toString() ?? '').toLowerCase();
                final fType = (f['fieldType']?.toString() ?? '').toUpperCase();
                final fName = (f['name']?.toString() ?? '').toLowerCase();
                final val = f['value'] is String ? f['value'] as String : '';
                if (username.isEmpty && (desig == 'username' || fName == 'username' || fName == 'email')) {
                  username = val.trim();
                } else if (password.isEmpty && (desig == 'password' || fType == 'P' || fName == 'password')) {
                  password = val;
                }
              }
            }
            if (password.isEmpty && details['password'] is String) {
              password = details['password'] as String;
            }

            var totp = '';
            final customFields = <VaultCustomField>[];
            if (details['sections'] is List) {
              for (final sec in details['sections'] as List) {
                if (sec is! Map || sec['fields'] is! List) continue;
                for (final f in sec['fields'] as List) {
                  if (f is! Map) continue;
                  final scalar = _extractFieldScalar(f);
                  if (scalar.totp.isNotEmpty && totp.isEmpty) {
                    totp = scalar.totp;
                    continue;
                  }
                  if (scalar.file != null) continue;
                  if (scalar.text.isNotEmpty && customFields.length < maxCustomFields) {
                    final label = (f['title'] ?? f['name'] ?? f['id'] ?? 'Field').toString().trim();
                    customFields.add(
                      VaultCustomField(
                        label: label.length > 64 ? label.substring(0, 64) : label,
                        value: scalar.text,
                        hidden: scalar.hidden,
                      ),
                    );
                  }
                }
              }
            }
            if (password.isNotEmpty || attachments.isNotEmpty) {
              candidate = VaultEntry(
                id: _newId(),
                type: 'login',
                site: title,
                username: username,
                password: password,
                url: url,
                totp: totp,
                notes: notesPlain,
                category: category,
                fav: fav,
                created: created,
                updated: updated,
                updatedAt: updated,
                tags: tags,
                customFields: customFields,
                attachments: attachments,
                history: _buildHistory(details, nowMs),
              );
            }
          } else if (catUuid == '002' || catUuid == 'CreditCard') {
            var cardholder = '';
            var cardNumber = '';
            var cardExpiry = '';
            var expM = '';
            var expY = '';
            var cardCvv = '';
            var cardPin = '';
            var cardBrand = '';
            final customFields = <VaultCustomField>[];

            if (details['sections'] is List) {
              for (final sec in details['sections'] as List) {
                if (sec is! Map || sec['fields'] is! List) continue;
                for (final f in sec['fields'] as List) {
                  if (f is! Map) continue;
                  final idKey = (f['id'] ?? f['name'] ?? '').toString().trim().toLowerCase();
                  final titleKey = (f['title'] ?? '').toString().trim().toLowerCase();
                  final scalar = _extractFieldScalar(f);
                  final rawVal = f['value'];

                  if (rawVal is Map && rawVal['monthYear'] != null) {
                    cardExpiry = _formatCardExpiry(rawVal['monthYear']);
                    continue;
                  }
                  if (idKey == 'ccnum' || titleKey == 'card number' || idKey == 'cc_number') {
                    cardNumber = scalar.text.trim();
                  } else if (idKey == 'cardholder' || titleKey == 'cardholder name') {
                    cardholder = scalar.text.trim();
                  } else if (idKey == 'cvv' || titleKey == 'verification number') {
                    cardCvv = scalar.text.trim();
                  } else if (idKey == 'pin' || titleKey == 'pin') {
                    cardPin = scalar.text.trim();
                  } else if (idKey == 'type' || titleKey == 'card type') {
                    cardBrand = _normalizeCardBrand(scalar.text);
                  } else if (idKey == 'expiry' || titleKey == 'expiry date') {
                    if (cardExpiry.isEmpty) cardExpiry = scalar.text.trim();
                  } else if (idKey == 'expiry_month' || titleKey == 'expiration month') {
                    expM = scalar.text.trim();
                  } else if (idKey == 'expiry_year' || titleKey == 'expiration year') {
                    expY = scalar.text.trim();
                  } else if (scalar.text.isNotEmpty && scalar.file == null && customFields.length < maxCustomFields) {
                    final label = (f['title'] ?? f['id'] ?? 'Field').toString().trim();
                    customFields.add(
                      VaultCustomField(
                        label: label.length > 64 ? label.substring(0, 64) : label,
                        value: scalar.text,
                        hidden: scalar.hidden,
                      ),
                    );
                  }
                }
              }
            }
            if (cardExpiry.isEmpty && (expM.isNotEmpty || expY.isNotEmpty)) {
              cardExpiry = _formatCardExpiry(null, expM, expY);
            }
            final digits = cardNumber.replaceAll(RegExp(r'\D'), '');
            if (cardNumber.isNotEmpty || cardholder.isNotEmpty || notesPlain.isNotEmpty || attachments.isNotEmpty) {
              candidate = VaultEntry(
                id: _newId(),
                type: 'card',
                site: title,
                cardholderName: cardholder,
                cardNumber: cardNumber,
                cardLastFour: digits.length >= 4 ? digits.substring(digits.length - 4) : '',
                cardBrand: cardBrand,
                cardExpiry: cardExpiry,
                cardCvv: cardCvv,
                cardPin: cardPin,
                notes: notesPlain,
                category: category,
                fav: fav,
                created: created,
                updated: updated,
                updatedAt: updated,
                tags: tags,
                customFields: customFields,
                attachments: attachments,
              );
            }
          } else if (catUuid == '110' || catUuid == 'SSHKey') {
            var privKey = '';
            var pubKey = '';
            var fp = '';
            var keyType = '';
            final lines = <String>[if (notesPlain.isNotEmpty) notesPlain];
            if (details['sections'] is List) {
              for (final sec in details['sections'] as List) {
                if (sec is! Map || sec['fields'] is! List) continue;
                for (final f in sec['fields'] as List) {
                  if (f is! Map) continue;
                  final scalar = _extractFieldScalar(f);
                  if (scalar.sshKey != null) {
                    final sk = scalar.sshKey!;
                    if (sk['privateKey'] is String) privKey = sk['privateKey'] as String;
                    if (sk['metadata'] is Map) {
                      final md = sk['metadata'] as Map;
                      if (md['publicKey'] is String) pubKey = md['publicKey'] as String;
                      if (md['fingerprint'] is String) fp = md['fingerprint'] as String;
                      if (md['keyType'] is String) keyType = md['keyType'] as String;
                    }
                    continue;
                  }
                  final k = (f['id'] ?? f['title'] ?? '').toString().toLowerCase();
                  if (k.contains('private') && scalar.text.isNotEmpty) {
                    privKey = scalar.text;
                  } else if (k.contains('public') && scalar.text.isNotEmpty) {
                    pubKey = scalar.text;
                  } else if (k.contains('fingerprint') && scalar.text.isNotEmpty) {
                    fp = scalar.text;
                  } else if (k.contains('type') && scalar.text.isNotEmpty) {
                    keyType = scalar.text;
                  } else if (scalar.text.isNotEmpty) {
                    lines.add('${f['title'] ?? f['id']}: ${scalar.text}');
                  }
                }
              }
            }
            if (privKey.isNotEmpty || pubKey.isNotEmpty) {
              candidate = VaultEntry(
                id: _newId(),
                type: 'ssh_key',
                site: title,
                notes: lines.join('\n'),
                sshPrivateKey: privKey,
                sshPublicKey: pubKey,
                sshFingerprint: fp,
                sshKeyType: keyType.isNotEmpty ? keyType : pubKey.split(RegExp(r'\s+')).first,
                category: category,
                fav: fav,
                created: created,
                updated: updated,
                updatedAt: updated,
                tags: tags,
                attachments: attachments,
              );
            } else {
              final text = lines.join('\n').trim();
              if (text.isNotEmpty || attachments.isNotEmpty) {
                candidate = VaultEntry(
                  id: _newId(),
                  type: 'note',
                  site: title,
                  secureNote: text,
                  notes: text,
                  category: category,
                  fav: fav,
                  created: created,
                  updated: updated,
                  updatedAt: updated,
                  tags: tags,
                  attachments: attachments,
                );
              }
            }
          } else {
            final parts = <String>[if (notesPlain.trim().isNotEmpty) notesPlain];
            if (details['sections'] is List) {
              for (final sec in details['sections'] as List) {
                if (sec is! Map || sec['fields'] is! List) continue;
                for (final f in sec['fields'] as List) {
                  if (f is! Map) continue;
                  final scalar = _extractFieldScalar(f);
                  if (scalar.file != null) continue;
                  if (scalar.totp.isNotEmpty) {
                    parts.add('${f['title'] ?? f['id'] ?? 'OTP'}: ${scalar.totp}');
                  } else if (scalar.text.isNotEmpty) {
                    parts.add('${f['title'] ?? f['id'] ?? 'Field'}: ${scalar.text}');
                  }
                }
              }
            }
            final combined = parts.join('\n').trim();
            if (combined.isNotEmpty || attachments.isNotEmpty) {
              candidate = VaultEntry(
                id: _newId(),
                type: 'note',
                site: title,
                secureNote: combined,
                notes: combined,
                category: category,
                fav: fav,
                created: created,
                updated: updated,
                updatedAt: updated,
                tags: tags,
                attachments: attachments,
              );
            }
          }

          if (candidate == null) {
            skipped++;
            continue;
          }
          if (existingSigs.add(_signature(candidate))) {
            imported.add(candidate);
          } else {
            skipped++;
          }
        }
      }
    }

    return VaultImportResult(
      format: '1password_1pux',
      entries: imported,
      skippedCount: skipped,
    );
  }
}
