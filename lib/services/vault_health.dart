import '../crypto/session_security.dart';
import '../models/vault_entry.dart';
import 'password_generator.dart';

class VaultHealthMetrics {
  const VaultHealthMetrics({
    required this.score,
    required this.totalLogins,
    required this.weakEntries,
    required this.reusedEntries,
    required this.dupPeersById,
    required this.uniqueIssueCount,
    this.httpEntries = const <VaultEntry>[],
  });

  final int score;
  final int totalLogins;
  final List<VaultEntry> weakEntries;
  final List<VaultEntry> reusedEntries;
  final Map<String, List<String>> dupPeersById;
  final int uniqueIssueCount;
  final List<VaultEntry> httpEntries;
}

class VaultHealthAnalyzer {
  VaultHealthAnalyzer._();

  static Future<VaultHealthMetrics> analyze(
    List<VaultEntry> entries,
    FuinSessionSecurity session,
  ) async {
    final activeLogins =
        entries.where((e) => !e.isDeleted && e.isLogin).toList();
    if (activeLogins.isEmpty) {
      return const VaultHealthMetrics(
        score: 100,
        totalLogins: 0,
        weakEntries: <VaultEntry>[],
        reusedEntries: <VaultEntry>[],
        dupPeersById: <String, List<String>>{},
        uniqueIssueCount: 0,
      );
    }

    final weakEntries = <VaultEntry>[];
    final byPassword = <String, List<VaultEntry>>{};

    for (final entry in activeLogins) {
      final raw = await session.memDecrypt(entry.password);
      if (raw.isEmpty) continue;
      final strength = PasswordGenerator.calculateStrength(raw);
      if (strength.score < 2) {
        weakEntries.add(entry);
      }
      byPassword.putIfAbsent(raw, () => <VaultEntry>[]).add(entry);
    }

    final reusedEntries = <VaultEntry>[];
    final dupPeersById = <String, List<String>>{};
    for (final group in byPassword.values) {
      if (group.length <= 1) continue;
      for (final entry in group) {
        reusedEntries.add(entry);
        final peers = group
            .where((other) => other.id != entry.id)
            .map((other) => other.site.isNotEmpty ? other.site : other.username)
            .where((label) => label.isNotEmpty)
            .toList();
        dupPeersById[entry.id] = peers;
      }
    }

    final httpEntries =
        entries.where((e) => !e.isDeleted && e.hasHttpWarning).toList();

    final issueIds = <String>{
      ...weakEntries.map((e) => e.id),
      ...reusedEntries.map((e) => e.id),
      ...httpEntries.map((e) => e.id),
    };

    final total = activeLogins.length;
    final penalty = weakEntries.length * 25 +
        reusedEntries.length * 15 +
        httpEntries.length * 10;
    final maxDenominator = total * 40;
    final rawScore = maxDenominator > 0
        ? (100 - ((penalty / maxDenominator) * 100)).round()
        : 100;
    final score = rawScore.clamp(0, 100);

    return VaultHealthMetrics(
      score: score,
      totalLogins: total,
      weakEntries: weakEntries,
      reusedEntries: reusedEntries,
      dupPeersById: dupPeersById,
      uniqueIssueCount: issueIds.length,
      httpEntries: httpEntries,
    );
  }
}
