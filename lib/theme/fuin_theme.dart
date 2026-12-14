import 'package:material_ui/material_ui.dart';

/// Fuin Warm Dark & Warm Paper color tokens matching Desktop (`renderer/style.css`)
/// and Mobile (`src/theme.js`) 1:1.
@immutable
class FuinColors extends ThemeExtension<FuinColors> {
  const FuinColors({
    required this.bg,
    required this.paper,
    required this.card,
    required this.border,
    required this.border2,
    required this.borderSubtle,
    required this.text,
    required this.muted,
    required this.placeholder,
    required this.accent,
    required this.accentBright,
    required this.accentTint,
    required this.accent2,
    required this.red,
    required this.redTint,
    required this.green,
    required this.amber,
    required this.amberTint,
    required this.pwLetter,
    required this.pwDigit,
    required this.pwSymbol,
  });

  final Color bg;
  final Color paper;
  final Color card;
  final Color border;
  final Color border2;
  final Color borderSubtle;
  final Color text;
  final Color muted;
  final Color placeholder;
  final Color accent;
  final Color accentBright;
  final Color accentTint;
  final Color accent2;
  final Color red;
  final Color redTint;
  final Color green;
  final Color amber;
  final Color amberTint;
  final Color pwLetter;
  final Color pwDigit;
  final Color pwSymbol;

  static const FuinColors dark = FuinColors(
    bg: Color(0xFF1A1816),
    paper: Color(0xFF222019),
    card: Color(0xFF2A2720),
    border: Color(0xFF3D3830),
    border2: Color(0xFF5A5248),
    borderSubtle: Color(0xFF524B40),
    text: Color(0xFFE8E2D8),
    muted: Color(0xFFA69D92),
    placeholder: Color(0xFF9C9388),
    accent: Color(0xFF5A9A6E),
    accentBright: Color(0xFF6BB382),
    accentTint: Color.fromRGBO(90, 154, 110, 0.14),
    accent2: Color(0xFFC88040),
    red: Color(0xFFD45A4A),
    redTint: Color.fromRGBO(212, 90, 74, 0.14),
    green: Color(0xFF5A9A6E),
    amber: Color(0xFFD4982A),
    amberTint: Color.fromRGBO(200, 128, 64, 0.15),
    pwLetter: Color(0xFFE8E2D8),
    pwDigit: Color(0xFF6FB899),
    pwSymbol: Color(0xFFE09662),
  );

  static const FuinColors light = FuinColors(
    bg: Color(0xFFF5F0E8),
    paper: Color(0xFFEDE8DF),
    card: Color(0xFFE8E2D8),
    border: Color(0xFFC8C0B0),
    border2: Color(0xFFB0A898),
    borderSubtle: Color(0xFF9A9183),
    text: Color(0xFF2A2520),
    muted: Color(0xFF645B53),
    placeholder: Color(0xFF6C635A),
    accent: Color(0xFF3D6B4F),
    accentBright: Color(0xFF4B8260),
    accentTint: Color.fromRGBO(61, 107, 79, 0.12),
    accent2: Color(0xFF8B4513),
    red: Color(0xFFA0342A),
    redTint: Color.fromRGBO(160, 52, 42, 0.12),
    green: Color(0xFF3D6B4F),
    amber: Color(0xFFB07020),
    amberTint: Color.fromRGBO(176, 112, 32, 0.13),
    pwLetter: Color(0xFF2A2520),
    pwDigit: Color(0xFF2C6E58),
    pwSymbol: Color(0xFFB85D2E),
  );

  @override
  FuinColors copyWith({
    Color? bg,
    Color? paper,
    Color? card,
    Color? border,
    Color? border2,
    Color? borderSubtle,
    Color? text,
    Color? muted,
    Color? placeholder,
    Color? accent,
    Color? accentBright,
    Color? accentTint,
    Color? accent2,
    Color? red,
    Color? redTint,
    Color? green,
    Color? amber,
    Color? amberTint,
    Color? pwLetter,
    Color? pwDigit,
    Color? pwSymbol,
  }) {
    return FuinColors(
      bg: bg ?? this.bg,
      paper: paper ?? this.paper,
      card: card ?? this.card,
      border: border ?? this.border,
      border2: border2 ?? this.border2,
      borderSubtle: borderSubtle ?? this.borderSubtle,
      text: text ?? this.text,
      muted: muted ?? this.muted,
      placeholder: placeholder ?? this.placeholder,
      accent: accent ?? this.accent,
      accentBright: accentBright ?? this.accentBright,
      accentTint: accentTint ?? this.accentTint,
      accent2: accent2 ?? this.accent2,
      red: red ?? this.red,
      redTint: redTint ?? this.redTint,
      green: green ?? this.green,
      amber: amber ?? this.amber,
      amberTint: amberTint ?? this.amberTint,
      pwLetter: pwLetter ?? this.pwLetter,
      pwDigit: pwDigit ?? this.pwDigit,
      pwSymbol: pwSymbol ?? this.pwSymbol,
    );
  }

  @override
  FuinColors lerp(ThemeExtension<FuinColors>? other, double t) {
    if (other is! FuinColors) return this;
    return FuinColors(
      bg: Color.lerp(bg, other.bg, t)!,
      paper: Color.lerp(paper, other.paper, t)!,
      card: Color.lerp(card, other.card, t)!,
      border: Color.lerp(border, other.border, t)!,
      border2: Color.lerp(border2, other.border2, t)!,
      borderSubtle: Color.lerp(borderSubtle, other.borderSubtle, t)!,
      text: Color.lerp(text, other.text, t)!,
      muted: Color.lerp(muted, other.muted, t)!,
      placeholder: Color.lerp(placeholder, other.placeholder, t)!,
      accent: Color.lerp(accent, other.accent, t)!,
      accentBright: Color.lerp(accentBright, other.accentBright, t)!,
      accentTint: Color.lerp(accentTint, other.accentTint, t)!,
      accent2: Color.lerp(accent2, other.accent2, t)!,
      red: Color.lerp(red, other.red, t)!,
      redTint: Color.lerp(redTint, other.redTint, t)!,
      green: Color.lerp(green, other.green, t)!,
      amber: Color.lerp(amber, other.amber, t)!,
      amberTint: Color.lerp(amberTint, other.amberTint, t)!,
      pwLetter: Color.lerp(pwLetter, other.pwLetter, t)!,
      pwDigit: Color.lerp(pwDigit, other.pwDigit, t)!,
      pwSymbol: Color.lerp(pwSymbol, other.pwSymbol, t)!,
    );
  }
}

extension FuinColorsContext on BuildContext {
  FuinColors get fuin => Theme.of(this).extension<FuinColors>() ?? FuinColors.dark;
}

class FuinTypography {
  FuinTypography._();

  static TextStyle mono({
    double fontSize = 13,
    FontWeight fontWeight = FontWeight.w500,
    Color? color,
    double? height,
    double? letterSpacing,
  }) {
    return TextStyle(
      fontFamily: 'GeistMono',
      fontSize: fontSize,
      fontWeight: fontWeight,
      color: color,
      height: height,
      letterSpacing: letterSpacing,
      fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
    );
  }
}

class FuinTheme {
  FuinTheme._();

  static ThemeData build(FuinColors colors, Brightness brightness) {
    final colorScheme = ColorScheme(
      brightness: brightness,
      primary: colors.accent,
      onPrimary: colors.bg,
      primaryContainer: colors.accentTint,
      onPrimaryContainer: colors.accent,
      secondary: colors.accent,
      onSecondary: colors.bg,
      secondaryContainer: colors.accentTint,
      onSecondaryContainer: colors.accent,
      error: colors.red,
      onError: colors.bg,
      surface: colors.paper,
      onSurface: colors.text,
      surfaceContainerHighest: colors.card,
    );

    final sageOverlay = WidgetStateProperty.resolveWith<Color?>((states) {
      if (states.contains(WidgetState.pressed)) {
        return colors.accent.withValues(alpha: 0.14);
      }
      if (states.contains(WidgetState.hovered) ||
          states.contains(WidgetState.focused)) {
        return colors.accent.withValues(alpha: 0.08);
      }
      return null;
    });

    final filledOverlay = WidgetStateProperty.resolveWith<Color?>((states) {
      if (states.contains(WidgetState.pressed)) {
        return colors.bg.withValues(alpha: 0.14);
      }
      if (states.contains(WidgetState.hovered) ||
          states.contains(WidgetState.focused)) {
        return colors.bg.withValues(alpha: 0.08);
      }
      return null;
    });

    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      fontFamily: 'Geist',
      colorScheme: colorScheme,
      scaffoldBackgroundColor: colors.bg,
      canvasColor: colors.bg,
      cardColor: colors.card,
      dividerColor: colors.border,
      splashFactory: NoSplash.splashFactory,
      splashColor: colors.accent.withValues(alpha: 0.10),
      highlightColor: colors.accent.withValues(alpha: 0.08),
      hoverColor: colors.accent.withValues(alpha: 0.06),
      focusColor: colors.accent.withValues(alpha: 0.08),
      textButtonTheme: TextButtonThemeData(
        style: ButtonStyle(overlayColor: sageOverlay),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: ButtonStyle(overlayColor: sageOverlay),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: ButtonStyle(overlayColor: filledOverlay),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: ButtonStyle(overlayColor: sageOverlay),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: colors.paper,
        indicatorColor: colors.accentTint,
        surfaceTintColor: Colors.transparent,
        overlayColor: WidgetStatePropertyAll<Color>(
          colors.accent.withValues(alpha: 0.08),
        ),
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: colors.paper,
        foregroundColor: colors.text,
        elevation: 0,
        scrolledUnderElevation: 0,
        surfaceTintColor: Colors.transparent,
      ),
      dividerTheme: DividerThemeData(
        color: colors.border,
        thickness: 1,
        space: 1,
      ),
      extensions: <ThemeExtension<dynamic>>[colors],
    );
  }
}

class FuinThemeController extends ChangeNotifier {
  FuinThemeController({ThemeMode initialMode = ThemeMode.dark}) : _mode = initialMode;

  ThemeMode _mode;

  ThemeMode get mode => _mode;

  void setMode(ThemeMode next) {
    if (_mode == next) return;
    _mode = next;
    notifyListeners();
  }

  void toggleDarkLight() {
    setMode(_mode == ThemeMode.light ? ThemeMode.dark : ThemeMode.light);
  }
}
