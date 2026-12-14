import 'dart:math' as math;

enum PasswordStrengthLevel {
  veryWeak,
  weak,
  medium,
  strong,
  veryStrong,
}

class PasswordStrengthResult {
  const PasswordStrengthResult({
    required this.score,
    required this.percent,
    required this.entropy,
    required this.level,
    required this.crackTimeEn,
    required this.crackTimeTr,
  });

  final int score;
  final int percent;
  final double entropy;
  final PasswordStrengthLevel level;
  final String crackTimeEn;
  final String crackTimeTr;
}

class PasswordGenerationResult {
  const PasswordGenerationResult({
    required this.password,
    required this.strength,
  });

  final String password;
  final PasswordStrengthResult strength;
}

class PasswordGenerator {
  PasswordGenerator._();

  static const String _upper = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ';
  static const String _lower = 'abcdefghijklmnopqrstuvwxyz';
  static const String _digits = '0123456789';
  static const String _symbols = r'!@#$%^&*()_+~`|}{[]:;?><,./-=';
  static const String _similar = 'il1Lo0O';

  static const List<String> _keyboardRows = <String>[
    '1234567890-=',
    r'!@#$%^&*()_+',
    'qwertyuiop[]',
    "asdfghjkl;'",
    'zxcvbnm,./',
    '1qaz2wsx3edc4rfv5tgb6yhn7ujm8ik,9ol.0p;/',
  ];

  static const List<String> _commonStems = <String>[
    'password',
    'passw0rd',
    'qwerty',
    'admin',
    'welcome',
    'letmein',
    'monkey',
    'dragon',
    'master',
    'shadow',
    'baseball',
    'football',
    'iloveyou',
    'trustno1',
    'sunshine',
    'princess',
    'starwars',
    'batman',
    'superman',
    'michael',
    'charlie',
    'donald',
    'mustang',
    'access',
    'secret',
    'freedom',
    'whatever',
    'computer',
    'security',
    'anker',
    'istanbul',
    'turkiye',
    'fenerbahce',
    'galatasaray',
    'besiktas',
  ];

  static final math.Random _rng = math.Random.secure();

  static int _unbiasedIndex(int maxExclusive) {
    if (maxExclusive <= 0) {
      throw ArgumentError('maxExclusive must be > 0');
    }
    if (maxExclusive == 1) return 0;
    final limit = (256 ~/ maxExclusive) * maxExclusive;
    while (true) {
      final candidate = _rng.nextInt(256);
      if (candidate < limit) {
        return candidate % maxExclusive;
      }
    }
  }

  static String _filterSimilar(String source, bool excludeSimilar) {
    if (!excludeSimilar) return source;
    final sb = StringBuffer();
    for (var i = 0; i < source.length; i++) {
      final ch = source[i];
      if (!_similar.contains(ch)) {
        sb.write(ch);
      }
    }
    return sb.toString();
  }

  static String getCharset({
    bool includeUpper = true,
    bool includeLower = true,
    bool includeDigits = true,
    bool includeSymbols = true,
    bool excludeSimilar = true,
  }) {
    final sb = StringBuffer();
    if (includeUpper) sb.write(_upper);
    if (includeLower) sb.write(_lower);
    if (includeDigits) sb.write(_digits);
    if (includeSymbols) sb.write(_symbols);
    return _filterSimilar(sb.toString(), excludeSimilar);
  }

  static PasswordGenerationResult generate({
    int length = 16,
    bool includeUpper = true,
    bool includeLower = true,
    bool includeDigits = true,
    bool includeSymbols = true,
    bool excludeSimilar = true,
    bool ensureDiversity = true,
  }) {
    final cleanLen = math.max(0, length);
    final buckets = <String>[];
    if (includeUpper) {
      final b = _filterSimilar(_upper, excludeSimilar);
      if (b.isNotEmpty) buckets.add(b);
    }
    if (includeLower) {
      final b = _filterSimilar(_lower, excludeSimilar);
      if (b.isNotEmpty) buckets.add(b);
    }
    if (includeDigits) {
      final b = _filterSimilar(_digits, excludeSimilar);
      if (b.isNotEmpty) buckets.add(b);
    }
    if (includeSymbols) {
      final b = _filterSimilar(_symbols, excludeSimilar);
      if (b.isNotEmpty) buckets.add(b);
    }

    final charset = buckets.join();
    if (charset.isEmpty || cleanLen == 0) {
      return PasswordGenerationResult(
        password: '',
        strength: calculateStrength(''),
      );
    }

    final chars = List<String>.filled(cleanLen, '');
    var cursor = 0;
    if (ensureDiversity && cleanLen >= buckets.length) {
      for (final bucket in buckets) {
        chars[cursor++] = bucket[_unbiasedIndex(bucket.length)];
      }
    }
    while (cursor < cleanLen) {
      chars[cursor++] = charset[_unbiasedIndex(charset.length)];
    }

    // Fisher-Yates unbiased shuffle
    for (var i = chars.length - 1; i > 0; i--) {
      final j = _unbiasedIndex(i + 1);
      final tmp = chars[i];
      chars[i] = chars[j];
      chars[j] = tmp;
    }

    final password = chars.join();
    return PasswordGenerationResult(
      password: password,
      strength: calculateStrength(password),
    );
  }

  static PasswordStrengthResult calculateStrength(String password) {
    if (password.isEmpty) {
      return const PasswordStrengthResult(
        score: 0,
        percent: 0,
        entropy: 0,
        level: PasswordStrengthLevel.veryWeak,
        crackTimeEn: 'instant',
        crackTimeTr: 'anında',
      );
    }

    var hasUpper = false;
    var hasLower = false;
    var hasDigit = false;
    var hasSymbol = false;

    for (var i = 0; i < password.length; i++) {
      final code = password.codeUnitAt(i);
      if (code >= 65 && code <= 90) {
        hasUpper = true;
      } else if (code >= 97 && code <= 122) {
        hasLower = true;
      } else if (code >= 48 && code <= 57) {
        hasDigit = true;
      } else {
        hasSymbol = true;
      }
    }

    var poolSize = 0;
    if (hasUpper) poolSize += 26;
    if (hasLower) poolSize += 26;
    if (hasDigit) poolSize += 10;
    if (hasSymbol) poolSize += 32;
    if (poolSize == 0) poolSize = 26;

    var entropy = password.length * (math.log(poolSize) / math.ln2);
    final uniqueCount = password.split('').toSet().length;
    if (uniqueCount < password.length * 0.65) {
      entropy *= 0.85;
    }

    final lower = password.toLowerCase();
    for (final stem in _commonStems) {
      if (lower.contains(stem)) {
        entropy -= 22;
        break;
      }
    }

    // Sequential & keyboard pattern penalties
    var seqHits = 0;
    for (var i = 0; i <= password.length - 3; i++) {
      final a = password.codeUnitAt(i);
      final b = password.codeUnitAt(i + 1);
      final c = password.codeUnitAt(i + 2);
      if ((b - a == 1 && c - b == 1) || (a - b == 1 && b - c == 1)) {
        seqHits++;
      } else if (a == b && b == c) {
        seqHits++;
      } else {
        final sub = lower.substring(i, i + 3);
        for (final row in _keyboardRows) {
          if (row.contains(sub)) {
            seqHits++;
            break;
          }
        }
      }
    }
    entropy = math.max(0.0, entropy - seqHits * 10);

    final int score;
    if (password.length < 8 || entropy < 32) {
      score = 0;
    } else if (entropy < 48) {
      score = 1;
    } else if (entropy < 64) {
      score = 2;
    } else if (entropy < 84) {
      score = 3;
    } else {
      score = 4;
    }

    final levels = PasswordStrengthLevel.values;
    const percents = <int>[20, 40, 60, 80, 100];
    final (enCrack, trCrack) = _estimateCrackTimes(entropy);

    return PasswordStrengthResult(
      score: score,
      percent: percents[score],
      entropy: entropy,
      level: levels[score],
      crackTimeEn: enCrack,
      crackTimeTr: trCrack,
    );
  }

  static (String, String) _estimateCrackTimes(double entropyBits) {
    if (entropyBits < 28) return ('less than a second', '1 saniyeden az');
    if (entropyBits < 36) return ('a few minutes', 'birkaç dakika');
    if (entropyBits < 45) return ('hours to days', 'saatler / günler');
    if (entropyBits < 56) return ('months', 'aylar');
    if (entropyBits < 70) return ('years', 'yıllar');
    if (entropyBits < 85) return ('centuries', 'yüzyıllar');
    return ('billions of years', 'milyarlarca yıl');
  }
}
