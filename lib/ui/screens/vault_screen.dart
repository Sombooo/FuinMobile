import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../../crypto/fuin_crypto.dart';
import '../../i18n/fuin_i18n.dart';
import '../../models/vault_entry.dart';
import '../../motion/fuin_motion.dart';
import '../../services/category_helper.dart';
import '../../crypto/vault_format_v2.dart';
import '../../services/keyfile_service.dart';
import '../../services/native_bridge.dart';
import '../../services/update_service.dart';
import '../../state/vault_controller.dart';
import '../../theme/fuin_theme.dart';
import '../sheets/backup_history_sheet.dart';
import '../sheets/entry_detail_sheet.dart';
import '../sheets/entry_edit_sheet.dart';
import '../sheets/generator_sheet.dart';
import '../sheets/health_sheet.dart';
import '../sheets/import_export_sheet.dart';
import '../sheets/lan_sync_sheet.dart';
import '../sheets/whats_new_sheet.dart';
import '../widgets/fuin_dialogs.dart';
import '../widgets/fuin_toast.dart';
import '../widgets/vault_entry_card.dart';

enum _VaultSortMode { name, recent, security }

class VaultScreen extends StatefulWidget {
  const VaultScreen({
    super.key,
    required this.controller,
    required this.i18n,
    required this.themeController,
  });

  final FuinVaultController controller;
  final FuinI18nController i18n;
  final FuinThemeController themeController;

  @override
  State<VaultScreen> createState() => _VaultScreenState();
}

class _VaultScreenState extends State<VaultScreen> {
  final _searchCtrl = TextEditingController();
  final Map<String, String> _revealedSecrets = <String, String>{};

  int _tabIndex = 0; // 0 = vault, 1 = sync, 2 = tools, 3 = settings
  String _activeFilterKey = 'cat_all';
  _VaultSortMode _sortMode = _VaultSortMode.name;
  String _installedVersion = FuinUpdateService.fallbackAppVersion;
  bool _checkingUpdates = false;
  String? _updateStatusNote;

  @override
  void initState() {
    super.initState();
    unawaited(_loadAppVersion());
  }

  Future<void> _loadAppVersion() async {
    final ver = await FuinUpdateService.getInstalledVersion();
    if (mounted) {
      setState(() => _installedVersion = ver);
    }
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  List<String> _collectAvailableTags() {
    final byLower = <String, String>{};
    for (final e in widget.controller.entries) {
      if (e.isDeleted) continue;
      for (final raw in e.tags) {
        final clean = raw.replaceFirst(RegExp(r'^#+'), '').trim();
        if (clean.isEmpty) continue;
        byLower.putIfAbsent(clean.toLowerCase(), () => clean);
      }
    }
    final list = byLower.values.toList()
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    return list;
  }

  List<VaultEntry> _filteredEntries() {
    final rawQuery = _searchCtrl.text.trim().toLowerCase();
    final isTagSearch = rawQuery.startsWith('#');
    final tagNeedle = isTagSearch ? rawQuery.substring(1).trim() : '';
    final isTrash = _activeFilterKey == 'cat_trash';

    var list = widget.controller.entries.where((e) {
      if (isTrash) return e.isDeleted;
      if (e.isDeleted) return false;

      switch (_activeFilterKey) {
        case 'cat_all':
          break;
        case 'navLogins':
          if (!e.isLogin) return false;
          break;
        case 'navCards':
          if (!e.isCard) return false;
          break;
        case 'navNotes':
          if (!e.isNote) return false;
          break;
        case 'navSshKeys':
          if (!e.isSshKey) return false;
          break;
        case 'cat_fav':
          if (!e.fav) return false;
          break;
        default:
          if (!CategoryHelper.isSameCategory(e.category, _activeFilterKey)) {
            return false;
          }
      }

      if (rawQuery.isEmpty) return true;
      if (isTagSearch) {
        if (e.tags.isEmpty) return false;
        if (tagNeedle.isEmpty) return true;
        return e.tags.any(
          (tg) => tg
              .replaceFirst(RegExp(r'^#+'), '')
              .trim()
              .toLowerCase()
              .contains(tagNeedle),
        );
      }

      return e.site.toLowerCase().contains(rawQuery) ||
          e.username.toLowerCase().contains(rawQuery) ||
          e.url.toLowerCase().contains(rawQuery) ||
          e.tags.any(
            (tg) => tg.toLowerCase().contains(rawQuery),
          );
    }).toList();

    switch (_sortMode) {
      case _VaultSortMode.name:
        list.sort((a, b) {
          if (a.fav != b.fav) return a.fav ? -1 : 1;
          return a.site.toLowerCase().compareTo(b.site.toLowerCase());
        });
        break;
      case _VaultSortMode.recent:
        list.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
        break;
      case _VaultSortMode.security:
        final issueIds = <String>{
          ...widget.controller.healthMetrics.weakEntries.map((e) => e.id),
          ...widget.controller.healthMetrics.reusedEntries.map((e) => e.id),
        };
        list.sort((a, b) {
          final aIssue = issueIds.contains(a.id) ? 0 : 1;
          final bIssue = issueIds.contains(b.id) ? 0 : 1;
          if (aIssue != bIssue) return aIssue.compareTo(bIssue);
          return a.site.toLowerCase().compareTo(b.site.toLowerCase());
        });
        break;
    }
    return list;
  }

  IconData _categoryIcon(String canonical) {
    return switch (canonical) {
      'Sosyal Medya' => Icons.public_outlined,
      'E-posta' => Icons.mail_outline,
      'İş / Kurumsal' => Icons.work_outline,
      'Alışveriş' => Icons.shopping_bag_outlined,
      'Finans' => Icons.account_balance_outlined,
      'Oyun' => Icons.sports_esports_outlined,
      'Geliştirici / Araçlar' => Icons.code_outlined,
      'Eğitim' => Icons.school_outlined,
      _ => Icons.label_outline,
    };
  }

  Future<void> _openFilterPickerSheet(
    FuinColors colors,
    String Function(String, [Map<String, String>?]) t,
  ) async {
    final activeEntries =
        widget.controller.entries.where((e) => !e.isDeleted).toList();
    final trashedCount =
        widget.controller.entries.where((e) => e.isDeleted).length;
    final favCount = activeEntries.where((e) => e.fav).length;
    final loginCount = activeEntries.where((e) => e.isLogin).length;
    final cardCount = activeEntries.where((e) => e.isCard).length;
    final noteCount = activeEntries.where((e) => e.isNote).length;
    final sshCount = activeEntries.where((e) => e.isSshKey).length;

    int countForCategory(String canonical) => activeEntries
        .where((e) => CategoryHelper.isSameCategory(e.category, canonical))
        .length;

    final customCategories = <String>[];
    final stdCanonicals =
        CategoryHelper.standardCategories.map((c) => c.canonical).toSet();
    for (final e in activeEntries) {
      final canon = CategoryHelper.canonicalize(e.category);
      if (canon.isNotEmpty &&
          !stdCanonicals.contains(canon) &&
          !customCategories.contains(canon)) {
        customCategories.add(canon);
      }
    }
    customCategories.sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));

    final typeTiles = <(String, String, IconData, int)>[
      ('cat_all', t('cat_all'), Icons.apps, activeEntries.length),
      ('navLogins', t('navLogins'), Icons.lock_outline, loginCount),
      ('navCards', t('navCards'), Icons.credit_card_outlined, cardCount),
      ('navNotes', t('navNotes'), Icons.sticky_note_2_outlined, noteCount),
      ('navSshKeys', t('navSshKeys'), Icons.vpn_key_outlined, sshCount),
      ('cat_fav', t('cat_fav'), Icons.star_outline, favCount),
      ('cat_trash', t('cat_trash'), Icons.delete_outline, trashedCount),
    ];

    final categoryTiles = <(String, String, IconData, int)>[
      for (final def in CategoryHelper.standardCategories)
        (
          def.canonical,
          t(def.key),
          _categoryIcon(def.canonical),
          countForCategory(def.canonical),
        ),
      for (final custom in customCategories)
        (custom, custom, Icons.folder_outlined, countForCategory(custom)),
    ];

    await showFuinBottomSheet<void>(
      context: context,
      heightFactor: FuinMotion.sheetHeightFactor,
      builder: (BuildContext sheetCtx) {
        final sColors = sheetCtx.fuin;

        Widget buildTwoColGrid(List<(String, String, IconData, int)> items) {
          final rows = <Widget>[];
          for (var i = 0; i < items.length; i += 2) {
            final left = items[i];
            final right = i + 1 < items.length ? items[i + 1] : null;
            rows.add(
              Padding(
                padding: EdgeInsets.only(bottom: i + 2 < items.length ? 8 : 0),
                child: Row(
                  children: <Widget>[
                    Expanded(
                      child: _FilterTile(
                        key: Key('filter_tile_${left.$1}'),
                        icon: left.$3,
                        label: left.$2,
                        count: left.$4,
                        active: _activeFilterKey == left.$1,
                        onTap: () {
                          setState(() => _activeFilterKey = left.$1);
                          Navigator.of(sheetCtx).pop();
                        },
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: right != null
                          ? _FilterTile(
                              key: Key('filter_tile_${right.$1}'),
                              icon: right.$3,
                              label: right.$2,
                              count: right.$4,
                              active: _activeFilterKey == right.$1,
                              onTap: () {
                                setState(() => _activeFilterKey = right.$1);
                                Navigator.of(sheetCtx).pop();
                              },
                            )
                          : const SizedBox.shrink(),
                    ),
                  ],
                ),
              ),
            );
          }
          return Column(children: rows);
        }

        return FuinSheetFrame(
          key: const Key('vault_filter_picker_sheet'),
          header: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
            child: Row(
              children: <Widget>[
                Icon(Icons.grid_view_outlined, size: 19, color: sColors.accent),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    t('filterSheetTitle'),
                    style: TextStyle(
                      fontSize: 16.5,
                      fontWeight: FontWeight.w700,
                      color: sColors.text,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: t('btnClose'),
                  onPressed: () => Navigator.of(sheetCtx).pop(),
                  icon: Icon(Icons.close, color: sColors.text),
                ),
              ],
            ),
          ),
          body: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Text(
                  widget.i18n.upper('filterTypesSection'),
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 0.5,
                    color: sColors.muted,
                  ),
                ),
                const SizedBox(height: 8),
                buildTwoColGrid(typeTiles),
                const SizedBox(height: 18),
                Text(
                  widget.i18n.upper('filterCategoriesSection'),
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 0.5,
                    color: sColors.muted,
                  ),
                ),
                const SizedBox(height: 8),
                buildTwoColGrid(categoryTiles),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<bool> _guardReprompt(VaultEntry entry) async {
    if (!entry.reprompt) return true;
    return showFuinRepromptDialog(
      context: context,
      controller: widget.controller,
      i18n: widget.i18n,
    );
  }

  Future<void> _openDetail(VaultEntry entry) async {
    if (!await _guardReprompt(entry)) return;
    if (!mounted) return;
    await showEntryDetailSheet(
      context: context,
      entry: entry,
      controller: widget.controller,
      i18n: widget.i18n,
      onOpenEdit: _openEdit,
    );
  }

  Future<void> _openEdit(VaultEntry? entry) async {
    if (entry != null && !await _guardReprompt(entry)) return;
    if (!mounted) return;
    final defaultType = switch (_activeFilterKey) {
      'navCards' => 'card',
      'navNotes' => 'note',
      'navSshKeys' => 'ssh_key',
      _ => 'login',
    };
    await showEntryEditSheet(
      context: context,
      controller: widget.controller,
      i18n: widget.i18n,
      entry: entry,
      defaultType: defaultType,
    );
  }

  Future<void> _toggleCardReveal(VaultEntry entry) async {
    if (_revealedSecrets.containsKey(entry.id)) {
      setState(() => _revealedSecrets.remove(entry.id));
      return;
    }
    if (!await _guardReprompt(entry)) return;
    final targetField = entry.isCard
        ? entry.cardNumber
        : (entry.isNote
            ? entry.secureNote
            : (entry.isSshKey ? entry.sshPrivateKey : entry.password));
    final plain = await widget.controller.revealSecret(targetField);
    if (!mounted) return;
    setState(() => _revealedSecrets[entry.id] = plain);
  }

  Future<void> _copySecret(dynamic encOrPlain, String label) async {
    final plain = await widget.controller.revealSecret(encOrPlain);
    if (plain.isEmpty) return;
    await widget.controller.clipboard.copySecret(plain);
    if (!mounted) return;
    FuinToastHost.show(
      context,
      widget.i18n.t('toastCopied45s', <String, String>{'label': label}),
    );
  }

  Future<void> _copyPlain(String text, String label) async {
    if (text.isEmpty) return;
    await widget.controller.clipboard.copySecret(text);
    if (!mounted) return;
    FuinToastHost.show(
      context,
      widget.i18n.t('toastCopied45s', <String, String>{'label': label}),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.fuin;
    final t = widget.i18n.t;
    final headerTitle = switch (_tabIndex) {
      0 => t('navVault'),
      1 => t('navSync'),
      2 => t('navTools'),
      _ => t('navSettings'),
    };

    return Scaffold(
      backgroundColor: colors.bg,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: <Widget>[
            // Clean Header: Only "Kasam" / "My Vault" (no symbol, no subtitle, no + icon)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              decoration: BoxDecoration(
                color: colors.paper,
                border: Border(bottom: BorderSide(color: colors.border)),
              ),
              child: Row(
                children: <Widget>[
                  Text(
                    headerTitle,
                    style: TextStyle(
                      fontSize: 17.5,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.2,
                      color: colors.text,
                    ),
                  ),
                  const Spacer(),
                  InkWell(
                    borderRadius: BorderRadius.circular(6),
                    onTap: widget.controller.lock,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 8,
                      ),
                      child: Text(
                        t('btnLogout'),
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                          color: colors.red,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),

            // 4 Persistent Tabs via IndexedStack
            Expanded(
              child: Stack(
                children: <Widget>[
                  IndexedStack(
                    index: _tabIndex,
                    children: <Widget>[
                      _buildVaultTab(colors, t),
                      _buildSyncTab(colors, t),
                      _buildToolsTab(colors, t),
                      _buildSettingsTab(colors, t),
                    ],
                  ),
                  if (_tabIndex == 0)
                    Positioned(
                      right: 18,
                      bottom: 18,
                      child: FloatingActionButton(
                        key: const Key('vault_add_fab'),
                        heroTag: null,
                        backgroundColor: colors.accent,
                        foregroundColor: colors.bg,
                        elevation: 3,
                        shape: const CircleBorder(),
                        onPressed: () => _openEdit(null),
                        child: const Icon(Icons.add, size: 28),
                      ),
                    ),
                ],
              ),
            ),

            // Bottom Navigation Bar
            Container(
              decoration: BoxDecoration(
                color: colors.paper,
                border: Border(top: BorderSide(color: colors.border)),
              ),
              child: SafeArea(
                top: false,
                child: SizedBox(
                  height: 60,
                  child: Row(
                    children: <Widget>[
                      _BottomNavItem(
                        icon: Icons.home_outlined,
                        activeIcon: Icons.home,
                        label: t('navVault'),
                        active: _tabIndex == 0,
                        onTap: () => setState(() => _tabIndex = 0),
                      ),
                      _BottomNavItem(
                        key: const Key('nav_tab_sync'),
                        icon: Icons.sync_outlined,
                        activeIcon: Icons.sync,
                        label: t('navSync'),
                        active: _tabIndex == 1,
                        onTap: () => setState(() => _tabIndex = 1),
                      ),
                      _BottomNavItem(
                        icon: Icons.build_outlined,
                        activeIcon: Icons.build,
                        label: t('navTools'),
                        active: _tabIndex == 2,
                        onTap: () => setState(() => _tabIndex = 2),
                      ),
                      _BottomNavItem(
                        icon: Icons.settings_outlined,
                        activeIcon: Icons.settings,
                        label: t('navSettings'),
                        active: _tabIndex == 3,
                        onTap: () => setState(() => _tabIndex = 3),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildVaultTab(
    FuinColors colors,
    String Function(String, [Map<String, String>?]) t,
  ) {
    final filtered = _filteredEntries();
    final availableTags = _collectAvailableTags();
    final isTrash = _activeFilterKey == 'cat_trash';
    final trashedCount =
        widget.controller.entries.where((e) => e.isDeleted).length;
    final sortLabel = switch (_sortMode) {
      _VaultSortMode.name => t('sortName'),
      _VaultSortMode.recent => t('sortRecent'),
      _VaultSortMode.security => t('sortSecurity'),
    };

    final bool hasSpecificFilter = _activeFilterKey != 'cat_all' &&
        _activeFilterKey != 'cat_fav' &&
        _activeFilterKey != 'cat_trash';
    final String pickerLabel = switch (_activeFilterKey) {
      'navLogins' ||
      'navCards' ||
      'navNotes' ||
      'navSshKeys' =>
        t(_activeFilterKey),
      _ when hasSpecificFilter => CategoryHelper.getLabel(_activeFilterKey, t),
      _ => t('filterPickerBtn'),
    };

    return Column(
      children: <Widget>[
        // Search & Sort
        Container(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
          decoration: BoxDecoration(
            color: colors.paper,
            border: Border(bottom: BorderSide(color: colors.border)),
          ),
          child: Row(
            children: <Widget>[
              Expanded(
                child: TextField(
                  key: const Key('vault_search_field'),
                  controller: _searchCtrl,
                  onChanged: (_) => setState(() {}),
                  style: TextStyle(color: colors.text, fontSize: 13.5),
                  decoration: InputDecoration(
                    isDense: true,
                    hintText: t('searchPlaceholderVault'),
                    hintStyle: TextStyle(color: colors.placeholder),
                    filled: true,
                    fillColor: colors.bg,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(8),
                      borderSide: BorderSide(color: colors.border),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(8),
                      borderSide: BorderSide(color: colors.border),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(8),
                      borderSide: BorderSide(color: colors.accent),
                    ),
                    suffixIcon: _searchCtrl.text.isNotEmpty
                        ? IconButton(
                            onPressed: () {
                              _searchCtrl.clear();
                              setState(() {});
                            },
                            icon: Icon(Icons.close,
                                size: 16, color: colors.muted),
                          )
                        : null,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Material(
                color: colors.card,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8),
                  side: BorderSide(color: colors.border),
                ),
                child: InkWell(
                  borderRadius: BorderRadius.circular(8),
                  onTap: () => setState(() {
                    _sortMode = _VaultSortMode
                        .values[(_sortMode.index + 1) % _VaultSortMode.values.length];
                  }),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    child: Row(
                      children: <Widget>[
                        Icon(Icons.sort, size: 15, color: colors.accent),
                        const SizedBox(width: 6),
                        Text(
                          sortLabel,
                          style: FuinTypography.mono(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: colors.text,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),

        // Dynamic `#` tag suggestions triggered when typing `#` in search
        if (!isTrash && _searchCtrl.text.trim().startsWith('#'))
          Builder(
            builder: (BuildContext tagCtx) {
              final needle =
                  _searchCtrl.text.trim().substring(1).trim().toLowerCase();
              final matchingTags = needle.isEmpty
                  ? availableTags
                  : availableTags
                      .where((tg) => tg.toLowerCase().contains(needle))
                      .toList();
              return Container(
                key: const Key('vault_hash_tag_suggestions'),
                width: double.infinity,
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                decoration: BoxDecoration(
                  color: colors.paper,
                  border: Border(bottom: BorderSide(color: colors.border)),
                ),
                child: matchingTags.isEmpty
                    ? Text(
                        t('searchTagEmpty'),
                        style: FuinTypography.mono(
                          fontSize: 11.5,
                          color: colors.muted,
                        ),
                      )
                    : SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: <Widget>[
                            Text(
                              t('searchTagHintTitle'),
                              style: FuinTypography.mono(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: colors.muted,
                              ),
                            ),
                            const SizedBox(width: 8),
                            for (final tag in matchingTags)
                              Padding(
                                padding: const EdgeInsets.only(right: 6),
                                child: Material(
                                  color: needle == tag.toLowerCase()
                                      ? colors.accentTint
                                      : colors.bg,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(14),
                                    side: BorderSide(
                                      color: needle == tag.toLowerCase()
                                          ? colors.accent
                                          : colors.border,
                                    ),
                                  ),
                                  child: InkWell(
                                    key: Key('hash_tag_chip_$tag'),
                                    borderRadius: BorderRadius.circular(14),
                                    onTap: () {
                                      final text = '#$tag';
                                      _searchCtrl.value = TextEditingValue(
                                        text: text,
                                        selection: TextSelection.collapsed(
                                          offset: text.length,
                                        ),
                                      );
                                      setState(() {});
                                    },
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 10,
                                        vertical: 4,
                                      ),
                                      child: Text(
                                        '#$tag',
                                        style: FuinTypography.mono(
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.w600,
                                          color: needle == tag.toLowerCase()
                                              ? colors.accent
                                              : colors.text,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
              );
            },
          ),

        // Compact filter bar + 2-column Categories/Types picker modal
        Container(
          width: double.infinity,
          decoration: BoxDecoration(
            color: colors.bg,
            border: Border(bottom: BorderSide(color: colors.border2)),
          ),
          child: LayoutBuilder(
            builder: (BuildContext context, BoxConstraints constraints) {
              final reserved = 292.0 + (trashedCount > 0 ? 18.0 : 0.0);
              final double pickerMaxLabelWidth = hasSpecificFilter
                  ? (constraints.maxWidth - reserved).clamp(68.0, 148.0)
                  : 148.0;
              return SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                child: Row(
                  children: <Widget>[
                    _FilterPill(
                      key: const Key('vault_filter_picker_btn'),
                      icon: Icons.grid_view_outlined,
                      trailingIcon: Icons.keyboard_arrow_down,
                      label: pickerLabel,
                      maxLabelWidth: pickerMaxLabelWidth,
                      active: hasSpecificFilter,
                      onTap: () => _openFilterPickerSheet(colors, t),
                    ),
                    if (hasSpecificFilter) ...<Widget>[
                      const SizedBox(width: 4),
                      InkWell(
                        key: const Key('vault_filter_clear_btn'),
                        borderRadius: BorderRadius.circular(14),
                        onTap: () =>
                            setState(() => _activeFilterKey = 'cat_all'),
                        child: Container(
                          padding: const EdgeInsets.all(5),
                          decoration: BoxDecoration(
                            color: colors.paper,
                            shape: BoxShape.circle,
                            border: Border.all(color: colors.border),
                          ),
                          child: Icon(
                            Icons.close,
                            size: 13,
                            color: colors.muted,
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(width: 6),
                    _FilterPill(
                      icon: Icons.star_outline,
                      label: t('cat_fav'),
                      active: _activeFilterKey == 'cat_fav',
                      onTap: () => setState(() {
                        _activeFilterKey = _activeFilterKey == 'cat_fav'
                            ? 'cat_all'
                            : 'cat_fav';
                      }),
                    ),
                    const SizedBox(width: 6),
                    _FilterPill(
                      icon: Icons.delete_outline,
                      label: trashedCount > 0
                          ? '${t('cat_trash')} ($trashedCount)'
                          : t('cat_trash'),
                      active: _activeFilterKey == 'cat_trash',
                      destructive: _activeFilterKey == 'cat_trash',
                      onTap: () => setState(() {
                        _activeFilterKey = _activeFilterKey == 'cat_trash'
                            ? 'cat_all'
                            : 'cat_trash';
                      }),
                    ),
                  ],
                ),
              );
            },
          ),
        ),

        if (isTrash && trashedCount > 0)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            decoration: BoxDecoration(
              color: colors.paper,
              border: Border(bottom: BorderSide(color: colors.border)),
            ),
            child: Row(
              children: <Widget>[
                Text(
                  t('trashCountLabel', <String, String>{'n': '$trashedCount'}),
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: colors.muted,
                  ),
                ),
                const Spacer(),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: colors.red,
                    backgroundColor: colors.redTint,
                    side: BorderSide(color: colors.red),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 6,
                    ),
                  ),
                  onPressed: () async {
                    final ok = await showFuinConfirmDialog(
                      context: context,
                      title: t('confirmEmptyTrashTitle'),
                      message: t('confirmEmptyTrashMsg', <String, String>{
                        'n': '$trashedCount',
                      }),
                      confirmLabel: t('trashEmptyBtn'),
                      cancelLabel: t('btnCancel'),
                      destructive: true,
                    );
                    if (!ok) return;
                    await widget.controller.emptyTrash();
                    if (mounted) {
                      FuinToastHost.show(context, t('toastTrashEmptied'));
                    }
                  },
                  icon: Icon(Icons.delete_forever, size: 15, color: colors.red),
                  label: Text(
                    t('trashEmptyBtn'),
                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ),
          ),

        // 120fps Vault Entries ListView
        Expanded(
          child: filtered.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(32),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Icon(Icons.lock_open_outlined,
                            size: 36, color: colors.muted),
                        const SizedBox(height: 12),
                        Text(
                          widget.controller.entries.isEmpty
                              ? t('emptyVaultTitle')
                              : t('emptyCategoryResults'),
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                            color: colors.text,
                          ),
                        ),
                        if (widget.controller.entries.isEmpty) ...<Widget>[
                          const SizedBox(height: 6),
                          Text(
                            t('emptyVaultSub'),
                            textAlign: TextAlign.center,
                            style: TextStyle(fontSize: 13, color: colors.muted),
                          ),
                        ],
                      ],
                    ),
                  ),
                )
              : ListView.separated(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  itemCount: filtered.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 12),
                  itemBuilder: (BuildContext itemCtx, int index) {
                    final entry = filtered[index];
                    return VaultEntryCard(
                      key: ValueKey<String>(entry.id),
                      entry: entry,
                      i18n: widget.i18n,
                      revealedSecret: _revealedSecrets[entry.id],
                      onToggleReveal: () => _toggleCardReveal(entry),
                      onTap: () => _openDetail(entry),
                      onCopySecret: _copySecret,
                      onCopyPlain: _copyPlain,
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _buildSyncTab(
    FuinColors colors,
    String Function(String, [Map<String, String>?]) t,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 6),
          child: Row(
            children: <Widget>[
              Icon(Icons.wifi, size: 19, color: colors.accent),
              const SizedBox(width: 8),
              Text(
                t('lanSyncTitle'),
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                  color: colors.text,
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: LanSyncPanel(
            controller: widget.controller,
            i18n: widget.i18n,
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
          ),
        ),
      ],
    );
  }

  Widget _buildToolsTab(
    FuinColors colors,
    String Function(String, [Map<String, String>?]) t,
  ) {
    final issueCount = widget.controller.healthMetrics.uniqueIssueCount;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: <Widget>[
        _ActionCard(
          icon: Icons.key_outlined,
          title: t('genQuickTitle'),
          subtitle: t('genQuickSub'),
          onTap: () => showGeneratorSheet(
            context: context,
            controller: widget.controller,
            i18n: widget.i18n,
          ),
        ),
        const SizedBox(height: 12),
        _ActionCard(
          icon: Icons.shield_outlined,
          title: t('healthTitle'),
          subtitle: t('healthSub'),
          badgeLabel: t('healthIssuesFound', <String, String>{
            'n': '$issueCount',
          }),
          badgeColor: issueCount == 0 ? colors.accent : colors.amber,
          badgeTint: issueCount == 0 ? colors.accentTint : colors.amberTint,
          onTap: () => showHealthSheet(
            context: context,
            controller: widget.controller,
            i18n: widget.i18n,
            onOpenEdit: _openEdit,
          ),
        ),
        const SizedBox(height: 12),
        _ActionCard(
          icon: Icons.import_export,
          title: t('importExportCardTitle'),
          subtitle: t('importExportCardSub'),
          onTap: () => showImportExportSheet(
            context: context,
            controller: widget.controller,
            i18n: widget.i18n,
          ),
        ),
        const SizedBox(height: 12),
        _ActionCard(
          icon: Icons.history,
          title: t('toolsBackupsTitle'),
          subtitle: t('toolsBackupsSub'),
          onTap: () => showBackupHistorySheet(
            context: context,
            controller: widget.controller,
            i18n: widget.i18n,
          ),
        ),
      ],
    );
  }

  Widget _buildSettingsTab(
    FuinColors colors,
    String Function(String, [Map<String, String>?]) t,
  ) {
    final mode = widget.themeController.mode;
    final lang = widget.i18n.lang;
    final lockMin = widget.controller.autoLockMinutes;

    return ListView(
      padding: const EdgeInsets.all(16),
      children: <Widget>[
        _SettingsGroupCard(
          title: t('themeLabel'),
          lang: lang,
          child: _SegmentedOptionRow<ThemeMode>(
            value: mode,
            options: <(ThemeMode, String)>[
              (ThemeMode.dark, t('themeDark')),
              (ThemeMode.light, t('themeLight')),
              (ThemeMode.system, t('themeSystem')),
            ],
            onSelected: widget.controller.setThemeMode,
          ),
        ),
        const SizedBox(height: 12),
        _SettingsGroupCard(
          title: t('langLabel'),
          lang: lang,
          child: _SegmentedOptionRow<FuinLang>(
            value: lang,
            options: <(FuinLang, String)>[
              (FuinLang.tr, t('langTr')),
              (FuinLang.en, t('langEn')),
            ],
            onSelected: widget.controller.setLang,
          ),
        ),
        const SizedBox(height: 12),
        _SettingsGroupCard(
          title: t('autoLockLabel'),
          lang: lang,
          child: _SegmentedOptionRow<int>(
            value: lockMin,
            monospace: true,
            options: <(int, String)>[
              for (final min in <int>[0, 1, 5, 15, 30])
                (
                  min,
                  min == 0
                      ? t('autoLockImmediate')
                      : t('autoLockMin', <String, String>{'m': '$min'}),
                ),
            ],
            onSelected: widget.controller.setAutoLockMinutes,
          ),
        ),
        const SizedBox(height: 12),
        if (widget.controller.biometricAvailable &&
            !widget.controller.keyfileEnabled) ...<Widget>[
          Material(
            color: colors.card,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(8),
              side: BorderSide(color: colors.border),
            ),
            clipBehavior: Clip.antiAlias,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
              child: SwitchListTile.adaptive(
                contentPadding: EdgeInsets.zero,
                activeTrackColor: colors.accent,
                value: widget.controller.biometricEnabled,
                title: Text(
                  t('bioSettingTitle'),
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: colors.text,
                  ),
                ),
                subtitle: Text(
                  widget.controller.biometricEnabled &&
                          widget.controller.biometricSecurityLevel != 'none'
                      ? '${t('bioSettingSub')} (${widget.controller.biometricSecurityLevel == 'strongbox' ? t('bioHardwareStrongbox') : t('bioHardwareTee')})'
                      : t('bioSettingSub'),
                  style: TextStyle(fontSize: 12, color: colors.muted),
                ),
                onChanged: (bool next) async {
                  final ok = await widget.controller.setBiometricEnabled(
                    next,
                    promptTitle: t('bioPromptTitle'),
                    promptSubtitle: t('bioPromptSub'),
                    negativeButton: t('bioNegativeBtn'),
                  );
                  if (!ok && mounted) {
                    FuinToastHost.show(context, t('bioEnableFailToast'));
                  }
                },
              ),
            ),
          ),
          const SizedBox(height: 12),
        ],
        if (FuinNativeBridge.isAndroid) ...<Widget>[
          _ActionCard(
            icon: Icons.auto_fix_high,
            title: t('autofillSettingTitle'),
            subtitle: t('autofillSettingSub'),
            badgeLabel: t(
              widget.controller.autofillEnabled ||
                      widget.controller.passkeyEnabled
                  ? 'autofillStatusActive'
                  : 'autofillStatusInactive',
            ),
            badgeColor: widget.controller.autofillEnabled ||
                    widget.controller.passkeyEnabled
                ? colors.accent
                : colors.amber,
            badgeTint: widget.controller.autofillEnabled ||
                    widget.controller.passkeyEnabled
                ? colors.accentTint
                : colors.amberTint,
            onTap: () async {
              await FuinNativeBridge.openAutofillSettings();
              await widget.controller.refreshPlatformStatus();
            },
          ),
          const SizedBox(height: 12),
        ],
        _ActionCard(
          icon: Icons.password,
          title: t('changePwTitle'),
          subtitle: t('changePwSub'),
          onTap: _openChangeMasterPasswordSheet,
        ),
        const SizedBox(height: 12),
        _ActionCard(
          key: const Key('settings_keyfile_card'),
          icon: Icons.vpn_key_outlined,
          title: t('settingKeyfileTitle'),
          subtitle: widget.controller.keyfileEnabled &&
                  (widget.controller.keyfileHashHint?.isNotEmpty ?? false)
              ? '${t('settingKeyfileSub')} (#${widget.controller.keyfileHashHint})'
              : t('settingKeyfileSub'),
          badgeLabel: t(
            widget.controller.keyfileEnabled
                ? 'keyfileBadgeOn'
                : 'keyfileBadgeOff',
          ),
          badgeColor: widget.controller.keyfileEnabled
              ? colors.accent
              : colors.muted,
          badgeTint: widget.controller.keyfileEnabled
              ? colors.accentTint
              : colors.paper,
          onTap: _openVaultKeyfileDialog,
        ),
        const SizedBox(height: 12),
        _ActionCard(
          key: const Key('settings_kdf_card'),
          icon: Icons.shield_outlined,
          title: t('settingKdfTitle'),
          subtitle: t('settingKdfSub'),
          badgeLabel:
              '${widget.controller.vaultFormat} · ${widget.controller.activeKdfMemoryKiB ~/ 1024} MB · t=${widget.controller.activeKdfIterations}',
          badgeColor: widget.controller.vaultFormat == 'v2'
              ? colors.accent
              : colors.muted,
          badgeTint: widget.controller.vaultFormat == 'v2'
              ? colors.accentTint
              : colors.paper,
          onTap: _openKdfCalibrationSheet,
        ),
        const SizedBox(height: 12),
        _ActionCard(
          key: const Key('settings_recovery_key_card'),
          icon: Icons.vpn_key_outlined,
          title: t('recoveryKeySectionTitle'),
          subtitle: t('recoveryKeySectionSub'),
          onTap: () async {
            final proceed = await showFuinConfirmDialog(
              context: context,
              title: t('recoveryRegenConfirmTitle'),
              message: t('recoveryRegenConfirmMsg'),
              confirmLabel: t('recoveryRegenConfirmBtn'),
              cancelLabel: t('btnCancel'),
            );
            if (!proceed || !mounted) return;
            final newKey = await widget.controller.regenerateRecoveryKey();
            if (!mounted || newKey == null) return;
            await showFuinRecoveryKeyDialog(
              context: context,
              controller: widget.controller,
              i18n: widget.i18n,
              recoveryKey: newKey,
              isRegenerated: true,
            );
          },
        ),
        const SizedBox(height: 12),
        _ActionCard(
          key: const Key('settings_update_card'),
          icon: Icons.system_update_outlined,
          title: t('updateCardTitle'),
          subtitle: _updateStatusNote ?? t('updateCardSub'),
          badgeLabel: 'v$_installedVersion',
          badgeColor: colors.muted,
          badgeTint: colors.paper,
          onTap: _openUpdateChecker,
        ),
        const SizedBox(height: 12),
        _ActionCard(
          key: const Key('settings_wipe_vault_card'),
          icon: Icons.delete_forever_outlined,
          title: t('wipeVaultTitle'),
          subtitle: t('wipeVaultSub'),
          destructive: true,
          onTap: () async {
            final ok = await showFuinWipeVaultDialog(
              context: context,
              i18n: widget.i18n,
            );
            if (!ok) return;
            await widget.controller.wipeVault();
          },
        ),
        const SizedBox(height: 12),
        _ActionCard(
          key: const Key('settings_whats_new_card'),
          icon: Icons.new_releases_outlined,
          title: t('whatsNewTitle'),
          subtitle: t('whatsNewSub'),
          onTap: () => showWhatsNewSheet(
            context: context,
            i18n: widget.i18n,
          ),
        ),
        const SizedBox(height: 12),
        _ActionCard(
          key: const Key('settings_support_fuin_card'),
          icon: Icons.favorite_outline,
          title: t('supportFuinTitle'),
          subtitle: t('supportFuinSub'),
          trailingIcon: Icons.open_in_new,
          onTap: () => FuinNativeBridge.openExternalUrl(
            'https://fuindev.lemonsqueezy.com/checkout/buy/c898c753-098b-4c0b-a721-77332db06bdc',
          ),
        ),
        const SizedBox(height: 32),
      ],
    );
  }

  Future<String?> _promptMasterPasswordConfirm({
    required String title,
    required String message,
  }) async {
    final ctrl = TextEditingController();
    final t = widget.i18n.t;
    var obscure = true;
    try {
      return await showFuinDialog<String>(
        context: context,
        builder: (BuildContext dialogCtx) {
          return StatefulBuilder(
            builder: (BuildContext ctx, StateSetter setLocalState) {
              final colors = ctx.fuin;
              return Material(
                color: colors.paper,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8),
                  side: BorderSide(color: colors.border),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      Text(
                        title,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                          color: colors.text,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        message,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 13,
                          height: 1.4,
                          color: colors.muted,
                        ),
                      ),
                      const SizedBox(height: 14),
                      TextField(
                        controller: ctrl,
                        obscureText: obscure,
                        autofocus: true,
                        style: FuinTypography.mono(
                          fontSize: 14,
                          color: colors.text,
                        ),
                        decoration: InputDecoration(
                          hintText: t('lockMasterPwPh'),
                          hintStyle: TextStyle(color: colors.placeholder),
                          filled: true,
                          fillColor: colors.bg,
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(6),
                            borderSide: BorderSide(color: colors.border),
                          ),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(6),
                            borderSide: BorderSide(color: colors.border),
                          ),
                          focusedBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(6),
                            borderSide: BorderSide(color: colors.accent),
                          ),
                          suffixIcon: IconButton(
                            tooltip: t(obscure ? 'btnShow' : 'btnHide'),
                            onPressed: () =>
                                setLocalState(() => obscure = !obscure),
                            icon: Icon(
                              obscure
                                  ? Icons.visibility_outlined
                                  : Icons.visibility_off_outlined,
                              size: 18,
                              color: colors.muted,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),
                      Row(
                        children: <Widget>[
                          Expanded(
                            child: OutlinedButton(
                              style: OutlinedButton.styleFrom(
                                minimumSize: const Size.fromHeight(42),
                                foregroundColor: colors.text,
                                side: BorderSide(color: colors.border),
                              ),
                              onPressed: () => Navigator.of(dialogCtx).pop(),
                              child: Text(t('btnCancel')),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: FilledButton(
                              style: FilledButton.styleFrom(
                                minimumSize: const Size.fromHeight(42),
                                backgroundColor: colors.accent,
                                foregroundColor: colors.bg,
                              ),
                              onPressed: () =>
                                  Navigator.of(dialogCtx).pop(ctrl.text),
                              child: Text(t('btnOk')),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              );
            },
          );
        },
      );
    } finally {
      ctrl.dispose();
    }
  }

  Future<void> _openVaultKeyfileDialog() async {
    final t = widget.i18n.t;
    if (widget.controller.keyfileEnabled) {
      final pw = await _promptMasterPasswordConfirm(
        title: t('btnKeyfileDisable'),
        message: t('promptKeyfileDisableConfirm'),
      );
      if (!mounted || pw == null || pw.isEmpty) return;
      final res = await widget.controller.disableVaultKeyfile(
        currentPassword: pw,
      );
      if (!mounted) return;
      FuinToastHost.show(
        context,
        res == 'ok' ? t('toastKeyfileDisabled') : t('toastKeyfileError'),
      );
      return;
    }

    final mode = await showFuinDialog<String>(
      context: context,
      builder: (BuildContext dialogCtx) {
        final colors = dialogCtx.fuin;
        return Material(
          color: colors.paper,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(8),
            side: BorderSide(color: colors.border),
          ),
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Text(
                  t('settingKeyfileTitle'),
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: colors.text,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  t('settingKeyfileSub'),
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 13,
                    height: 1.4,
                    color: colors.muted,
                  ),
                ),
                const SizedBox(height: 16),
                FilledButton.icon(
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(44),
                    backgroundColor: colors.accent,
                    foregroundColor: colors.bg,
                  ),
                  onPressed: () => Navigator.of(dialogCtx).pop('generate'),
                  icon: const Icon(Icons.add_moderator_outlined, size: 18),
                  label: Text(t('btnKeyfileGenerateEnable')),
                ),
                const SizedBox(height: 10),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size.fromHeight(44),
                    foregroundColor: colors.text,
                    backgroundColor: colors.card,
                    side: BorderSide(color: colors.border),
                  ),
                  onPressed: () => Navigator.of(dialogCtx).pop('existing'),
                  icon: const Icon(Icons.file_open_outlined, size: 18),
                  label: Text(t('btnKeyfileExistingEnable')),
                ),
                const SizedBox(height: 8),
                TextButton(
                  onPressed: () => Navigator.of(dialogCtx).pop(),
                  child: Text(
                    t('btnCancel'),
                    style: TextStyle(color: colors.muted),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
    if (!mounted || mode == null) return;

    Uint8List? keyBytes;
    String? hashHint;
    try {
      if (mode == 'generate') {
        final gen = await KeyfileService.generateKeyxXml();
        keyBytes = gen.keyBytes;
        hashHint = gen.hashHint;
        final xmlBytes = Uint8List.fromList(utf8.encode(gen.xml));
        bool saved;
        try {
          saved = await FuinNativeBridge.saveExportBytes(
            fileName: 'fuin-vault.keyx',
            bytes: xmlBytes,
          );
        } finally {
          FuinCrypto.zeroize(xmlBytes);
        }
        if (!mounted) return;
        if (!saved) {
          FuinToastHost.show(context, t('toastKeyfileSaveFailed'));
          return;
        }
      } else {
        final picked = await FuinNativeBridge.pickFile();
        if (!mounted || picked == null) return;
        final rawPicked = picked.resolvedBytes;
        ParsedKeyfile parsed;
        try {
          parsed = await KeyfileService.parseKeyfileBytes(rawPicked);
        } finally {
          FuinCrypto.zeroize(rawPicked);
        }
        keyBytes = parsed.keyBytes;
        hashHint = parsed.hashHint;
      }

      if (!mounted) return;
      final pw = await _promptMasterPasswordConfirm(
        title: t('settingKeyfileTitle'),
        message: t('promptKeyfileEnableConfirm'),
      );
      if (!mounted || pw == null || pw.isEmpty) return;

      final res = await widget.controller.enableVaultKeyfile(
        currentPassword: pw,
        keyfileBytes: keyBytes,
        hashHint: hashHint,
      );
      if (!mounted) return;
      FuinToastHost.show(
        context,
        res == 'ok'
            ? t('toastKeyfileEnabled', <String, String>{'hash': hashHint})
            : t('toastKeyfileError'),
      );
    } catch (_) {
      if (!mounted) return;
      FuinToastHost.show(context, t('toastKeyfileInvalid'));
    } finally {
      FuinCrypto.zeroize(keyBytes);
    }
  }

  Future<void> _openUpdateChecker() async {
    if (_checkingUpdates) return;
    final t = widget.i18n.t;
    setState(() {
      _checkingUpdates = true;
      _updateStatusNote = t('updateChecking');
    });
    FuinToastHost.show(context, t('updateChecking'));

    try {
      final res = await FuinUpdateService.checkForUpdate();
      if (!mounted) return;
      if (!res.hasUpdate || res.update == null) {
        final upToDateMsg =
            t('updateUpToDate', <String, String>{'ver': res.currentVersion});
        setState(() => _updateStatusNote = upToDateMsg);
        FuinToastHost.show(context, upToDateMsg);
        return;
      }

      final release = res.update!;
      setState(() {
        _updateStatusNote =
            t('updateAvailableTitle', <String, String>{'ver': release.version});
      });
      await showFuinDialog<void>(
        context: context,
        builder: (BuildContext dialogCtx) {
          var busy = false;
          var status = '';
          var progress = 0;

          return StatefulBuilder(
            builder: (BuildContext ctx, StateSetter setLocal) {
              final colors = ctx.fuin;

              Future<void> runUpdate() async {
                final canInstall = await FuinNativeBridge.canInstallPackages();
                if (!canInstall) {
                  if (!ctx.mounted) return;
                  final openSettings = await showFuinConfirmDialog(
                    context: ctx,
                    title: t('updateInstallPermTitle'),
                    message: t('updateInstallPermMsg'),
                    confirmLabel: t('updateOpenPermBtn'),
                    cancelLabel: t('btnCancel'),
                  );
                  if (openSettings) {
                    await FuinNativeBridge.openInstallPermissionSettings();
                  }
                  return;
                }

                setLocal(() {
                  busy = true;
                  status = t('updateDownloading', <String, String>{'pct': '0'});
                  progress = 0;
                });

                try {
                  final verifiedPath =
                      await FuinUpdateService.downloadAndVerifyUpdate(
                    release,
                    onProgress: (int pct) {
                      if (!ctx.mounted) return;
                      setLocal(() {
                        progress = pct;
                        status = pct >= 100
                            ? t('updateVerifying')
                            : t('updateDownloading', <String, String>{
                                'pct': '$pct',
                              });
                      });
                    },
                  );
                  await FuinNativeBridge.installVerifiedApk(verifiedPath);
                  if (dialogCtx.mounted) Navigator.of(dialogCtx).pop();
                } catch (e) {
                  if (!ctx.mounted) return;
                  setLocal(() {
                    busy = false;
                    status = t('updateFailedErr', <String, String>{
                      'msg': e.toString(),
                    });
                  });
                }
              }

              return Material(
                color: colors.paper,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8),
                  side: BorderSide(color: colors.border),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      Text(
                        t('updateAvailableTitle', <String, String>{
                          'ver': release.version,
                        }),
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                          color: colors.text,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        t('updateAvailableMsg'),
                        textAlign: TextAlign.center,
                        style: TextStyle(fontSize: 13, color: colors.muted),
                      ),
                      if (busy) ...<Widget>[
                        const SizedBox(height: 14),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(3),
                          child: LinearProgressIndicator(
                            value: progress / 100.0,
                            minHeight: 5,
                            backgroundColor: colors.bg,
                            color: colors.accent,
                          ),
                        ),
                      ],
                      if (status.isNotEmpty) ...<Widget>[
                        const SizedBox(height: 10),
                        Text(
                          status,
                          textAlign: TextAlign.center,
                          style: FuinTypography.mono(
                            fontSize: 11.5,
                            color: busy ? colors.accent : colors.red,
                          ),
                        ),
                      ],
                      const SizedBox(height: 16),
                      IntrinsicHeight(
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: <Widget>[
                            Expanded(
                              flex: 2,
                              child: OutlinedButton(
                                style: OutlinedButton.styleFrom(
                                  minimumSize: const Size.fromHeight(44),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 10,
                                  ),
                                  alignment: Alignment.center,
                                  foregroundColor: colors.text,
                                  backgroundColor: colors.card,
                                  side: BorderSide(color: colors.border),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                ),
                                onPressed: busy
                                    ? null
                                    : () => Navigator.of(dialogCtx).pop(),
                                child: FittedBox(
                                  fit: BoxFit.scaleDown,
                                  alignment: Alignment.center,
                                  child: Text(
                                    t('btnCancel'),
                                    textAlign: TextAlign.center,
                                    maxLines: 1,
                                    softWrap: false,
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              flex: 3,
                              child: FilledButton(
                                style: FilledButton.styleFrom(
                                  minimumSize: const Size.fromHeight(44),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 10,
                                  ),
                                  alignment: Alignment.center,
                                  backgroundColor: colors.accent,
                                  foregroundColor: colors.bg,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                ),
                                onPressed: busy ? null : runUpdate,
                                child: FittedBox(
                                  fit: BoxFit.scaleDown,
                                  alignment: Alignment.center,
                                  child: Text(
                                    t('updateDownloadBtn'),
                                    textAlign: TextAlign.center,
                                    maxLines: 1,
                                    softWrap: false,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          );
        },
      );
    } catch (e) {
      if (mounted) {
        final errMsg = t('updateFailedErr', <String, String>{'msg': e.toString()});
        setState(() => _updateStatusNote = errMsg);
        FuinToastHost.show(context, errMsg);
      }
    } finally {
      if (mounted) {
        setState(() => _checkingUpdates = false);
      }
    }
  }

  Future<void> _openKdfCalibrationSheet() async {
    final t = widget.i18n.t;
    final pwCtrl = TextEditingController();
    double targetSec = 1.0;
    bool calibrating = false;
    bool applying = false;
    bool obscurePw = true;
    String? errorMsg;
    VaultV2CalibrationResult? preview;

    try {
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        backgroundColor: context.fuin.paper,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
        ),
        builder: (sheetCtx) {
          return StatefulBuilder(
            builder: (ctx, setSheetState) {
              final colors = ctx.fuin;
              final bottomInset = MediaQuery.of(ctx).viewInsets.bottom;
              return Padding(
                padding: EdgeInsets.fromLTRB(20, 16, 20, 20 + bottomInset),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    Text(
                      t('settingKdfTitle'),
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        color: colors.text,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      t('settingKdfSub'),
                      style: TextStyle(fontSize: 12.5, color: colors.muted),
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: <Widget>[
                        Expanded(
                          child: Slider(
                            key: const Key('kdf_target_slider'),
                            value: targetSec,
                            min: 0.5,
                            max: 10.0,
                            divisions: 19,
                            activeColor: colors.accent,
                            onChanged: (calibrating || applying)
                                ? null
                                : (v) => setSheetState(() {
                                      targetSec = v;
                                      preview = null;
                                      errorMsg = null;
                                    }),
                          ),
                        ),
                        SizedBox(
                          width: 58,
                          child: Text(
                            t('kdfSecUnit', <String, String>{
                              's': targetSec.toStringAsFixed(1),
                            }),
                            textAlign: TextAlign.right,
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: colors.text,
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (preview != null) ...<Widget>[
                      const SizedBox(height: 6),
                      Text(
                        t('kdfPreviewText', <String, String>{
                          'm': '${preview!.m ~/ 1024}',
                          't': '${preview!.t}',
                          'p': '${preview!.p}',
                          'ms': '${preview!.measuredMs}',
                        }),
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w500,
                          color: colors.accent,
                        ),
                      ),
                    ],
                    const SizedBox(height: 12),
                    OutlinedButton(
                      key: const Key('btn_kdf_calibrate'),
                      onPressed: (calibrating || applying)
                          ? null
                          : () async {
                              setSheetState(() {
                                calibrating = true;
                                errorMsg = null;
                              });
                              try {
                                final res = await widget.controller
                                    .calibrateArgon2id(
                                  targetMs: (targetSec * 1000).round(),
                                );
                                if (!sheetCtx.mounted) return;
                                setSheetState(() {
                                  preview = res;
                                  calibrating = false;
                                });
                                if (mounted) {
                                  FuinToastHost.show(
                                    context,
                                    t('toastKdfCalibrated'),
                                  );
                                }
                              } catch (_) {
                                if (!sheetCtx.mounted) return;
                                setSheetState(() {
                                  calibrating = false;
                                  errorMsg = t('toastKdfError');
                                });
                              }
                            },
                      child: Text(
                        calibrating ? t('kdfCalibrating') : t('btnKdfCalibrate'),
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      key: const Key('kdf_confirm_pw_input'),
                      controller: pwCtrl,
                      obscureText: obscurePw,
                      enabled: preview != null && !applying && !calibrating,
                      decoration: InputDecoration(
                        labelText: t('kdfPromptApply'),
                        suffixIcon: IconButton(
                          icon: Icon(
                            obscurePw
                                ? Icons.visibility_outlined
                                : Icons.visibility_off_outlined,
                            size: 18,
                          ),
                          onPressed: () =>
                              setSheetState(() => obscurePw = !obscurePw),
                        ),
                      ),
                    ),
                    if (errorMsg != null) ...<Widget>[
                      const SizedBox(height: 8),
                      Text(
                        errorMsg!,
                        style: TextStyle(fontSize: 12, color: colors.red),
                      ),
                    ],
                    const SizedBox(height: 14),
                    FilledButton(
                      key: const Key('btn_kdf_apply'),
                      style: FilledButton.styleFrom(
                        backgroundColor: colors.accent,
                      ),
                      onPressed: (preview == null || calibrating || applying)
                          ? null
                          : () async {
                              final pw = pwCtrl.text;
                              if (pw.isEmpty) {
                                setSheetState(
                                    () => errorMsg = t('toastWrongPassword'));
                                return;
                              }
                              setSheetState(() {
                                applying = true;
                                errorMsg = null;
                              });
                              final chosen = preview!;
                              final ok =
                                  await widget.controller.applyArgon2idKdf(
                                currentPassword: pw,
                                memoryKiB: chosen.m,
                                iterations: chosen.t,
                                parallelism: chosen.p,
                              );
                              if (!sheetCtx.mounted) return;
                              if (ok) {
                                Navigator.of(sheetCtx).pop();
                                if (mounted) {
                                  FuinToastHost.show(
                                    context,
                                    t('toastKdfApplied'),
                                  );
                                }
                              } else {
                                setSheetState(() {
                                  applying = false;
                                  errorMsg = t('toastWrongPassword');
                                });
                              }
                            },
                      child: Text(t('btnKdfApply')),
                    ),
                  ],
                ),
              );
            },
          );
        },
      );
    } finally {
      pwCtrl.dispose();
    }
  }

  Future<void> _openChangeMasterPasswordSheet() async {
    final currCtrl = TextEditingController();
    final newCtrl = TextEditingController();
    final confCtrl = TextEditingController();
    final t = widget.i18n.t;

    try {
      await showFuinConfirmDialog(
        context: context,
        title: t('changePwTitle'),
        message: t('changePwSub'),
        confirmLabel: t('btnOk'),
        cancelLabel: t('btnCancel'),
      ).then((bool proceed) async {
        if (!proceed || !mounted) return;
        await showFuinDialogOrForm(currCtrl, newCtrl, confCtrl);
      });
    } finally {
      currCtrl.dispose();
      newCtrl.dispose();
      confCtrl.dispose();
    }
  }

  Future<void> showFuinDialogOrForm(
    TextEditingController currCtrl,
    TextEditingController newCtrl,
    TextEditingController confCtrl,
  ) async {
    final t = widget.i18n.t;
    await showDialog<void>(
      context: context,
      builder: (BuildContext dialogCtx) {
        var errMsg = '';
        var busy = false;
        return StatefulBuilder(
          builder: (BuildContext ctx, StateSetter setLocalState) {
            final colors = ctx.fuin;

            Future<void> submit() async {
              if (busy) return;
              if (newCtrl.text.length < 8) {
                setLocalState(() => errMsg = t('lockTooShortErr'));
                return;
              }
              if (newCtrl.text != confCtrl.text) {
                setLocalState(() => errMsg = t('lockMismatchErr'));
                return;
              }
              setLocalState(() {
                busy = true;
                errMsg = '';
              });
              final newRecovery = await widget.controller.changeMasterPassword(
                currCtrl.text,
                newCtrl.text,
              );
              if (!ctx.mounted) return;
              if (newRecovery == null) {
                setLocalState(() {
                  busy = false;
                  errMsg = t('repromptWrongErr');
                });
                return;
              }
              Navigator.of(dialogCtx).pop();
              if (!mounted) return;
              FuinToastHost.show(context, t('changePwSuccessToast'));
              await showFuinRecoveryKeyDialog(
                context: context,
                controller: widget.controller,
                i18n: widget.i18n,
                recoveryKey: newRecovery,
                isRegenerated: true,
              );
            }

            return Dialog(
              backgroundColor: colors.paper,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(8),
                side: BorderSide(color: colors.border),
              ),
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    Text(
                      t('changePwTitle'),
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        color: colors.text,
                      ),
                    ),
                    const SizedBox(height: 14),
                    TextField(
                      controller: currCtrl,
                      obscureText: true,
                      style: TextStyle(color: colors.text),
                      decoration: InputDecoration(
                        labelText: t('changePwCurrentLabel'),
                        labelStyle: TextStyle(color: colors.muted, fontSize: 12.5),
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: newCtrl,
                      obscureText: true,
                      style: TextStyle(color: colors.text),
                      decoration: InputDecoration(
                        labelText: t('changePwNewLabel'),
                        labelStyle: TextStyle(color: colors.muted, fontSize: 12.5),
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: confCtrl,
                      obscureText: true,
                      style: TextStyle(color: colors.text),
                      decoration: InputDecoration(
                        labelText: t('changePwConfirmLabel'),
                        labelStyle: TextStyle(color: colors.muted, fontSize: 12.5),
                      ),
                    ),
                    if (errMsg.isNotEmpty) ...<Widget>[
                      const SizedBox(height: 10),
                      Text(
                        errMsg,
                        style: TextStyle(fontSize: 12.5, color: colors.red),
                      ),
                    ],
                    const SizedBox(height: 18),
                    Row(
                      children: <Widget>[
                        Expanded(
                          child: OutlinedButton(
                            onPressed: busy
                                ? null
                                : () => Navigator.of(dialogCtx).pop(),
                            child: Text(t('btnCancel')),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: FilledButton(
                            style: FilledButton.styleFrom(
                              backgroundColor: colors.accent,
                              foregroundColor: colors.bg,
                            ),
                            onPressed: busy ? null : submit,
                            child: Text(busy ? '...' : t('btnSave')),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }
}

class _BottomNavItem extends StatelessWidget {
  const _BottomNavItem({
    super.key,
    required this.icon,
    required this.activeIcon,
    required this.label,
    required this.active,
    required this.onTap,
  });

  final IconData icon;
  final IconData activeIcon;
  final String label;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.fuin;
    final color = active ? colors.accent : colors.muted;
    return Expanded(
      child: InkWell(
        onTap: onTap,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: <Widget>[
            Icon(active ? activeIcon : icon, size: 22, color: color),
            const SizedBox(height: 3),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11,
                fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                color: color,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ActionCard extends StatelessWidget {
  const _ActionCard({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.badgeLabel,
    this.badgeColor,
    this.badgeTint,
    this.trailingIcon,
    this.destructive = false,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;
  final String? badgeLabel;
  final Color? badgeColor;
  final Color? badgeTint;
  final IconData? trailingIcon;
  final bool destructive;

  @override
  Widget build(BuildContext context) {
    final colors = context.fuin;
    final accent = destructive ? colors.red : colors.accent;

    return Material(
      color: colors.card,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(8),
        side: BorderSide(color: colors.border),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            children: <Widget>[
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: colors.paper,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: colors.border),
                ),
                child: Icon(icon, size: 19, color: accent),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        Expanded(
                          child: Text(
                            title,
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                              color: destructive ? colors.red : colors.text,
                            ),
                          ),
                        ),
                        if (badgeLabel != null) ...<Widget>[
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: badgeTint ?? colors.accentTint,
                              borderRadius: BorderRadius.circular(4),
                              border: Border.all(
                                color: (badgeColor ?? colors.accent)
                                    .withValues(alpha: 0.4),
                              ),
                            ),
                            child: Text(
                              badgeLabel!,
                              style: FuinTypography.mono(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w700,
                                color: badgeColor ?? colors.accent,
                              ),
                            ),
                          ),
                        ] else ...<Widget>[
                          const SizedBox(width: 8),
                          Icon(
                            trailingIcon ?? Icons.chevron_right,
                            size: trailingIcon != null ? 18 : 20,
                            color: colors.muted,
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      subtitle,
                      style: TextStyle(fontSize: 12, color: colors.muted),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SettingsGroupCard extends StatelessWidget {
  const _SettingsGroupCard({
    required this.title,
    required this.lang,
    required this.child,
  });

  final String title;
  final FuinLang lang;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colors = context.fuin;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: colors.card,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: colors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Text(
            fuinUpperCase(title, lang),
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.5,
              color: colors.muted,
            ),
          ),
          const SizedBox(height: 10),
          child,
        ],
      ),
    );
  }
}

class _SegmentedOptionRow<T> extends StatelessWidget {
  const _SegmentedOptionRow({
    required this.value,
    required this.options,
    required this.onSelected,
    this.monospace = false,
  });

  final T value;
  final List<(T, String)> options;
  final ValueChanged<T> onSelected;
  final bool monospace;

  @override
  Widget build(BuildContext context) {
    final colors = context.fuin;
    return Row(
      children: <Widget>[
        for (var i = 0; i < options.length; i++)
          Expanded(
            child: Padding(
              padding: EdgeInsets.only(right: i < options.length - 1 ? 6 : 0),
              child: Material(
                color: options[i].$1 == value
                    ? colors.accentTint
                    : colors.paper,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(6),
                  side: BorderSide(
                    color: options[i].$1 == value
                        ? colors.accent
                        : colors.border,
                  ),
                ),
                child: InkWell(
                  borderRadius: BorderRadius.circular(6),
                  onTap: () => onSelected(options[i].$1),
                  child: Container(
                    height: 38,
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    alignment: Alignment.center,
                    child: Text(
                      options[i].$2,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: monospace
                          ? FuinTypography.mono(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                              color: options[i].$1 == value
                                  ? colors.accent
                                  : colors.text,
                            )
                          : TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: options[i].$1 == value
                                  ? colors.accent
                                  : colors.text,
                            ),
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _FilterPill extends StatelessWidget {
  const _FilterPill({
    super.key,
    required this.label,
    required this.active,
    required this.onTap,
    this.icon,
    this.trailingIcon,
    this.destructive = false,
    this.maxLabelWidth = 168,
  });

  final String label;
  final bool active;
  final VoidCallback onTap;
  final IconData? icon;
  final IconData? trailingIcon;
  final bool destructive;
  final double maxLabelWidth;

  @override
  Widget build(BuildContext context) {
    final colors = context.fuin;
    final bg = active
        ? (destructive ? colors.red : colors.accent)
        : colors.paper;
    final fg = active ? colors.bg : colors.text;
    final border = active
        ? (destructive ? colors.red : colors.accent)
        : colors.border;

    return Material(
      color: bg,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: border),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              if (icon != null) ...<Widget>[
                Icon(icon, size: 14, color: fg),
                const SizedBox(width: 4),
              ],
              ConstrainedBox(
                constraints: BoxConstraints(maxWidth: maxLabelWidth),
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                    color: fg,
                  ),
                ),
              ),
              if (trailingIcon != null) ...<Widget>[
                const SizedBox(width: 2),
                Icon(trailingIcon, size: 15, color: fg),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _FilterTile extends StatelessWidget {
  const _FilterTile({
    super.key,
    required this.icon,
    required this.label,
    required this.count,
    required this.active,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final int count;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.fuin;
    return Material(
      color: active ? colors.accentTint : colors.card,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(8),
        side: BorderSide(
          color: active ? colors.accent : colors.border,
        ),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
          child: Row(
            children: <Widget>[
              Icon(
                icon,
                size: 17,
                color: active ? colors.accent : colors.muted,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                    color: active ? colors.accent : colors.text,
                  ),
                ),
              ),
              const SizedBox(width: 4),
              Text(
                '$count',
                style: FuinTypography.mono(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: active ? colors.accent : colors.muted,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
