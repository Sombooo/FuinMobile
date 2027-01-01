import '../services/attachment_service.dart';

class VaultCustomField {
  const VaultCustomField({
    required this.label,
    required this.value,
    this.hidden = false,
  });

  factory VaultCustomField.fromJson(Map<String, dynamic> json) {
    return VaultCustomField(
      label: (json['label'] ?? '').toString(),
      value: json['value'] ?? '',
      hidden: json['hidden'] == true,
    );
  }

  final String label;
  final dynamic value;
  final bool hidden;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'label': label,
        'value': value,
        'hidden': hidden,
      };
}

class VaultPasswordHistoryItem {
  const VaultPasswordHistoryItem({
    required this.password,
    required this.date,
  });

  factory VaultPasswordHistoryItem.fromJson(Map<String, dynamic> json) {
    return VaultPasswordHistoryItem(
      password: json['password'] ?? '',
      date: (json['date'] as num?)?.toInt() ?? 0,
    );
  }

  final dynamic password;
  final int date;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'password': password,
        'date': date,
      };
}

class VaultEntry {
  const VaultEntry({
    required this.id,
    this.type = 'login',
    this.site = '',
    this.username = '',
    this.password = '',
    this.url = '',
    this.category = 'Diğer',
    this.notes = '',
    this.totp = '',
    this.fav = false,
    this.reprompt = false,
    this.created = 0,
    this.updated = 0,
    this.updatedAt = 0,
    this.deletedAt,
    this.isDeleted = false,
    this.cardholderName = '',
    this.cardNumber = '',
    this.cardLastFour = '',
    this.cardBrand = '',
    this.cardExpiry = '',
    this.cardCvv = '',
    this.cardPin = '',
    this.secureNote = '',
    this.sshKeyType = '',
    this.sshPublicKey = '',
    this.sshPrivateKey = '',
    this.sshFingerprint = '',
    this.passkeyRpId = '',
    this.passkeyUserName = '',
    this.passkeyAlg,
    this.passkeySignCount = 0,
    this.tags = const <String>[],
    this.customFields = const <VaultCustomField>[],
    this.attachments = const <VaultAttachment>[],
    this.history = const <VaultPasswordHistoryItem>[],
    this.extra = const <String, dynamic>{},
  });

  factory VaultEntry.fromMap(Map<String, dynamic> raw) {
    const knownKeys = <String>{
      'id',
      'type',
      'site',
      'username',
      'password',
      'url',
      'category',
      'notes',
      'note',
      'totp',
      'fav',
      'reprompt',
      'created',
      'updated',
      'updatedAt',
      'deletedAt',
      'isDeleted',
      'cardholderName',
      'cardNumber',
      'cardLastFour',
      'cardBrand',
      'cardExpiry',
      'cardCvv',
      'cardPin',
      'secureNote',
      'sshKeyType',
      'sshPublicKey',
      'sshPrivateKey',
      'sshFingerprint',
      'passkeyRpId',
      'passkeyUserName',
      'passkeyAlg',
      'passkeySignCount',
      'tags',
      'customFields',
      'attachments',
      'history',
    };

    final extra = <String, dynamic>{};
    raw.forEach((k, v) {
      if (!knownKeys.contains(k)) {
        extra[k] = v;
      }
    });

    final rawTags = raw['tags'];
    final tags = rawTags is List
        ? rawTags.map((e) => e.toString()).where((e) => e.isNotEmpty).toList()
        : const <String>[];

    final rawCf = raw['customFields'];
    final customFields = rawCf is List
        ? rawCf
            .whereType<Map>()
            .map((m) => VaultCustomField.fromJson(Map<String, dynamic>.from(m)))
            .toList()
        : const <VaultCustomField>[];

    final rawAtt = raw['attachments'];
    final attachments = rawAtt is List
        ? rawAtt
            .whereType<Map>()
            .take(AttachmentService.maxAttachmentsPerEntry)
            .map((m) => VaultAttachment.fromJson(Map<String, dynamic>.from(m)))
            .toList()
        : const <VaultAttachment>[];

    final rawHistory = raw['history'];
    final history = rawHistory is List
        ? rawHistory
            .whereType<Map>()
            .map(
              (m) => VaultPasswordHistoryItem.fromJson(
                Map<String, dynamic>.from(m),
              ),
            )
            .toList()
        : const <VaultPasswordHistoryItem>[];

    final updatedVal =
        (raw['updated'] as num?)?.toInt() ?? (raw['updatedAt'] as num?)?.toInt() ?? 0;
    final updatedAtVal = (raw['updatedAt'] as num?)?.toInt() ?? updatedVal;

    return VaultEntry(
      id: (raw['id'] ?? '').toString(),
      type: (raw['type'] ?? 'login').toString(),
      site: (raw['site'] ?? '').toString(),
      username: (raw['username'] ?? '').toString(),
      password: raw['password'] ?? '',
      url: (raw['url'] ?? '').toString(),
      category: (raw['category'] ?? 'Diğer').toString(),
      notes: (raw['notes'] ?? raw['note'] ?? '').toString(),
      totp: raw['totp'] ?? '',
      fav: raw['fav'] == true,
      reprompt: raw['reprompt'] == true,
      created: (raw['created'] as num?)?.toInt() ?? 0,
      updated: updatedVal,
      updatedAt: updatedAtVal,
      deletedAt: (raw['deletedAt'] as num?)?.toInt(),
      isDeleted: raw['isDeleted'] == true,
      cardholderName: (raw['cardholderName'] ?? '').toString(),
      cardNumber: raw['cardNumber'] ?? '',
      cardLastFour: (raw['cardLastFour'] ?? '').toString(),
      cardBrand: (raw['cardBrand'] ?? '').toString(),
      cardExpiry: (raw['cardExpiry'] ?? '').toString(),
      cardCvv: raw['cardCvv'] ?? '',
      cardPin: raw['cardPin'] ?? '',
      secureNote: raw['secureNote'] ?? '',
      sshKeyType: (raw['sshKeyType'] ?? '').toString(),
      sshPublicKey: (raw['sshPublicKey'] ?? '').toString(),
      sshPrivateKey: raw['sshPrivateKey'] ?? '',
      sshFingerprint: (raw['sshFingerprint'] ?? '').toString(),
      passkeyRpId: (raw['passkeyRpId'] ?? '').toString(),
      passkeyUserName: (raw['passkeyUserName'] ?? '').toString(),
      passkeyAlg: (raw['passkeyAlg'] as num?)?.toInt(),
      passkeySignCount: (raw['passkeySignCount'] as num?)?.toInt() ?? 0,
      tags: tags,
      customFields: customFields,
      attachments: attachments,
      history: history,
      extra: extra,
    );
  }

  final String id;
  final String type;
  final String site;
  final String username;
  final dynamic password;
  final String url;
  final String category;
  final String notes;
  final dynamic totp;
  final bool fav;
  final bool reprompt;
  final int created;
  final int updated;
  final int updatedAt;
  final int? deletedAt;
  final bool isDeleted;
  final String cardholderName;
  final dynamic cardNumber;
  final String cardLastFour;
  final String cardBrand;
  final String cardExpiry;
  final dynamic cardCvv;
  final dynamic cardPin;
  final dynamic secureNote;
  final String sshKeyType;
  final String sshPublicKey;
  final dynamic sshPrivateKey;
  final String sshFingerprint;
  final String passkeyRpId;
  final String passkeyUserName;
  final int? passkeyAlg;
  final int passkeySignCount;
  final List<String> tags;
  final List<VaultCustomField> customFields;
  final List<VaultAttachment> attachments;
  final List<VaultPasswordHistoryItem> history;
  final Map<String, dynamic> extra;

  bool get isCard => type == 'card';
  bool get isNote => type == 'note';
  bool get isSshKey => type == 'ssh_key';
  bool get isPasskey => type == 'passkey';
  bool get isLogin => !isCard && !isNote && !isSshKey && !isPasskey;

  bool get hasHttpWarning =>
      url.trim().toLowerCase().startsWith('http://');

  bool get hasWebUrl =>
      url.trim().isNotEmpty &&
      !url.trim().toLowerCase().startsWith('androidapp://');

  Map<String, dynamic> toMap() {
    final map = Map<String, dynamic>.from(extra);
    map.addAll(<String, dynamic>{
      'id': id,
      'type': type,
      'site': site,
      'username': username,
      'password': password,
      'url': url,
      'category': category,
      'notes': notes,
      'note': notes,
      'totp': totp,
      'fav': fav,
      'reprompt': reprompt,
      'created': created,
      'updated': updated,
      'updatedAt': updatedAt,
      if (deletedAt != null) 'deletedAt': deletedAt,
      'isDeleted': isDeleted,
      if (cardholderName.isNotEmpty) 'cardholderName': cardholderName,
      if (cardNumber != '') 'cardNumber': cardNumber,
      if (cardLastFour.isNotEmpty) 'cardLastFour': cardLastFour,
      if (cardBrand.isNotEmpty) 'cardBrand': cardBrand,
      if (cardExpiry.isNotEmpty) 'cardExpiry': cardExpiry,
      if (cardCvv != '') 'cardCvv': cardCvv,
      if (cardPin != '') 'cardPin': cardPin,
      if (secureNote != '') 'secureNote': secureNote,
      if (sshKeyType.isNotEmpty) 'sshKeyType': sshKeyType,
      if (sshPublicKey.isNotEmpty) 'sshPublicKey': sshPublicKey,
      if (sshPrivateKey != '') 'sshPrivateKey': sshPrivateKey,
      if (sshFingerprint.isNotEmpty) 'sshFingerprint': sshFingerprint,
      if (passkeyRpId.isNotEmpty) 'passkeyRpId': passkeyRpId,
      if (passkeyUserName.isNotEmpty) 'passkeyUserName': passkeyUserName,
      if (passkeyAlg != null) 'passkeyAlg': passkeyAlg,
      if (isPasskey) 'passkeySignCount': passkeySignCount,
      if (tags.isNotEmpty) 'tags': tags,
      if (customFields.isNotEmpty)
        'customFields': customFields.map((e) => e.toJson()).toList(),
      if (attachments.isNotEmpty)
        'attachments': attachments.map((e) => e.toJson()).toList(),
      'history': history.map((e) => e.toJson()).toList(),
    });
    return map;
  }

  VaultEntry copyWith({
    String? id,
    String? type,
    String? site,
    String? username,
    dynamic password,
    String? url,
    String? category,
    String? notes,
    dynamic totp,
    bool? fav,
    bool? reprompt,
    int? created,
    int? updated,
    int? updatedAt,
    int? deletedAt,
    bool clearDeletedAt = false,
    bool? isDeleted,
    String? cardholderName,
    dynamic cardNumber,
    String? cardLastFour,
    String? cardBrand,
    String? cardExpiry,
    dynamic cardCvv,
    dynamic cardPin,
    dynamic secureNote,
    String? sshKeyType,
    String? sshPublicKey,
    dynamic sshPrivateKey,
    String? sshFingerprint,
    String? passkeyRpId,
    String? passkeyUserName,
    int? passkeyAlg,
    int? passkeySignCount,
    List<String>? tags,
    List<VaultCustomField>? customFields,
    List<VaultAttachment>? attachments,
    List<VaultPasswordHistoryItem>? history,
    Map<String, dynamic>? extra,
  }) {
    return VaultEntry(
      id: id ?? this.id,
      type: type ?? this.type,
      site: site ?? this.site,
      username: username ?? this.username,
      password: password ?? this.password,
      url: url ?? this.url,
      category: category ?? this.category,
      notes: notes ?? this.notes,
      totp: totp ?? this.totp,
      fav: fav ?? this.fav,
      reprompt: reprompt ?? this.reprompt,
      created: created ?? this.created,
      updated: updated ?? this.updated,
      updatedAt: updatedAt ?? this.updatedAt,
      deletedAt: clearDeletedAt ? null : (deletedAt ?? this.deletedAt),
      isDeleted: isDeleted ?? this.isDeleted,
      cardholderName: cardholderName ?? this.cardholderName,
      cardNumber: cardNumber ?? this.cardNumber,
      cardLastFour: cardLastFour ?? this.cardLastFour,
      cardBrand: cardBrand ?? this.cardBrand,
      cardExpiry: cardExpiry ?? this.cardExpiry,
      cardCvv: cardCvv ?? this.cardCvv,
      cardPin: cardPin ?? this.cardPin,
      secureNote: secureNote ?? this.secureNote,
      sshKeyType: sshKeyType ?? this.sshKeyType,
      sshPublicKey: sshPublicKey ?? this.sshPublicKey,
      sshPrivateKey: sshPrivateKey ?? this.sshPrivateKey,
      sshFingerprint: sshFingerprint ?? this.sshFingerprint,
      passkeyRpId: passkeyRpId ?? this.passkeyRpId,
      passkeyUserName: passkeyUserName ?? this.passkeyUserName,
      passkeyAlg: passkeyAlg ?? this.passkeyAlg,
      passkeySignCount: passkeySignCount ?? this.passkeySignCount,
      tags: tags ?? this.tags,
      customFields: customFields ?? this.customFields,
      attachments: attachments ?? this.attachments,
      history: history ?? this.history,
      extra: extra ?? this.extra,
    );
  }
}

class VaultData {
  const VaultData({
    this.type = 'fuin/vault',
    this.categories = const <String>[],
    this.entries = const <VaultEntry>[],
  });

  factory VaultData.empty() => const VaultData();

  factory VaultData.fromJson(Map<String, dynamic> json) {
    final cats = json['categories'] is List
        ? (json['categories'] as List).map((e) => e.toString()).toList()
        : const <String>[];
    final entries = json['entries'] is List
        ? (json['entries'] as List)
            .whereType<Map>()
            .map((m) => VaultEntry.fromMap(Map<String, dynamic>.from(m)))
            .toList()
        : const <VaultEntry>[];
    return VaultData(
      type: (json['type'] ?? 'fuin/vault').toString(),
      categories: cats,
      entries: entries,
    );
  }

  final String type;
  final List<String> categories;
  final List<VaultEntry> entries;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'type': type,
        'categories': categories,
        'entries': entries.map((e) => e.toMap()).toList(),
      };
}
