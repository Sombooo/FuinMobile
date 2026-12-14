import 'package:material_ui/material_ui.dart';

import '../../theme/fuin_theme.dart';

class SyntaxPasswordText extends StatelessWidget {
  const SyntaxPasswordText({
    super.key,
    required this.value,
    this.fontSize = 14,
    this.maxLines,
    this.overflow,
    this.selectable = false,
  });

  final String value;
  final double fontSize;
  final int? maxLines;
  final TextOverflow? overflow;
  final bool selectable;

  @override
  Widget build(BuildContext context) {
    final colors = context.fuin;
    final spans = <TextSpan>[];
    for (var i = 0; i < value.length; i++) {
      final ch = value[i];
      final code = ch.codeUnitAt(0);
      final isDigit = code >= 48 && code <= 57;
      final isLetter =
          (code >= 65 && code <= 90) || (code >= 97 && code <= 122);
      final color = isDigit
          ? colors.pwDigit
          : (isLetter ? colors.pwLetter : colors.pwSymbol);
      spans.add(TextSpan(text: ch, style: TextStyle(color: color)));
    }

    final baseStyle = FuinTypography.mono(
      fontSize: fontSize,
      fontWeight: FontWeight.w600,
      height: 1.35,
      letterSpacing: 0.4,
    );

    if (selectable) {
      return SelectableText.rich(
        TextSpan(style: baseStyle, children: spans),
        maxLines: maxLines,
      );
    }

    return Text.rich(
      TextSpan(style: baseStyle, children: spans),
      maxLines: maxLines,
      overflow: overflow ?? TextOverflow.ellipsis,
    );
  }
}
