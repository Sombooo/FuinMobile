import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:fuin_mobile/services/autofill_merge.dart';

void main() {
  const ktBase = 'android/app/src/main/kotlin/com/sombooosteam/fuin';

  group('Android Autofill Cross-Site Isolation Regression Suite', () {
    test('BROWSER_PACKAGES includes OEM/beta/3P browsers without adding them to TRUSTED_BROWSER_CERT_SHA256', () {
      final parserSrc =
          File('$ktBase/AutofillStructureParser.kt').readAsStringSync();
      final matcherSrc =
          File('$ktBase/AutofillDomainMatcher.kt').readAsStringSync();

      const addedBrowsers = <String>[
        'com.heytap.browser',
        'com.coloros.browser',
        'com.vivo.browser',
        'com.sec.android.app.sbrowser.dev',
        'com.microsoft.emmx.beta',
        'com.microsoft.emmx.dev',
        'com.microsoft.emmx.canary',
        'com.opera.browser.beta',
        'com.yandex.browser.beta',
        'com.yandex.browser.lite',
        'com.vivaldi.browser.snapshot',
        'org.mozilla.firefox_nightly',
        'org.torproject.torbrowser',
        'org.torproject.torbrowser_alpha',
        'com.ecosia.android',
        'com.ucmobile.intl',
        'net.quetta.browser',
        'com.mycompany.app.soulbrowser',
        'com.alohamobile.browser',
        'com.qwant.liberty',
        'org.ironfoxoss.ironfox',
        'us.spotco.mulch',
      ];

      final browserSetMatch = RegExp(
        r'private val BROWSER_PACKAGES = setOf\(([\s\S]*?)\)',
      ).firstMatch(parserSrc);
      expect(browserSetMatch, isNotNull);
      final browserSetBlock = browserSetMatch!.group(1)!;

      final trustedCertMatch = RegExp(
        r'private val TRUSTED_BROWSER_CERT_SHA256:[\s\S]*?mapOf\(([\s\S]*?)\n    \)',
      ).firstMatch(matcherSrc);
      expect(trustedCertMatch, isNotNull);
      final trustedCertBlock = trustedCertMatch!.group(1)!;

      for (final pkg in addedBrowsers) {
        expect(
          browserSetBlock.contains('"$pkg"'),
          isTrue,
          reason: '$pkg must be present in BROWSER_PACKAGES',
        );
        expect(
          trustedCertBlock.contains('"$pkg"'),
          isFalse,
          reason: '$pkg must NOT be placed in TRUSTED_BROWSER_CERT_SHA256 without verified official certs',
        );
      }
    });

    test('AutofillStructureParser isolates focused window, sibling virtual hosts, cross-origin subframes, and rawWebDomain', () {
      final parserSrc =
          File('$ktBase/AutofillStructureParser.kt').readAsStringSync();

      expect(parserSrc.contains('val rawWebDomain: String? = null'), isTrue);
      expect(parserSrc.contains('private fun isVirtualHostNode('), isTrue);
      expect(
        parserSrc.contains('val focusedWindows = windowResults.filter { it.anyInputFocused }'),
        isTrue,
      );
      expect(
        parserSrc.contains('listOf(focusedWindows.last())'),
        isTrue,
      );
      expect(
        parserSrc.contains('firstNonVirtualHostDomain = if (isVirtualHost) null else firstNonVirtualHostDomain'),
        isTrue,
      );
      expect(
        parserSrc.contains('!AutofillDomainMatcher.isDomainMatch(nodeOwnDomain, inheritedDomain)'),
        isTrue,
      );
      expect(
        parserSrc.contains('distinctTopLevelDomains.size <= 1'),
        isTrue,
      );
      expect(parserSrc.contains('rawWebDomain = latestRawDomain'), isTrue);
    });

    test('AutofillDomainMatcher defines isDomainOwnedByPackage and fails closed on foreign WebView domains', () {
      final matcherSrc =
          File('$ktBase/AutofillDomainMatcher.kt').readAsStringSync();

      expect(matcherSrc.contains('fun isDomainOwnedByPackage('), isTrue);
      expect(
        matcherSrc.contains('val untrustedWebDomain = normalizeDomain(rawWebDomain)'),
        isTrue,
      );
      expect(
        matcherSrc.contains('if (untrustedWebDomain.isNotEmpty() && !isDomainOwnedByPackage(pkgLower, untrustedWebDomain))'),
        isTrue,
      );
      expect(
        matcherSrc.contains('allowedForContext'),
        isTrue,
      );
    });

    test('Service, AuthActivity, and SecureStore prevent cross-site linkedEntryIds and foreign WebView saves', () {
      final serviceSrc =
          File('$ktBase/FuinAutofillService.kt').readAsStringSync();
      final authSrc =
          File('$ktBase/AutofillAuthActivity.kt').readAsStringSync();
      final storeSrc =
          File('$ktBase/AutofillSecureStore.kt').readAsStringSync();

      // Service wiring
      expect(
        serviceSrc.contains('rawWebDomain = parsed.rawWebDomain ?: parsed.webDomain'),
        isTrue,
      );
      expect(
        serviceSrc.contains('EXTRA_HAS_WEB_DOMAIN'),
        isTrue,
      );
      expect(
        serviceSrc.contains('hasWebDomain = !parsed.rawWebDomain.isNullOrBlank()'),
        isTrue,
      );
      expect(
        serviceSrc.contains('rawWebDomain = captured.rawWebDomain'),
        isTrue,
      );

      // AuthActivity prevents linking entries on browsers/WebViews
      expect(
        authSrc.contains('const val EXTRA_HAS_WEB_DOMAIN = "EXTRA_HAS_WEB_DOMAIN"'),
        isTrue,
      );
      expect(
        authSrc.contains('!hasWebDomain &&'),
        isTrue,
      );
      expect(
        authSrc.contains('!AutofillStructureParser.isBrowserPackage(targetPackageName)'),
        isTrue,
      );

      // SecureStore neutralizes browser linkedEntryIds and blocks foreign WebView saves
      expect(
        storeSrc.contains('val isBrowser = AutofillStructureParser.isBrowserPackage(pkgLower)'),
        isTrue,
      );
      expect(
        storeSrc.contains('if (!AutofillStructureParser.isBrowserPackage(pkg))'),
        isTrue,
      );
      expect(
        storeSrc.contains('rawWebDomain: String? = webDomain'),
        isTrue,
      );
      expect(
        storeSrc.contains('!AutofillDomainMatcher.isDomainOwnedByPackage(pkgLower, untrustedWebDomain)'),
        isTrue,
      );
    });

    test('AutofillMerge Dart parity: androidapp:// yields empty domain and github != instagram', () {
      expect(
        AutofillMerge.extractNormalizedDomain('androidapp://com.instagram.android'),
        isEmpty,
      );
      expect(
        AutofillMerge.areDomainsEquivalent('github.com', 'instagram.com'),
        isFalse,
      );
      expect(
        AutofillMerge.areDomainsEquivalent('https://google.com:443@evil.com/login', 'google.com'),
        isFalse,
      );
      expect(
        AutofillMerge.extractNormalizedDomain('https://google.com:443@evil.com/login'),
        'evil.com',
      );
    });
  });
}
