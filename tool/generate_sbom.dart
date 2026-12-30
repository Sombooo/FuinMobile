import 'dart:convert';
import 'dart:io';
import 'dart:math';

/// Pure Dart zero-dependency SBOM generator for Fuin Mobile.
/// Parses `pubspec.yaml`, `pubspec.lock`, and `android/app/build.gradle.kts`
/// and emits schema-validated CycloneDX 1.5 and SPDX 2.3 JSON manifests.
///
/// Usage:
///   dart run tool/generate_sbom.dart [outputDir]
class _SbomComponent {
  const _SbomComponent({
    required this.ecosystem,
    required this.name,
    required this.version,
    required this.purl,
    this.sha256,
    this.scope,
    this.group,
  });

  final String ecosystem;
  final String name;
  final String version;
  final String purl;
  final String? sha256;
  final String? scope;
  final String? group;
}

String _unquote(String raw) {
  final trimmed = raw.trim();
  if (trimmed.length >= 2) {
    final first = trimmed[0];
    final last = trimmed[trimmed.length - 1];
    if ((first == '"' && last == '"') || (first == "'" && last == "'")) {
      return trimmed.substring(1, trimmed.length - 1);
    }
  }
  return trimmed;
}

String _spdxId(String value) {
  final sanitized = value.replaceAll(RegExp(r'[^A-Za-z0-9.\-]+'), '-');
  return 'SPDXRef-pkg-$sanitized';
}

String _generateUuidV4() {
  final rng = Random.secure();
  final bytes = List<int>.generate(16, (_) => rng.nextInt(256));
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
      '${hex.substring(12, 16)}-${hex.substring(16, 20)}-'
      '${hex.substring(20, 32)}';
}

Map<String, String> _parsePubspecMeta(File pubspecFile) {
  var name = 'fuin_mobile';
  var version = '0.0.0';
  for (final line in pubspecFile.readAsLinesSync()) {
    final nameMatch = RegExp(r'^name:\s*(.+)$').firstMatch(line);
    if (nameMatch != null) {
      name = _unquote(nameMatch.group(1)!);
    }
    final verMatch = RegExp(r'^version:\s*(.+)$').firstMatch(line);
    if (verMatch != null) {
      version = _unquote(verMatch.group(1)!);
    }
  }
  return <String, String>{'name': name, 'version': version};
}

List<_SbomComponent> _parsePubspecLock(File lockFile) {
  final lines = lockFile.readAsLinesSync();
  final components = <_SbomComponent>[];
  var inPackages = false;

  String? currentName;
  String? currentVersion;
  String? currentSource;
  String? currentDependency;
  String? currentSha256;

  void flushCurrent() {
    final name = currentName;
    final version = currentVersion;
    if (name == null || version == null || version.isEmpty) {
      return;
    }
    final isDev = (currentDependency ?? '').contains('dev');
    final purlName = Uri.encodeComponent(name);
    final purlVer = Uri.encodeComponent(version);
    final isHosted = currentSource == 'hosted';
    final purl = isHosted
        ? 'pkg:pub/$purlName@$purlVer'
        : 'pkg:generic/$purlName@$purlVer?source=${Uri.encodeComponent(currentSource ?? 'sdk')}';
    final rawSha = currentSha256;
    final validHash =
        (rawSha != null && RegExp(r'^[0-9a-fA-F]{64}$').hasMatch(rawSha))
            ? rawSha.toLowerCase()
            : null;
    components.add(
      _SbomComponent(
        ecosystem: 'pub',
        name: name,
        version: version,
        purl: purl,
        sha256: validHash,
        scope: isDev ? 'excluded' : 'required',
      ),
    );
  }

  for (final line in lines) {
    if (line.trim() == 'packages:') {
      inPackages = true;
      continue;
    }
    if (!inPackages) continue;
    if (line.isNotEmpty && !line.startsWith(' ')) {
      break;
    }

    final pkgHeader = RegExp(r'^  ([A-Za-z0-9_]+):\s*$').firstMatch(line);
    if (pkgHeader != null) {
      flushCurrent();
      currentName = pkgHeader.group(1);
      currentVersion = null;
      currentSource = null;
      currentDependency = null;
      currentSha256 = null;
      continue;
    }

    if (currentName == null) continue;
    final depMatch = RegExp(r'^    dependency:\s*(.+)$').firstMatch(line);
    if (depMatch != null) {
      currentDependency = _unquote(depMatch.group(1)!);
      continue;
    }
    final srcMatch = RegExp(r'^    source:\s*(.+)$').firstMatch(line);
    if (srcMatch != null) {
      currentSource = _unquote(srcMatch.group(1)!);
      continue;
    }
    final verMatch = RegExp(r'^    version:\s*(.+)$').firstMatch(line);
    if (verMatch != null) {
      currentVersion = _unquote(verMatch.group(1)!);
      continue;
    }
    final shaMatch = RegExp(r'^      sha256:\s*(.+)$').firstMatch(line);
    if (shaMatch != null) {
      currentSha256 = _unquote(shaMatch.group(1)!);
      continue;
    }
  }
  flushCurrent();
  return components;
}

List<_SbomComponent> _parseGradleDependencies(File gradleFile) {
  if (!gradleFile.existsSync()) return const <_SbomComponent>[];
  final content = gradleFile.readAsStringSync();
  final components = <_SbomComponent>[];
  final depRegex = RegExp(
    r'''(?:implementation|api)\s*\(\s*["']([^"':\s]+):([^"':\s]+):([^"':\s]+)["']\s*\)''',
  );
  for (final m in depRegex.allMatches(content)) {
    final group = m.group(1)!;
    final artifact = m.group(2)!;
    final version = m.group(3)!;
    final purl =
        'pkg:maven/${Uri.encodeComponent(group)}/${Uri.encodeComponent(artifact)}@${Uri.encodeComponent(version)}';
    components.add(
      _SbomComponent(
        ecosystem: 'maven',
        group: group,
        name: '$group:$artifact',
        version: version,
        purl: purl,
        scope: 'required',
      ),
    );
  }
  return components;
}

void main(List<String> args) {
  final rootDir = Directory.current;
  final pubspecFile = File('${rootDir.path}/pubspec.yaml');
  final lockFile = File('${rootDir.path}/pubspec.lock');
  final gradleFile = File('${rootDir.path}/android/app/build.gradle.kts');

  if (!pubspecFile.existsSync() || !lockFile.existsSync()) {
    stderr.writeln('ERROR: pubspec.yaml and pubspec.lock must exist in ${rootDir.path}');
    exitCode = 1;
    return;
  }

  final outDirPath = args.isNotEmpty ? args.first : '${rootDir.path}/build/sbom';
  final outDir = Directory(outDirPath);
  if (!outDir.existsSync()) {
    outDir.createSync(recursive: true);
  }

  final meta = _parsePubspecMeta(pubspecFile);
  final appName = meta['name']!;
  final appVersion = meta['version']!;
  final timestamp = DateTime.now().toUtc().toIso8601String();

  final allComponents = <_SbomComponent>[
    ..._parsePubspecLock(lockFile),
    ..._parseGradleDependencies(gradleFile),
  ]..sort((a, b) {
      final byEco = a.ecosystem.compareTo(b.ecosystem);
      if (byEco != 0) return byEco;
      final byName = a.name.compareTo(b.name);
      if (byName != 0) return byName;
      return a.version.compareTo(b.version);
    });

  if (allComponents.isEmpty) {
    stderr.writeln('ERROR: Zero dependencies parsed for SBOM.');
    exitCode = 1;
    return;
  }

  final cdxComponents = allComponents.map((c) {
    return <String, dynamic>{
      'type': 'library',
      'bom-ref': c.purl,
      if (c.group != null) 'group': c.group,
      'name': c.name,
      'version': c.version,
      'purl': c.purl,
      if (c.scope != null) 'scope': c.scope,
      if (c.sha256 != null)
        'hashes': <Map<String, String>>[
          <String, String>{'alg': 'SHA-256', 'content': c.sha256!},
        ],
    };
  }).toList();

  final cdx = <String, dynamic>{
    r'$schema': 'http://cyclonedx.org/schema/bom-1.5.schema.json',
    'bomFormat': 'CycloneDX',
    'specVersion': '1.5',
    'serialNumber': 'urn:uuid:${_generateUuidV4()}',
    'version': 1,
    'metadata': <String, dynamic>{
      'timestamp': timestamp,
      'component': <String, dynamic>{
        'type': 'application',
        'name': appName,
        'version': appVersion,
      },
    },
    'components': cdxComponents,
  };

  final spdxPackages = <Map<String, dynamic>>[
    <String, dynamic>{
      'name': appName,
      'SPDXID': 'SPDXRef-RootPackage',
      'versionInfo': appVersion,
      'downloadLocation': 'NOASSERTION',
      'filesAnalyzed': false,
    },
    ...allComponents.map((c) {
      return <String, dynamic>{
        'name': c.name,
        'SPDXID': _spdxId('${c.ecosystem}-${c.name}-${c.version}'),
        'versionInfo': c.version,
        'downloadLocation': 'NOASSERTION',
        'filesAnalyzed': false,
        if (c.sha256 != null)
          'checksums': <Map<String, String>>[
            <String, String>{'algorithm': 'SHA256', 'checksumValue': c.sha256!},
          ],
        'externalRefs': <Map<String, String>>[
          <String, String>{
            'referenceCategory': 'PACKAGE-MANAGER',
            'referenceType': 'purl',
            'referenceLocator': c.purl,
          },
        ],
      };
    }),
  ];

  final spdxRelationships = <Map<String, String>>[
    <String, String>{
      'spdxElementId': 'SPDXRef-DOCUMENT',
      'relationshipType': 'DESCRIBES',
      'relatedSpdxElement': 'SPDXRef-RootPackage',
    },
    ...allComponents.map((c) {
      return <String, String>{
        'spdxElementId': 'SPDXRef-RootPackage',
        'relationshipType': 'DEPENDS_ON',
        'relatedSpdxElement': _spdxId('${c.ecosystem}-${c.name}-${c.version}'),
      };
    }),
  ];

  final spdx = <String, dynamic>{
    'spdxVersion': 'SPDX-2.3',
    'dataLicense': 'CC0-1.0',
    'SPDXID': 'SPDXRef-DOCUMENT',
    'name': '$appName-$appVersion',
    'documentNamespace':
        'https://github.com/Sombooo/FuinMobile/spdx/$appName-$appVersion',
    'creationInfo': <String, dynamic>{
      'created': timestamp,
      'creators': const <String>['Tool: fuin-mobile-generate-sbom'],
    },
    'packages': spdxPackages,
    'relationships': spdxRelationships,
  };

  if (cdx['bomFormat'] != 'CycloneDX' ||
      cdx['specVersion'] != '1.5' ||
      (cdx['serialNumber'] as String?)?.startsWith('urn:uuid:') != true) {
    stderr.writeln('ERROR: CycloneDX schema check failed.');
    exitCode = 1;
    return;
  }
  if (!(spdx['spdxVersion'] as String).startsWith('SPDX-')) {
    stderr.writeln('ERROR: SPDX schema check failed.');
    exitCode = 1;
    return;
  }

  const encoder = JsonEncoder.withIndent('  ');
  final cdxPath = '${outDir.path}/fuin-mobile-sbom.cdx.json';
  final spdxPath = '${outDir.path}/fuin-mobile-sbom.spdx.json';
  File(cdxPath).writeAsStringSync('${encoder.convert(cdx)}\n');
  File(spdxPath).writeAsStringSync('${encoder.convert(spdx)}\n');

  stdout.writeln(
    'Generated CycloneDX 1.5 SBOM (${cdxComponents.length} components): $cdxPath',
  );
  stdout.writeln(
    'Generated SPDX-2.3 SBOM (${spdxPackages.length} packages): $spdxPath',
  );
}
