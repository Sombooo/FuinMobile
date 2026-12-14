class CardBrandInfo {
  const CardBrandInfo({
    required this.name,
    required this.brand,
    required this.maxLen,
  });

  final String name;
  final String brand;
  final int maxLen;
}

class FormattedCardNumber {
  const FormattedCardNumber({
    required this.formatted,
    required this.rawDigits,
    this.brandInfo,
  });

  final String formatted;
  final String rawDigits;
  final CardBrandInfo? brandInfo;
}

class CardFormatter {
  CardFormatter._();

  static CardBrandInfo? detectBrand(String? input) {
    if (input == null || input.isEmpty) return null;
    final digits = input.replaceAll(RegExp(r'\D'), '');
    if (digits.isEmpty) return null;

    if (RegExp(r'^9792').hasMatch(digits)) {
      return const CardBrandInfo(name: 'TROY', brand: 'troy', maxLen: 16);
    }
    if (RegExp(r'^4').hasMatch(digits)) {
      return const CardBrandInfo(name: 'VISA', brand: 'visa', maxLen: 16);
    }
    if (RegExp(r'^(5[1-5]|2[2-7])').hasMatch(digits)) {
      return const CardBrandInfo(
        name: 'MASTERCARD',
        brand: 'mastercard',
        maxLen: 16,
      );
    }
    if (RegExp(r'^3[47]').hasMatch(digits)) {
      return const CardBrandInfo(name: 'AMEX', brand: 'amex', maxLen: 15);
    }
    if (RegExp(r'^(6011|65|64[4-9])').hasMatch(digits)) {
      return const CardBrandInfo(
        name: 'DISCOVER',
        brand: 'discover',
        maxLen: 16,
      );
    }
    if (RegExp(r'^35(2[89]|[3-8][0-9])').hasMatch(digits)) {
      return const CardBrandInfo(name: 'JCB', brand: 'jcb', maxLen: 16);
    }
    if (RegExp(r'^(50|5[6-8]|6)').hasMatch(digits)) {
      return const CardBrandInfo(name: 'MAESTRO', brand: 'maestro', maxLen: 19);
    }
    return const CardBrandInfo(name: '', brand: 'generic', maxLen: 19);
  }

  static FormattedCardNumber formatCardNumber(String input) {
    final digits = input.replaceAll(RegExp(r'\D'), '');
    final brandInfo = detectBrand(digits);
    final maxDigits = brandInfo?.maxLen ?? 19;
    final cleanDigits =
        digits.length > maxDigits ? digits.substring(0, maxDigits) : digits;

    String formatted;
    if (brandInfo?.brand == 'amex') {
      final parts = <String>[
        if (cleanDigits.isNotEmpty)
          cleanDigits.substring(0, cleanDigits.length.clamp(0, 4)),
        if (cleanDigits.length > 4)
          cleanDigits.substring(4, cleanDigits.length.clamp(4, 10)),
        if (cleanDigits.length > 10)
          cleanDigits.substring(10, cleanDigits.length.clamp(10, 15)),
      ];
      formatted = parts.join(' ');
    } else {
      final parts = <String>[];
      for (var i = 0; i < cleanDigits.length; i += 4) {
        final end = (i + 4).clamp(0, cleanDigits.length);
        parts.add(cleanDigits.substring(i, end));
      }
      formatted = parts.join(' ');
    }

    return FormattedCardNumber(
      formatted: formatted,
      rawDigits: cleanDigits,
      brandInfo: brandInfo,
    );
  }

  static String formatExpiry(String input) {
    var digits = input.replaceAll(RegExp(r'\D'), '');
    if (digits.isEmpty) return '';

    if (int.parse(digits[0]) > 1) {
      digits = '0$digits';
    }
    if (digits.length > 4) digits = digits.substring(0, 4);

    if (digits.length >= 2) {
      var month = int.parse(digits.substring(0, 2));
      if (month > 12) month = 12;
      if (month == 0) month = 1;
      final mm = month.toString().padLeft(2, '0');
      final yy = digits.substring(2);
      return yy.isNotEmpty ? '$mm/$yy' : '$mm/';
    }
    return digits;
  }
}
