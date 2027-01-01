import 'dart:convert';
import 'dart:math';

import '../models/vault_entry.dart';

class VaultImportResult {
  const VaultImportResult({
    required this.format,
    required this.entries,
    required this.skippedCount,
  });

  final String format;
  final List<VaultEntry> entries;
  final int skippedCount;
}

class VaultImportException implements Exception {
  const VaultImportException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Pure Dart password manager CSV / JSON format detector and importer.
/// Supports Fuin JSON, Bitwarden JSON/CSV (rejects Bitwarden encrypted exports),
/// Chrome/Edge/Brave CSV, LastPass CSV, 1Password CSV, Firefox CSV, and generic CSV.
class VaultImporter {
  VaultImporter._();

  static final Random _rng = Random.secure();

  static String _newId() {
    final now = DateTime.now().millisecondsSinceEpoch;
    final rand = _rng.nextInt(0x7fffffff).toRadixString(36);
    return 'imp-$now-$rand';
  }

  static String stripBom(String text) {
    if (text.isNotEmpty && text.codeUnitAt(0) == 0xFEFF) {
      return text.substring(1);
    }
    return text;
  }

  static String _detectDelimiter(String clean) {
    var inQuotes = false;
    var commas = 0;
    var semis = 0;
    var tabs = 0;
    for (var i = 0; i < clean.length; i++) {
      final c = clean[i];
      if (inQuotes) {
        if (c == '"') {
          if (i + 1 < clean.length && clean[i + 1] == '"') {
            i++;
          } else {
            inQuotes = false;
          }
        }
      } else {
        if (c == '"') {
          inQuotes = true;
        } else if (c == '\r' || c == '\n') {
          break;
        } else if (c == ',') {
          commas++;
        } else if (c == ';') {
          semis++;
        } else if (c == '\t') {
          tabs++;
        }
      }
    }
    if (commas > 0) {
      if (semis > commas * 2) return ';';
      if (tabs > commas * 2) return '\t';
      return ',';
    }
    if (semis > 0) return ';';
    if (tabs > 0) return '\t';
    return ',';
  }

  /// RFC 4180 compliant CSV parser handling BOM, `sep=` directives, `;`/`\t`/`,` delimiters,
  /// multiline quoted fields, and doubled quote escapes (`""` -> `"`).
  static List<List<String>> parseCsv(String rawText) {
    var str = stripBom(rawText).replaceFirst(RegExp(r'^[\r\n]+'), '');
    if (str.trim().isEmpty) return const <List<String>>[];

    String? explicitDelim;
    final firstBreak = str.indexOf(RegExp(r'[\r\n]'));
    if (firstBreak > 0) {
      final firstLine = str.substring(0, firstBreak);
      final sepMatch =
          RegExp(r'''^\s*sep\s*=\s*([^\w\r\n "'])\s*$''', caseSensitive: false)
              .firstMatch(firstLine);
      if (sepMatch != null) {
        explicitDelim = sepMatch.group(1);
        str = str.substring(firstBreak).replaceFirst(RegExp(r'^[\r\n]+'), '');
      }
    }

    final delim = explicitDelim ?? _detectDelimiter(str);
    final rows = <List<String>>[];
    var row = <String>[];
    final field = StringBuffer();
    var inQuotes = false;

    for (var i = 0; i < str.length; i++) {
      final c = str[i];
      if (inQuotes) {
        if (c == '"') {
          if (i + 1 < str.length && str[i + 1] == '"') {
            field.write('"');
            i++;
          } else {
            inQuotes = false;
          }
        } else {
          field.write(c);
        }
      } else {
        if (c == '"') {
          inQuotes = true;
        } else if (c == delim) {
          row.add(field.toString());
          field.clear();
        } else if (c == '\r') {
          if (i + 1 < str.length && str[i + 1] == '\n') i++;
          row.add(field.toString());
          rows.add(row);
          row = <String>[];
          field.clear();
        } else if (c == '\n') {
          row.add(field.toString());
          rows.add(row);
          row = <String>[];
          field.clear();
        } else {
          field.write(c);
        }
      }
    }

    if (field.isNotEmpty || row.isNotEmpty) {
      row.add(field.toString());
      rows.add(row);
    }
    return rows;
  }

  static String detectFormat(String rawText) {
    final trimmed = stripBom(rawText).trim();
    if (trimmed.isEmpty) return 'unknown';

    if (trimmed.startsWith('{') || trimmed.startsWith('[')) {
      try {
        final decoded = jsonDecode(trimmed);
        if (decoded is Map) {
          if (decoded['encrypted'] == true &&
              (decoded.containsKey('items') || decoded.containsKey('data'))) {
            return 'bitwarden_encrypted';
          }
          if (decoded['vaults'] is Map) {
            return 'proton_pass_json';
          }
          if (decoded['accounts'] is List &&
              (decoded['accounts'] as List).any(
                (a) => a is Map && a['vaults'] is List,
              )) {
            return '1password_1pux_json';
          }
          if (decoded['items'] is List || decoded['folders'] is List) {
            return 'bitwarden_json';
          }
          if (decoded['entries'] is List) {
            return 'fuin_json';
          }
        } else if (decoded is List) {
          return 'fuin_json';
        }
      } catch (_) {}
    }

    final rows = parseCsv(trimmed);
    if (rows.isEmpty) return 'unknown';
    final headers = rows.first.map((h) => h.trim().toLowerCase()).toSet();

    if (headers.contains('login_uri') && headers.contains('login_username')) {
      return 'bitwarden_csv';
    }
    if (headers.contains('grouping') && headers.contains('extra')) {
      return 'lastpass_csv';
    }
    final has1pExtra = headers.contains('website') ||
        headers.contains('one-time password') ||
        headers.contains('favorite') ||
        headers.contains('archived') ||
        headers.contains('tags') ||
        headers.contains('vault') ||
        headers.contains('type') ||
        headers.contains('category');
    if (!has1pExtra &&
        (headers.contains('title') || headers.contains('başlık') || headers.contains('baslik')) &&
        headers.contains('url') &&
        (headers.contains('username') || headers.contains('kullanıcı adı') || headers.contains('kullanici adi')) &&
        (headers.contains('password') || headers.contains('parola') || headers.contains('şifre') || headers.contains('sifre')) &&
        (headers.contains('notes') || headers.contains('note') || headers.contains('notlar') || headers.contains('not') || headers.contains('otpauth'))) {
      return 'apple_passwords_csv';
    }
    if (headers.contains('title') &&
        (headers.contains('vault') ||
            headers.contains('website') ||
            headers.contains('one-time password') ||
            (headers.contains('url') &&
                headers.contains('password') &&
                has1pExtra))) {
      return '1password_csv';
    }
    if (headers.contains('url') &&
        headers.contains('username') &&
        headers.contains('password') &&
        headers.contains('timecreated')) {
      return 'firefox_csv';
    }
    if (headers.contains('name') &&
        headers.contains('url') &&
        headers.contains('username') &&
        headers.contains('password') &&
        headers.contains('vault')) {
      return 'proton_pass_csv';
    }
    if (headers.contains('name') &&
        headers.contains('url') &&
        headers.contains('username') &&
        headers.contains('password')) {
      return 'chrome_csv';
    }
    if (headers.contains('password') ||
        headers.contains('username') ||
        headers.contains('sifre') ||
        headers.contains('şifre')) {
      return 'generic_csv';
    }
    return 'unknown';
  }

  static String _deriveTitle(String url, String fallback) {
    if (fallback.trim().isNotEmpty) return fallback.trim();
    if (url.trim().isEmpty) return 'İçe Aktarılan Kayıt';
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

  static VaultImportResult importFromText(
    String rawText, {
    List<VaultEntry> existingEntries = const <VaultEntry>[],
    String defaultCategory = 'Diğer',
  }) {
    final format = detectFormat(rawText);
    if (format == 'bitwarden_encrypted') {
      throw const VaultImportException(
        'Bitwarden şifreli JSON dışa aktarımı desteklenmiyor. Lütfen şifresiz (unencrypted) JSON veya CSV dışa aktarın.',
      );
    }
    if (format == '1password_1pux_json') {
      throw const VaultImportException(
        '1Password .1pux export.data JSON için OnePuxImporter.parseExportData kullanın.',
      );
    }
    if (format == 'unknown') {
      throw const VaultImportException(
        'Desteklenmeyen veya boş dosya biçimi.',
      );
    }

    final existingSignatures = <String>{
      for (final e in existingEntries)
        if (!e.isDeleted) _signature(e),
    };

    final now = DateTime.now().millisecondsSinceEpoch;
    final candidates = <VaultEntry>[];

    if (format == 'bitwarden_json' ||
        format == 'fuin_json' ||
        format == 'proton_pass_json') {
      candidates.addAll(
        _importJsonCandidates(
          rawText,
          format,
          defaultCategory: defaultCategory,
          nowMs: now,
        ),
      );
    } else {
      candidates.addAll(
        _importCsvCandidates(
          rawText,
          defaultCategory: defaultCategory,
          nowMs: now,
        ),
      );
    }

    final imported = <VaultEntry>[];
    var skipped = 0;
    for (final entry in candidates) {
      final sig = _signature(entry);
      if (existingSignatures.add(sig)) {
        imported.add(entry);
      } else {
        skipped++;
      }
    }

    return VaultImportResult(
      format: format,
      entries: imported,
      skippedCount: skipped,
    );
  }

  static String _signature(VaultEntry e) {
    if (e.isCard) {
      return 'card||${e.site.trim().toLowerCase()}||${e.cardNumber.replaceAll(RegExp(r'\D'), '')}';
    }
    if (e.isNote) {
      return 'note||${e.site.trim().toLowerCase()}||${e.secureNote.trim()}';
    }
    return '${e.type}||${e.site.trim().toLowerCase()}||${e.username.trim().toLowerCase()}||${e.password}';
  }

  static List<VaultEntry> _importJsonCandidates(
    String rawText,
    String format, {
    required String defaultCategory,
    required int nowMs,
  }) {
    final decoded = jsonDecode(stripBom(rawText).trim());
    if (format == 'fuin_json') {
      final rawList = decoded is Map ? decoded['entries'] : decoded;
      if (rawList is! List) return const <VaultEntry>[];
      return rawList
          .whereType<Map>()
          .map((m) => VaultEntry.fromMap(Map<String, dynamic>.from(m)))
          .where((e) => !e.isDeleted)
          .toList();
    }

    if (format == 'proton_pass_json') {
      return _importProtonPassJson(
        decoded,
        defaultCategory: defaultCategory,
        nowMs: nowMs,
      );
    }

    // Bitwarden unencrypted JSON
    if (decoded is! Map) return const <VaultEntry>[];
    final folderMap = <String, String>{};
    if (decoded['folders'] is List) {
      for (final f in decoded['folders'] as List) {
        if (f is Map && f['id'] != null && f['name'] != null) {
          folderMap[f['id'].toString()] = f['name'].toString().trim();
        }
      }
    }

    final items = decoded['items'];
    if (items is! List) return const <VaultEntry>[];

    final out = <VaultEntry>[];
    for (final raw in items) {
      if (raw is! Map) continue;
      final bwType = raw['type'] is num ? (raw['type'] as num).toInt() : 1;
      final name = (raw['name']?.toString() ?? '').trim();
      final notes = raw['notes']?.toString() ?? '';
      final folderId = raw['folderId']?.toString();
      final cat = (folderId != null && folderMap[folderId]?.isNotEmpty == true)
          ? folderMap[folderId]!
          : defaultCategory;
      final fav = raw['favorite'] == true;

      if (bwType == 1 && raw['login'] is Map) {
        final login = raw['login'] as Map;
        String url = '';
        if (login['uris'] is List && (login['uris'] as List).isNotEmpty) {
          final firstUri = (login['uris'] as List).first;
          if (firstUri is Map && firstUri['uri'] != null) {
            url = firstUri['uri'].toString().trim();
          }
        }
        final username = login['username']?.toString() ?? '';
        final password = login['password']?.toString() ?? '';
        final totp = login['totp']?.toString() ?? '';
        if (name.isEmpty && username.isEmpty && password.isEmpty) continue;
        out.add(
          VaultEntry(
            id: _newId(),
            type: 'login',
            site: _deriveTitle(url, name),
            username: username,
            password: password,
            url: url,
            totp: totp,
            notes: notes,
            category: cat,
            fav: fav,
            created: nowMs,
            updated: nowMs,
            updatedAt: nowMs,
          ),
        );
      } else if (bwType == 2) {
        if (name.isEmpty && notes.isEmpty) continue;
        out.add(
          VaultEntry(
            id: _newId(),
            type: 'note',
            site: name.isNotEmpty ? name : 'Güvenli Not',
            secureNote: notes,
            notes: notes,
            category: cat,
            fav: fav,
            created: nowMs,
            updated: nowMs,
            updatedAt: nowMs,
          ),
        );
      } else if (bwType == 3 && raw['card'] is Map) {
        final card = raw['card'] as Map;
        final expM = card['expMonth']?.toString().padLeft(2, '0') ?? '';
        final expY = card['expYear']?.toString() ?? '';
        final shortY = expY.length > 2 ? expY.substring(expY.length - 2) : expY;
        final expiry =
            (expM.isNotEmpty && shortY.isNotEmpty) ? '$expM/$shortY' : '';
        out.add(
          VaultEntry(
            id: _newId(),
            type: 'card',
            site: name.isNotEmpty ? name : 'Kart',
            cardholderName: card['cardholderName']?.toString() ?? '',
            cardBrand: (card['brand']?.toString() ?? '').toLowerCase(),
            cardNumber: card['number']?.toString() ?? '',
            cardExpiry: expiry,
            cardCvv: card['code']?.toString() ?? '',
            notes: notes,
            category: cat,
            fav: fav,
            created: nowMs,
            updated: nowMs,
            updatedAt: nowMs,
          ),
        );
      }
    }
    return out;
  }

  static List<VaultEntry> _importProtonPassJson(
    dynamic decoded, {
    required String defaultCategory,
    required int nowMs,
  }) {
    if (decoded is! Map) return const <VaultEntry>[];
    final out = <VaultEntry>[];

    void parseItem(Map raw, String vaultCategory) {
      final data = raw['data'] is Map ? raw['data'] as Map : raw;
      final meta = data['metadata'] is Map ? data['metadata'] as Map : const {};
      final content =
          data['content'] is Map ? data['content'] as Map : const {};
      final itemType = (data['type']?.toString() ?? 'login').toLowerCase();
      final name = (meta['name']?.toString() ?? '').trim();
      final note = meta['note']?.toString() ?? '';
      final fav = raw['pinned'] == true || raw['favorite'] == true;

      if (itemType == 'note') {
        if (name.isEmpty && note.isEmpty) return;
        out.add(
          VaultEntry(
            id: _newId(),
            type: 'note',
            site: name.isNotEmpty ? name : 'Güvenli Not',
            secureNote: note,
            notes: note,
            category: vaultCategory,
            fav: fav,
            created: nowMs,
            updated: nowMs,
            updatedAt: nowMs,
          ),
        );
        return;
      }

      if (itemType == 'creditcard' || itemType == 'card') {
        final number = content['number']?.toString() ?? '';
        final cardholder = content['cardholderName']?.toString() ?? '';
        final expiry = content['expirationDate']?.toString() ?? '';
        final cvv = content['verificationNumber']?.toString() ?? '';
        if (name.isEmpty && number.isEmpty) return;
        out.add(
          VaultEntry(
            id: _newId(),
            type: 'card',
            site: name.isNotEmpty ? name : 'Kart',
            cardholderName: cardholder,
            cardNumber: number,
            cardExpiry: expiry,
            cardCvv: cvv,
            notes: note,
            category: vaultCategory,
            fav: fav,
            created: nowMs,
            updated: nowMs,
            updatedAt: nowMs,
          ),
        );
        return;
      }

      final urls = content['urls'];
      var url = '';
      if (urls is List && urls.isNotEmpty) {
        url = urls.first?.toString().trim() ?? '';
      }
      final username = (content['itemUsername']?.toString() ?? '').trim();
      final email = (content['itemEmail']?.toString() ?? '').trim();
      final finalUser = username.isNotEmpty ? username : email;
      final password = content['password']?.toString() ?? '';
      final totp = content['totpUri']?.toString() ?? '';
      if (name.isEmpty && finalUser.isEmpty && password.isEmpty && url.isEmpty) {
        return;
      }
      out.add(
        VaultEntry(
          id: _newId(),
          type: 'login',
          site: _deriveTitle(url, name),
          username: finalUser,
          password: password,
          url: url,
          totp: totp,
          notes: note,
          category: vaultCategory,
          fav: fav,
          created: nowMs,
          updated: nowMs,
          updatedAt: nowMs,
        ),
      );
    }

    final vaults = decoded['vaults'];
    if (vaults is Map) {
      for (final entry in vaults.values) {
        if (entry is! Map) continue;
        final vaultName = (entry['name']?.toString() ?? '').trim();
        final cat = vaultName.isNotEmpty ? vaultName : defaultCategory;
        final items = entry['items'];
        if (items is List) {
          for (final item in items) {
            if (item is Map) parseItem(item, cat);
          }
        }
      }
    } else if (decoded['items'] is List) {
      for (final item in decoded['items'] as List) {
        if (item is Map) parseItem(item, defaultCategory);
      }
    }

    return out;
  }

  static List<VaultEntry> _importCsvCandidates(
    String rawText, {
    required String defaultCategory,
    required int nowMs,
  }) {
    final rows = parseCsv(rawText);
    if (rows.length < 2) return const <VaultEntry>[];

    final headers = rows.first.map((h) => h.trim().toLowerCase()).toList();
    int colIndex(List<String> aliases) {
      for (final a in aliases) {
        final idx = headers.indexOf(a);
        if (idx >= 0) return idx;
      }
      return -1;
    }

    final idxTitle = colIndex(
      <String>['name', 'title', 'site', 'başlık', 'baslik', 'account'],
    );
    final idxUrl = colIndex(
      <String>['url', 'login_uri', 'website', 'uri', 'web site', 'web sitesi'],
    );
    final idxUser = colIndex(
      <String>[
        'username',
        'login_username',
        'user',
        'kullanıcı adı',
        'kullanici adi',
      ],
    );
    final idxEmail = colIndex(<String>['email', 'mail', 'e-posta']);
    final idxPass = colIndex(
      <String>['password', 'login_password', 'pass', 'parola', 'şifre', 'sifre'],
    );
    final idxTotp = colIndex(
      <String>['login_totp', 'totp', 'otpauth', 'one-time password', 'otp'],
    );
    final idxNotes = colIndex(
      <String>['note', 'notes', 'extra', 'not', 'notlar'],
    );
    final idxCat = colIndex(
      <String>['vault', 'folder', 'grouping', 'category', 'kategori', 'type'],
    );

    String cell(List<String> r, int idx) =>
        (idx >= 0 && idx < r.length) ? r[idx] : '';

    final out = <VaultEntry>[];
    for (var i = 1; i < rows.length; i++) {
      final r = rows[i];
      if (r.every((c) => c.trim().isEmpty)) continue;

      final url = cell(r, idxUrl).trim();
      final title = cell(r, idxTitle).trim();
      final primaryUser = cell(r, idxUser).trim();
      final emailFallback = cell(r, idxEmail).trim();
      final username =
          primaryUser.isNotEmpty ? primaryUser : emailFallback;
      final password = cell(r, idxPass);
      final totp = cell(r, idxTotp).trim();
      final notes = cell(r, idxNotes).trim();
      final rawCat = cell(r, idxCat).trim();

      if (title.isEmpty && url.isEmpty && username.isEmpty && password.isEmpty) {
        continue;
      }

      out.add(
        VaultEntry(
          id: _newId(),
          type: 'login',
          site: _deriveTitle(url, title),
          username: username,
          password: password,
          url: url,
          totp: totp,
          notes: notes,
          category: rawCat.isNotEmpty ? rawCat : defaultCategory,
          created: nowMs,
          updated: nowMs,
          updatedAt: nowMs,
        ),
      );
    }
    return out;
  }
}
