class CategoryDef {
  const CategoryDef({
    required this.key,
    required this.canonical,
    required this.aliases,
  });

  final String key;
  final String canonical;
  final List<String> aliases;
}

class CategoryHelper {
  CategoryHelper._();

  static const List<CategoryDef> standardCategories = <CategoryDef>[
    CategoryDef(
      key: 'cat_social',
      canonical: 'Sosyal Medya',
      aliases: <String>['sosyal medya', 'sosyal', 'social media', 'social'],
    ),
    CategoryDef(
      key: 'cat_email',
      canonical: 'E-posta',
      aliases: <String>['e-posta', 'eposta', 'email', 'e-mail'],
    ),
    CategoryDef(
      key: 'cat_work',
      canonical: 'İş / Kurumsal',
      aliases: <String>[
        'iş / kurumsal',
        'is / kurumsal',
        'iş',
        'work / corporate',
        'work',
      ],
    ),
    CategoryDef(
      key: 'cat_shopping',
      canonical: 'Alışveriş',
      aliases: <String>[
        'alışveriş',
        'alisveris',
        'e-ticaret',
        'eticaret',
        'shopping',
      ],
    ),
    CategoryDef(
      key: 'cat_finance',
      canonical: 'Finans',
      aliases: <String>['finans', 'finance'],
    ),
    CategoryDef(
      key: 'cat_gaming',
      canonical: 'Oyun',
      aliases: <String>['oyun', 'gaming', 'games'],
    ),
    CategoryDef(
      key: 'cat_dev',
      canonical: 'Geliştirici / Araçlar',
      aliases: <String>[
        'geliştirici / araçlar',
        'gelistirici / araclar',
        'geliştirici',
        'gelistirici',
        'developer / tools',
        'developer',
      ],
    ),
    CategoryDef(
      key: 'cat_education',
      canonical: 'Eğitim',
      aliases: <String>['eğitim', 'egitim', 'education'],
    ),
    CategoryDef(
      key: 'cat_other',
      canonical: 'Diğer',
      aliases: <String>['diğer', 'diger', 'other'],
    ),
  ];

  static final Map<String, CategoryDef> _aliasMap = _buildAliasMap();

  static Map<String, CategoryDef> _buildAliasMap() {
    final map = <String, CategoryDef>{};
    for (final def in standardCategories) {
      map[_normalize(def.canonical)] = def;
      for (final alias in def.aliases) {
        map[_normalize(alias)] = def;
      }
    }
    return map;
  }

  static String _normalize(String? raw) {
    if (raw == null) return '';
    return raw.trim().toLowerCase().replaceAll('\u0307', '');
  }

  static String? getCategoryKey(String? raw) {
    final norm = _normalize(raw);
    if (norm.isEmpty) return null;
    return _aliasMap[norm]?.key;
  }

  static String canonicalize(String? raw) {
    final trimmed = (raw ?? '').trim();
    if (trimmed.isEmpty) return '';
    return _aliasMap[_normalize(trimmed)]?.canonical ?? trimmed;
  }

  static String getLabel(String? raw, String Function(String key) t) {
    final trimmed = (raw ?? '').trim();
    if (trimmed.isEmpty) return '';
    final def = _aliasMap[_normalize(trimmed)];
    if (def != null) {
      final translated = t(def.key);
      if (translated != def.key) return translated;
    }
    return trimmed;
  }

  static bool isSameCategory(String? a, String? b) {
    final keyA = getCategoryKey(a);
    final keyB = getCategoryKey(b);
    if (keyA != null && keyB != null) return keyA == keyB;
    return _normalize(a) == _normalize(b);
  }
}
