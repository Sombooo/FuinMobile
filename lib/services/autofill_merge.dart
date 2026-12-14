import 'dart:math';

import '../models/vault_entry.dart';

class AutofillMergeResult {
  const AutofillMergeResult({
    required this.entries,
    required this.changed,
    required this.acknowledgedIds,
  });

  final List<VaultEntry> entries;
  final bool changed;
  final List<String> acknowledgedIds;
}

/// Pure domain normalization, ccTLD/multi-tenant equivalence, and pending-save merger
/// for Android Autofill & Passkey two-phase saves (`autofillMerge.js` parity).
class AutofillMerge {
  AutofillMerge._();

  static const Set<String> _compoundPublicSuffixes = <String>{
    'com.tr', 'org.tr', 'edu.tr', 'gov.tr', 'net.tr', 'bel.tr', 'k12.tr',
    'gen.tr', 'av.tr', 'dr.tr', 'pol.tr', 'tsk.tr',
    'co.uk', 'org.uk', 'gov.uk', 'ac.uk',
    'com.au', 'net.au', 'org.au',
    'co.jp', 'ne.jp', 'or.jp',
    'com.br', 'com.mx', 'co.in', 'co.nz', 'co.za', 'co.kr',
  };

  static const Set<String> _standardCctldSlds = <String>{
    'co', 'com', 'net', 'org', 'gov', 'edu', 'ac', 'or', 'ne', 'go',
    'gob', 'mil', 'biz', 'info', 'gen', 'web', 'nom', 'bel', 'pol', 'k12',
    'av', 'bbs', 'dr', 'firm', 'ind', 'kep', 'me', 'tsk',
  };

  static const Set<String> _multiTenantSuffixes = <String>{
    'github.io', 'gitlab.io', 'vercel.app', 'netlify.app', 'pages.dev',
    'firebaseapp.com', 'web.app', 'blogspot.com', 'herokuapp.com',
    'onrender.com', 'workers.dev', 'fly.dev', 'railway.app',
    'wordpress.com', 'tumblr.com', 'azurewebsites.net', 'appspot.com',
    'cloudfront.net', 'run.app', 'replit.app', 'hf.space',
    'webflow.io', 'notion.site', 'itch.io',
    'trycloudflare.com', 'pythonanywhere.com',
    '000webhostapp.com', 'amplifyapp.com', 'amazonaws.com', 'azureedge.net',
    'azurestaticapps.net', 'b-cdn.net', 'blob.core.windows.net',
    'cloudfunctions.net', 'codesandbox.io', 'core.windows.net', 'csb.app',
    'ddns.net', 'deno.dev', 'duckdns.org', 'elasticbeanstalk.com', 'eu.org',
    'fastly.net', 'framer.app', 'ghost.io', 'glitch.me', 'googleapis.com',
    'myshopify.com', 'neocities.org', 'ngrok-free.app', 'ngrok-free.dev',
    'ngrok.io', 'on.aws', 'pantheonsite.io', 'pipedream.net', 'r2.dev',
    'render.com', 's3.amazonaws.com', 'substack.com', 'surge.sh',
    'trafficmanager.net', 'uk.com', 'up.railway.app', 'us.com', 'wixsite.com',
  };

  static bool _isIpLiteral(String host) {
    final h = host.toLowerCase().trim().replaceAll(RegExp(r'^\[|\]$'), '');
    if (h.isEmpty) return false;
    if (h.contains(':')) {
      return RegExp(r'^[0-9a-f:.]+$').hasMatch(h);
    }
    final parts = h.split('.');
    if (parts.length == 4 &&
        parts.every((p) => RegExp(r'^\d{1,3}$').hasMatch(p))) {
      return true;
    }
    return parts.length >= 2 &&
        parts.every((p) => RegExp(r'^\d+$').hasMatch(p));
  }

  /// Extracts a lowercase hostname while stripping `user:pass@` BEFORE `:port`
  /// to prevent `https://google.com:443@evil.com/login` host-confusion attacks.
  static String extractNormalizedDomain(String? rawUrl) {
    if (rawUrl == null || rawUrl.isEmpty) return '';
    final trimmed = rawUrl.trim().toLowerCase();
    if (trimmed.isEmpty || trimmed.startsWith('androidapp://')) return '';

    final withoutScheme =
        trimmed.replaceFirst(RegExp(r'^[a-z][a-z0-9+.-]*://'), '');
    final authorityPart = withoutScheme.split(RegExp(r'[/?#]')).first;
    final atIdx = authorityPart.lastIndexOf('@');
    final hostPort =
        atIdx >= 0 ? authorityPart.substring(atIdx + 1) : authorityPart;

    if (hostPort.startsWith('[')) {
      final endBracket = hostPort.indexOf(']');
      if (endBracket > 1) {
        final ipv6 = hostPort.substring(1, endBracket).trim();
        return ipv6.contains(':') && RegExp(r'^[0-9a-f:.]+$').hasMatch(ipv6)
            ? ipv6
            : '';
      }
      return '';
    }

    final colonCount = ':'.allMatches(hostPort).length;
    if (colonCount > 1 && RegExp(r'^[0-9a-f:.]+$').hasMatch(hostPort)) {
      return hostPort.trim();
    }

    final host = hostPort
        .split(':')
        .first
        .replaceFirst(RegExp(r'^www\.'), '')
        .replaceFirst(RegExp(r'\.+$'), '')
        .trim();

    return host.contains('.') ? host : '';
  }

  static String? getRegistrableDomain(String? host) {
    final clean = (host ?? '')
        .toLowerCase()
        .trim()
        .replaceAll(RegExp(r'^\[|\]$'), '');
    if (clean.isEmpty) return null;
    if (_isIpLiteral(clean)) return clean;

    final parts = clean.split('.').where((p) => p.isNotEmpty).toList();
    if (parts.length < 2) return null;

    final tld = parts[parts.length - 1];
    final sld = parts[parts.length - 2];
    final lastTwo = '$sld.$tld';
    final isCompound = _compoundPublicSuffixes.contains(lastTwo) ||
        (tld.length == 2 &&
            RegExp(r'^[a-z]{2}$').hasMatch(tld) &&
            _standardCctldSlds.contains(sld));

    if (isCompound) {
      if (parts.length < 3) return null;
      return '${parts[parts.length - 3]}.$lastTwo';
    }
    return lastTwo;
  }

  static bool areDomainsEquivalent(String? domainA, String? domainB) {
    final q = extractNormalizedDomain(domainA);
    final e = extractNormalizedDomain(domainB);
    if (q.isEmpty || e.isEmpty) return false;
    if (q == e) return true;
    if (_isIpLiteral(q) || _isIpLiteral(e)) return false;

    String? matchedMt;
    for (final mt in _multiTenantSuffixes) {
      if (q == mt || e == mt || q.endsWith('.$mt') || e.endsWith('.$mt')) {
        if (matchedMt == null || mt.length > matchedMt.length) {
          matchedMt = mt;
        }
      }
    }
    if (matchedMt != null) {
      if (q == matchedMt || e == matchedMt) return false;
      final minLenHost = q.length <= e.length ? q : e;
      return (q.endsWith('.$e') || e.endsWith('.$q')) &&
          minLenHost.split('.').length > matchedMt.split('.').length;
    }

    final qReg = getRegistrableDomain(q);
    final eReg = getRegistrableDomain(e);
    return qReg != null && qReg == eReg;
  }

  static String _newId(int now) {
    final rand = Random.secure().nextInt(0x7fffffff).toRadixString(36);
    return 'af-$now-$rand';
  }

  /// Merges captured Android Autofill/Passkey pending saves into active decrypted entries.
  static AutofillMergeResult mergePendingSaves(
    List<VaultEntry> entries,
    List<Map<String, dynamic>> pendingSaves,
  ) {
    if (pendingSaves.isEmpty) {
      return AutofillMergeResult(
        entries: entries,
        changed: false,
        acknowledgedIds: const <String>[],
      );
    }

    final updated = List<VaultEntry>.from(entries);
    final ackIds = <String>[];
    var changed = false;

    for (final saved in pendingSaves) {
      final savedId = (saved['id']?.toString() ?? '').trim();
      final rawTs = saved['updatedAt'] ?? saved['createdAt'];
      final now = rawTs is num ? rawTs.toInt() : DateTime.now().millisecondsSinceEpoch;
      final kind = saved['kind']?.toString() ?? '';

      if (kind == 'passkey_create') {
        final rpId =
            (saved['passkeyRpId']?.toString() ?? '').trim().toLowerCase();
        final credId = (saved['passkeyCredentialId']?.toString() ?? '').trim();
        final privKey = saved['passkeyPrivateKey']?.toString() ?? '';
        if (rpId.isEmpty || credId.isEmpty || privKey.isEmpty) {
          if (savedId.isNotEmpty) ackIds.add(savedId);
          continue;
        }

        final exists = updated.any(
          (item) =>
              !item.isDeleted &&
              item.type == 'passkey' &&
              item.extra['passkeyCredentialId']?.toString() == credId,
        );
        if (!exists) {
          final rpName =
              (saved['passkeyRpName']?.toString() ?? rpId).trim();
          final pkTitle = (saved['site']?.toString() ??
                  saved['title']?.toString() ??
                  rpName)
              .trim();
          final pkUser = (saved['passkeyUserName']?.toString() ??
                  saved['username']?.toString() ??
                  rpId)
              .trim();
          updated.insert(
            0,
            VaultEntry(
              id: savedId.isNotEmpty ? savedId : _newId(now),
              type: 'passkey',
              site: pkTitle,
              username: pkUser,
              url: (saved['url']?.toString() ?? 'https://$rpId').trim(),
              created: now,
              updated: now,
              updatedAt: now,
              passkeyRpId: rpId,
              passkeyUserName: pkUser,
              passkeyAlg:
                  saved['passkeyAlg'] is num ? (saved['passkeyAlg'] as num).toInt() : -7,
              passkeySignCount: saved['passkeySignCount'] is num
                  ? max(0, (saved['passkeySignCount'] as num).toInt())
                  : 0,
              extra: <String, dynamic>{
                'passkeyRpName': rpName,
                'passkeyCredentialId': credId,
                'passkeyUserHandle':
                    saved['passkeyUserHandle']?.toString() ?? '',
                'passkeyPublicKeySpki':
                    saved['passkeyPublicKeySpki']?.toString() ?? '',
                'passkeyPrivateKey': privKey,
              },
            ),
          );
          changed = true;
        }
        if (savedId.isNotEmpty) ackIds.add(savedId);
        continue;
      }

      if (kind == 'passkey_signcount') {
        final credId = (saved['passkeyCredentialId']?.toString() ?? '').trim();
        final nextCount = saved['passkeySignCount'] is num
            ? (saved['passkeySignCount'] as num).toInt()
            : -1;
        if (credId.isNotEmpty && nextCount >= 0) {
          final pkIdx = updated.indexWhere(
            (item) =>
                !item.isDeleted &&
                item.type == 'passkey' &&
                item.extra['passkeyCredentialId']?.toString() == credId,
          );
          if (pkIdx >= 0 && nextCount > updated[pkIdx].passkeySignCount) {
            updated[pkIdx] = updated[pkIdx].copyWith(
              passkeySignCount: nextCount,
              updated: now,
              updatedAt: now,
            );
            changed = true;
          }
        }
        if (savedId.isNotEmpty) ackIds.add(savedId);
        continue;
      }

      final savedPass = saved['password']?.toString() ?? '';
      if (savedPass.isEmpty) {
        if (savedId.isNotEmpty) ackIds.add(savedId);
        continue;
      }

      final savedUser = (saved['username']?.toString() ?? '').trim();
      final savedUrl = (saved['url']?.toString() ?? '').trim();
      final savedDomain = extractNormalizedDomain(
        (saved['domain']?.toString().isNotEmpty == true)
            ? saved['domain']?.toString()
            : savedUrl,
      );
      final savedSite = (saved['site']?.toString().trim().isNotEmpty == true)
          ? saved['site']!.toString().trim()
          : ((saved['title']?.toString().trim().isNotEmpty == true)
              ? saved['title']!.toString().trim()
              : (savedDomain.isNotEmpty ? savedDomain : 'Yeni Kayıt'));

      final existingIdx = updated.indexWhere((item) {
        if (item.isDeleted) return false;
        if (item.username.trim().toLowerCase() != savedUser.toLowerCase()) {
          return false;
        }
        if (savedDomain.isNotEmpty) {
          final itemDomain = extractNormalizedDomain(item.url).isNotEmpty
              ? extractNormalizedDomain(item.url)
              : extractNormalizedDomain(item.site);
          if (itemDomain.isNotEmpty &&
              areDomainsEquivalent(itemDomain, savedDomain)) {
            return true;
          }
        }
        if (savedUrl.isNotEmpty &&
            item.url.trim().toLowerCase() == savedUrl.toLowerCase()) {
          return true;
        }
        return false;
      });

      if (existingIdx >= 0) {
        final prev = updated[existingIdx];
        if (prev.password != savedPass) {
          final nextHistory = <VaultPasswordHistoryItem>[
            if (prev.password != null && prev.password.toString().isNotEmpty)
              VaultPasswordHistoryItem(password: prev.password, date: now),
            ...prev.history,
          ].take(5).toList();
          updated[existingIdx] = prev.copyWith(
            password: savedPass,
            history: nextHistory,
            updated: now,
            updatedAt: now,
          );
          changed = true;
        }
      } else {
        updated.insert(
          0,
          VaultEntry(
            id: savedId.isNotEmpty ? savedId : _newId(now),
            type: 'login',
            site: savedSite,
            username: savedUser,
            password: savedPass,
            url: savedUrl,
            created: now,
            updated: now,
            updatedAt: now,
          ),
        );
        changed = true;
      }

      if (savedId.isNotEmpty) ackIds.add(savedId);
    }

    return AutofillMergeResult(
      entries: updated,
      changed: changed,
      acknowledgedIds: ackIds,
    );
  }
}
