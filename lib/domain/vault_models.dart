final RegExp _sha256Pattern = RegExp(r'^[0-9a-f]{64}$');

Map<String, Object?> _asMap(Object? value, String name) {
  if (value is! Map) {
    throw FormatException('$name must be an object');
  }
  final result = <String, Object?>{};
  for (final entry in value.entries) {
    final key = entry.key;
    if (key is! String) {
      throw FormatException('$name keys must be strings');
    }
    result[key] = entry.value;
  }
  return result;
}

String _reqString(Map<String, Object?> json, String key) {
  final value = json[key];
  if (value is String) return value;
  throw FormatException('$key must be a string');
}

String _reqNonEmpty(Map<String, Object?> json, String key) {
  final value = _reqString(json, key);
  if (value.trim().isEmpty) {
    throw FormatException('$key must not be blank');
  }
  return value;
}

int _reqInt(Map<String, Object?> json, String key) {
  final value = json[key];
  if (value is int) return value;
  throw FormatException('$key must be an integer');
}

int _nonNegativeInt(Map<String, Object?> json, String key) {
  final value = _reqInt(json, key);
  if (value < 0) throw FormatException('$key must be non-negative');
  return value;
}

int _positiveInt(Map<String, Object?> json, String key) {
  final value = _reqInt(json, key);
  if (value < 1) throw FormatException('$key must be positive');
  return value;
}

bool _reqBool(Map<String, Object?> json, String key) {
  final value = json[key];
  if (value is bool) return value;
  throw FormatException('$key must be a boolean');
}

String? _optString(Map<String, Object?> json, String key) {
  final value = json[key];
  if (value == null) return null;
  if (value is String) return value;
  throw FormatException('$key must be a string or null');
}

List<Object?> _reqList(Map<String, Object?> json, String key) {
  final value = json[key];
  if (value is List) return List<Object?>.from(value);
  throw FormatException('$key must be an array');
}

String _reqSha256(Map<String, Object?> json, String key) {
  final value = _reqString(json, key);
  if (!_sha256Pattern.hasMatch(value)) {
    throw FormatException('$key must be lowercase SHA-256 hex');
  }
  return value;
}

enum MediaCategory {
  photo('photo'),
  video('video'),
  file('file');

  const MediaCategory(this.wire);
  final String wire;

  static MediaCategory fromWire(Object? value) {
    for (final candidate in values) {
      if (candidate.wire == value) return candidate;
    }
    throw FormatException('Unknown media category: $value');
  }
}

enum UnlockMethod {
  pin6('pin6'),
  pattern('pattern');

  const UnlockMethod(this.wire);
  final String wire;

  static UnlockMethod fromWire(Object? value) {
    for (final candidate in values) {
      if (candidate.wire == value) return candidate;
    }
    throw FormatException('Unknown unlock method: $value');
  }
}

enum AppearanceMode {
  system('system'),
  light('light'),
  dark('dark');

  const AppearanceMode(this.wire);
  final String wire;

  static AppearanceMode fromWire(Object? value) {
    for (final candidate in values) {
      if (candidate.wire == value) return candidate;
    }
    throw FormatException('Unknown appearance mode: $value');
  }
}

enum LibraryLayout {
  grid('grid'),
  list('list');

  const LibraryLayout(this.wire);
  final String wire;

  static LibraryLayout fromWire(Object? value) {
    for (final candidate in values) {
      if (candidate.wire == value) return candidate;
    }
    throw FormatException('Unknown library layout: $value');
  }
}

enum TrashRetention {
  days7('days7', 7),
  days30('days30', 30),
  days90('days90', 90),
  forever('never', null);

  const TrashRetention(this.wire, this.retentionDays);
  final String wire;
  final int? retentionDays;

  static TrashRetention fromWire(Object? value) {
    for (final candidate in values) {
      if (candidate.wire == value) return candidate;
    }
    throw FormatException('Unknown trash retention: $value');
  }
}

class FolderRecord {
  FolderRecord({
    required this.id,
    required this.category,
    required this.name,
    required this.sortIndex,
    required this.isDefault,
    required this.createdAtUtcMs,
  }) : assert(id.isNotEmpty),
       assert(name.trim().isNotEmpty),
       assert(sortIndex >= 0);

  final String id;
  final MediaCategory category;
  final String name;
  final int sortIndex;
  final bool isDefault;
  final int createdAtUtcMs;

  FolderRecord copyWith({String? name, int? sortIndex}) {
    return FolderRecord(
      id: id,
      category: category,
      name: name ?? this.name,
      sortIndex: sortIndex ?? this.sortIndex,
      isDefault: isDefault,
      createdAtUtcMs: createdAtUtcMs,
    );
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'category': category.wire,
    'name': name,
    'sort_index': sortIndex,
    'is_default': isDefault,
    'created_at_ms': createdAtUtcMs,
  };

  factory FolderRecord.fromJson(Map<String, Object?> json) {
    return FolderRecord(
      id: _reqNonEmpty(json, 'id'),
      category: MediaCategory.fromWire(json['category']),
      name: _reqNonEmpty(json, 'name'),
      sortIndex: _nonNegativeInt(json, 'sort_index'),
      isDefault: _reqBool(json, 'is_default'),
      createdAtUtcMs: _nonNegativeInt(json, 'created_at_ms'),
    );
  }
}

class VaultItemRecord {
  VaultItemRecord({
    required this.id,
    required this.category,
    required this.folderId,
    required this.displayName,
    required this.uti,
    required this.sizeBytes,
    required this.plaintextSha256Hex,
    required this.blobId,
    required this.thumbnailBlobId,
    required this.keyEpoch,
    required this.importedAtUtcMs,
    this.isFavorite = false,
  }) : assert(id.isNotEmpty),
       assert(folderId.isNotEmpty),
       assert(displayName.trim().isNotEmpty),
       assert(uti.isNotEmpty),
       assert(sizeBytes >= 0),
       assert(plaintextSha256Hex.length == 64),
       assert(blobId.isNotEmpty),
       assert(thumbnailBlobId == null || thumbnailBlobId.isNotEmpty),
       assert(keyEpoch > 0);

  final String id;
  final MediaCategory category;
  final String folderId;
  final String displayName;
  final String uti;
  final int sizeBytes;
  final String plaintextSha256Hex;
  final String blobId;
  final String? thumbnailBlobId;
  final int keyEpoch;
  final int importedAtUtcMs;
  final bool isFavorite;

  VaultItemRecord withFolderId(String newFolderId) {
    return VaultItemRecord(
      id: id,
      category: category,
      folderId: newFolderId,
      displayName: displayName,
      uti: uti,
      sizeBytes: sizeBytes,
      plaintextSha256Hex: plaintextSha256Hex,
      blobId: blobId,
      thumbnailBlobId: thumbnailBlobId,
      keyEpoch: keyEpoch,
      importedAtUtcMs: importedAtUtcMs,
      isFavorite: isFavorite,
    );
  }

  VaultItemRecord withFavorite(bool favorite) {
    return VaultItemRecord(
      id: id,
      category: category,
      folderId: folderId,
      displayName: displayName,
      uti: uti,
      sizeBytes: sizeBytes,
      plaintextSha256Hex: plaintextSha256Hex,
      blobId: blobId,
      thumbnailBlobId: thumbnailBlobId,
      keyEpoch: keyEpoch,
      importedAtUtcMs: importedAtUtcMs,
      isFavorite: favorite,
    );
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'category': category.wire,
    'folder_id': folderId,
    'display_name': displayName,
    'uti': uti,
    'size_bytes': sizeBytes,
    'plaintext_sha256': plaintextSha256Hex,
    'blob_id': blobId,
    'thumbnail_blob_id': thumbnailBlobId,
    'key_epoch': keyEpoch,
    'imported_at_ms': importedAtUtcMs,
    'is_favorite': isFavorite,
  };

  factory VaultItemRecord.fromJson(Map<String, Object?> json) {
    final thumbnailBlobId = _optString(json, 'thumbnail_blob_id');
    if (thumbnailBlobId != null && thumbnailBlobId.isEmpty) {
      throw const FormatException('thumbnail_blob_id must not be empty');
    }
    return VaultItemRecord(
      id: _reqNonEmpty(json, 'id'),
      category: MediaCategory.fromWire(json['category']),
      folderId: _reqNonEmpty(json, 'folder_id'),
      displayName: _reqNonEmpty(json, 'display_name'),
      uti: _reqNonEmpty(json, 'uti'),
      sizeBytes: _nonNegativeInt(json, 'size_bytes'),
      plaintextSha256Hex: _reqSha256(json, 'plaintext_sha256'),
      blobId: _reqNonEmpty(json, 'blob_id'),
      thumbnailBlobId: thumbnailBlobId,
      keyEpoch: _positiveInt(json, 'key_epoch'),
      importedAtUtcMs: _nonNegativeInt(json, 'imported_at_ms'),
      isFavorite: json['is_favorite'] == true,
    );
  }
}

class TrashItemRecord {
  TrashItemRecord({required this.item, required this.deletedAtUtcMs})
    : assert(deletedAtUtcMs >= 0);

  final VaultItemRecord item;
  final int deletedAtUtcMs;

  Map<String, Object?> toJson() => {
    'item': item.toJson(),
    'deleted_at_ms': deletedAtUtcMs,
  };

  factory TrashItemRecord.fromJson(Map<String, Object?> json) {
    return TrashItemRecord(
      item: VaultItemRecord.fromJson(_asMap(json['item'], 'item')),
      deletedAtUtcMs: _nonNegativeInt(json, 'deleted_at_ms'),
    );
  }
}

class LibraryIndex {
  LibraryIndex({
    this.schemaVersion = 1,
    required this.vaultId,
    required this.keyEpoch,
    required this.revision,
    required Iterable<FolderRecord> folders,
    required Iterable<VaultItemRecord> items,
    Iterable<TrashItemRecord> pendingTrash = const [],
  }) : folders = List<FolderRecord>.unmodifiable(folders),
       items = List<VaultItemRecord>.unmodifiable(items),
       pendingTrash = List<TrashItemRecord>.unmodifiable(pendingTrash) {
    validate();
  }

  static const int currentSchemaVersion = 1;

  final int schemaVersion;
  final String vaultId;
  final int keyEpoch;
  final int revision;
  final List<FolderRecord> folders;
  final List<VaultItemRecord> items;
  final List<TrashItemRecord> pendingTrash;

  void validate() {
    if (schemaVersion != currentSchemaVersion) {
      throw StateError('Unsupported LibraryIndex schema: $schemaVersion');
    }
    if (vaultId.isEmpty) throw StateError('vaultId must not be empty');
    if (keyEpoch < 1) throw StateError('keyEpoch must be positive');
    if (revision < 0) throw StateError('revision must be non-negative');

    final byId = <String, FolderRecord>{};
    for (final folder in folders) {
      if (byId.containsKey(folder.id)) {
        throw StateError('Duplicate folder id ${folder.id}');
      }
      if (folder.sortIndex < 0 || folder.name.trim().isEmpty) {
        throw StateError('Invalid folder ${folder.id}');
      }
      byId[folder.id] = folder;
    }

    for (final category in MediaCategory.values) {
      final inCategory = folders.where((f) => f.category == category).toList();
      if (inCategory.isEmpty) {
        throw StateError('No folder for ${category.wire}');
      }
      final defaults = inCategory.where((f) => f.isDefault).length;
      if (defaults != 1) {
        throw StateError('${category.wire} must have exactly one default folder');
      }
    }

    final itemIds = <String>{};
    for (final item in items) {
      if (!itemIds.add(item.id)) {
        throw StateError('Duplicate item id ${item.id}');
      }
      final folder = byId[item.folderId];
      if (folder == null) {
        throw StateError('Item ${item.id} references missing folder');
      }
      if (folder.category != item.category) {
        throw StateError('Item ${item.id} category and folder differ');
      }
    }
  }

  LibraryIndex copyWith({
    int? keyEpoch,
    int? revision,
    Iterable<FolderRecord>? folders,
    Iterable<VaultItemRecord>? items,
    Iterable<TrashItemRecord>? pendingTrash,
  }) {
    return LibraryIndex(
      schemaVersion: schemaVersion,
      vaultId: vaultId,
      keyEpoch: keyEpoch ?? this.keyEpoch,
      revision: revision ?? this.revision,
      folders: folders ?? this.folders,
      items: items ?? this.items,
      pendingTrash: pendingTrash ?? this.pendingTrash,
    );
  }

  Map<String, Object?> toJson() => {
    'schema_version': schemaVersion,
    'vault_id': vaultId,
    'key_epoch': keyEpoch,
    'revision': revision,
    'folders': folders.map((f) => f.toJson()).toList(growable: false),
    'items': items.map((i) => i.toJson()).toList(growable: false),
    'pending_trash': pendingTrash.map((e) => e.toJson()).toList(growable: false),
  };

  factory LibraryIndex.fromJson(Map<String, Object?> json) {
    final pending = json['pending_trash'];
    return LibraryIndex(
      schemaVersion: _reqInt(json, 'schema_version'),
      vaultId: _reqNonEmpty(json, 'vault_id'),
      keyEpoch: _positiveInt(json, 'key_epoch'),
      revision: _nonNegativeInt(json, 'revision'),
      folders: _reqList(json, 'folders')
          .map((e) => FolderRecord.fromJson(_asMap(e, 'folder')))
          .toList(growable: false),
      items: _reqList(json, 'items')
          .map((e) => VaultItemRecord.fromJson(_asMap(e, 'item')))
          .toList(growable: false),
      pendingTrash: pending == null
          ? const []
          : (pending is List
              ? pending.map((e) => TrashItemRecord.fromJson(_asMap(e, 'trash_item'))).toList(growable: false)
              : throw const FormatException('pending_trash must be a list')),
    );
  }
}

class TrashIndex {
  TrashIndex({
    this.schemaVersion = 1,
    required this.vaultId,
    required this.revision,
    required Iterable<TrashItemRecord> items,
  }) : items = List<TrashItemRecord>.unmodifiable(items) {
    validate();
  }

  static const int currentSchemaVersion = 1;

  final int schemaVersion;
  final String vaultId;
  final int revision;
  final List<TrashItemRecord> items;

  void validate() {
    if (schemaVersion != currentSchemaVersion) {
      throw StateError('Unsupported TrashIndex schema: $schemaVersion');
    }
    if (vaultId.isEmpty) throw StateError('vaultId must not be empty');
    if (revision < 0) throw StateError('revision must be non-negative');
    final ids = <String>{};
    for (final entry in items) {
      if (!ids.add(entry.item.id)) {
        throw StateError('Duplicate trash item id ${entry.item.id}');
      }
      if (entry.deletedAtUtcMs < 0) {
        throw StateError('Negative deleted time for ${entry.item.id}');
      }
    }
  }

  TrashIndex copyWith({
    int? revision,
    Iterable<TrashItemRecord>? items,
  }) {
    return TrashIndex(
      schemaVersion: schemaVersion,
      vaultId: vaultId,
      revision: revision ?? this.revision,
      items: items ?? this.items,
    );
  }

  Map<String, Object?> toJson() => {
    'schema_version': schemaVersion,
    'vault_id': vaultId,
    'revision': revision,
    'items': items.map((e) => e.toJson()).toList(growable: false),
  };

  factory TrashIndex.fromJson(Map<String, Object?> json) {
    return TrashIndex(
      schemaVersion: _reqInt(json, 'schema_version'),
      vaultId: _reqNonEmpty(json, 'vault_id'),
      revision: _nonNegativeInt(json, 'revision'),
      items: _reqList(json, 'items')
          .map((e) => TrashItemRecord.fromJson(_asMap(e, 'trash_item')))
          .toList(growable: false),
    );
  }
}

class VaultPreferences {
  VaultPreferences({
    this.unlockMethod = UnlockMethod.pin6,
    this.appearance = AppearanceMode.system,
    this.trashRetention = TrashRetention.days30,
    this.screenshotNoticeEnabled = true,
    this.backgroundPrivacyCoverEnabled = true,
    this.deleteOriginalsAfterImport = false,
    this.libraryLayout = LibraryLayout.grid,
    this.onboardingCompleted = false,
    this.lastBackupAtUtcMs = 0,
    this.lastBackupReminderAtUtcMs = 0,
  });

  final UnlockMethod unlockMethod;
  final AppearanceMode appearance;
  final TrashRetention trashRetention;
  final bool screenshotNoticeEnabled;
  final bool backgroundPrivacyCoverEnabled;
  final bool deleteOriginalsAfterImport;
  final LibraryLayout libraryLayout;
  final bool onboardingCompleted;
  final int lastBackupAtUtcMs;
  final int lastBackupReminderAtUtcMs;

  VaultPreferences copyWith({
    UnlockMethod? unlockMethod,
    AppearanceMode? appearance,
    TrashRetention? trashRetention,
    bool? screenshotNoticeEnabled,
    bool? backgroundPrivacyCoverEnabled,
    bool? deleteOriginalsAfterImport,
    LibraryLayout? libraryLayout,
    bool? onboardingCompleted,
    int? lastBackupAtUtcMs,
    int? lastBackupReminderAtUtcMs,
  }) {
    return VaultPreferences(
      unlockMethod: unlockMethod ?? this.unlockMethod,
      appearance: appearance ?? this.appearance,
      trashRetention: trashRetention ?? this.trashRetention,
      screenshotNoticeEnabled:
          screenshotNoticeEnabled ?? this.screenshotNoticeEnabled,
      backgroundPrivacyCoverEnabled:
          backgroundPrivacyCoverEnabled ?? this.backgroundPrivacyCoverEnabled,
      deleteOriginalsAfterImport:
          deleteOriginalsAfterImport ?? this.deleteOriginalsAfterImport,
      libraryLayout: libraryLayout ?? this.libraryLayout,
      onboardingCompleted: onboardingCompleted ?? this.onboardingCompleted,
      lastBackupAtUtcMs: lastBackupAtUtcMs ?? this.lastBackupAtUtcMs,
      lastBackupReminderAtUtcMs: lastBackupReminderAtUtcMs ?? this.lastBackupReminderAtUtcMs,
    );
  }

  Map<String, Object?> toJson() => {
    'unlock_method': unlockMethod.wire,
    'appearance': appearance.wire,
    'trash_retention': trashRetention.wire,
    'screenshot_notice_enabled': screenshotNoticeEnabled,
    'background_privacy_cover_enabled': backgroundPrivacyCoverEnabled,
    'delete_originals_after_import': deleteOriginalsAfterImport,
    'library_layout': libraryLayout.wire,
    'onboarding_completed': onboardingCompleted,
    'last_backup_at_ms': lastBackupAtUtcMs,
    'last_backup_reminder_at_ms': lastBackupReminderAtUtcMs,
  };

  factory VaultPreferences.fromJson(Map<String, Object?> json) {
    return VaultPreferences(
      unlockMethod: UnlockMethod.fromWire(json['unlock_method']),
      appearance: AppearanceMode.fromWire(json['appearance']),
      trashRetention: TrashRetention.fromWire(json['trash_retention']),
      screenshotNoticeEnabled: _reqBool(json, 'screenshot_notice_enabled'),
      backgroundPrivacyCoverEnabled: _reqBool(
        json,
        'background_privacy_cover_enabled',
      ),
      deleteOriginalsAfterImport: _reqBool(
        json,
        'delete_originals_after_import',
      ),
      libraryLayout: json['library_layout'] == null
          ? LibraryLayout.grid
          : LibraryLayout.fromWire(json['library_layout']),
      onboardingCompleted: json['onboarding_completed'] == true,
      lastBackupAtUtcMs: json['last_backup_at_ms'] is num
          ? (json['last_backup_at_ms'] as num).toInt()
          : 0,
      lastBackupReminderAtUtcMs: json['last_backup_reminder_at_ms'] is num
          ? (json['last_backup_reminder_at_ms'] as num).toInt()
          : 0,
    );
  }
}
