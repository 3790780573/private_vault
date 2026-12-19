import 'package:flutter/foundation.dart';
import '../../domain/folder_rules.dart';
import '../../domain/trash_rules.dart';
import '../../domain/vault_models.dart';
class LibraryController extends ChangeNotifier {
  LibraryController({required LibraryIndex library, required TrashIndex trash, MediaCategory category = MediaCategory.photo})
      : _library = library, _trash = trash, _category = category;
  LibraryIndex _library;
  TrashIndex _trash;
  MediaCategory _category;
  final Map<MediaCategory, String> _selectedFolder = {};
  String? _error;
  bool _trashReady = false;
  LibraryIndex get library => _library;
  TrashIndex get trash => _trash;
  MediaCategory get category => _category;
  String? get error => _error;
  bool get trashReady => _trashReady;
  String? get selectedFolderId => _selectedFolder[_category];
  List<FolderRecord> get folders {
    final list = _library.folders.where((f) => f.category == _category).toList();
    list.sort((a, b) => a.sortIndex.compareTo(b.sortIndex));
    return list;
  }
  List<VaultItemRecord> get visibleItems {
    final folderId = selectedFolderId;
    return _library.items.where((i) => i.category == _category && (folderId == null || i.folderId == folderId)).toList(growable: false);
  }
  void selectCategory(MediaCategory category) { _category = category; _error = null; notifyListeners(); }
  void selectFolder(String? folderId) {
    if (folderId != null && !_library.folders.any((f) => f.id == folderId && f.category == _category)) return;
    if (folderId == null) { _selectedFolder.remove(_category); } else { _selectedFolder[_category] = folderId; }
    _error = null;
    notifyListeners();
  }
  void replaceTrash(TrashIndex trash) {
    if (trash.vaultId != _library.vaultId) {
      _error = '回收站索引与主库不匹配';
      notifyListeners();
      return;
    }
    _trash = trash; _trashReady = true; _error = null; notifyListeners();
  }
  void enableTrash() { _trashReady = true; _error = null; notifyListeners(); }
  void mergePendingTrash() {
    final pending = _library.pendingTrash;
    if (pending.isEmpty) return;
    final seen = _trash.items.map((entry) => entry.item.id).toSet();
    final fresh = <TrashItemRecord>[];
    for (final entry in pending) {
      if (seen.add(entry.item.id)) fresh.add(entry);
    }
    _trash = _trash.copyWith(items: [..._trash.items, ...fresh], revision: _trash.revision + 1);
    _library = _library.copyWith(pendingTrash: const [], revision: _library.revision + 1);
    _error = null;
    notifyListeners();
  }
  void replaceIndexes({required LibraryIndex library, required TrashIndex trash}) {
    _library = library; _trash = trash; _error = null; notifyListeners();
  }
  bool createFolder({required String id, required String name, required int nowMs}) =>
      _apply(() { _library = FolderRules.createFolder(_library, id: id, category: _category, name: name, nowMs: nowMs); });
  bool renameFolder({required String folderId, required String name}) =>
      _apply(() { _library = FolderRules.renameFolder(_library, folderId: folderId, name: name); });
  bool reorderFolders(List<String> orderedIds) =>
      _apply(() { _library = FolderRules.reorderFolders(_library, category: _category, orderedIds: orderedIds); });
  bool moveItem({required String itemId, required String targetFolderId}) =>
      _apply(() { _library = FolderRules.moveItem(_library, itemId: itemId, targetFolderId: targetFolderId); });
  bool deleteFolder({required String folderId, required FolderDeleteMode mode, required int nowMs}) {
    if (mode == FolderDeleteMode.moveToTrash && !_trashReady) {
      _error = '请先进入回收站并输入回收站密码'; notifyListeners(); return false;
    }
    return _apply(() {
      final result = FolderRules.deleteFolder(_library, _trash, folderId: folderId, mode: mode, nowMs: nowMs);
      _library = result.library; _trash = result.trash;
      if (selectedFolderId == folderId) _selectedFolder.remove(_category);
    });
  }
  bool restoreTrashItem(String itemId) {
    return _apply(() {
      final result = TrashRules.restore(_library, _trash, itemId: itemId);
      _library = result.library; _trash = result.trash;
    });
  }
  bool restoreTrashItems(Iterable<String> itemIds) {
    final ids = itemIds.toSet();
    if (ids.isEmpty) return false;
    return _apply(() {
      var library = _library;
      var trash = _trash;
      for (final id in ids) {
        final result = TrashRules.restore(library, trash, itemId: id);
        library = result.library;
        trash = result.trash;
      }
      _library = library;
      _trash = trash;
    });
  }
  List<VaultItemRecord> purgeTrash({required TrashRetention retention, required int nowMs}) {
    try {
      final result = TrashRules.purgeExpired(_trash, retention: retention, nowMs: nowMs);
      _trash = result.trash; _error = null; notifyListeners(); return result.removed;
    } on TrashRuleError catch (error) { _error = _message(error); notifyListeners(); return const []; }
  }
  List<VaultItemRecord> clearTrash() {
    try {
      final result = TrashRules.empty(_trash);
      _trash = result.trash; _error = null; notifyListeners(); return result.removed;
    } on TrashRuleError catch (error) { _error = _message(error); notifyListeners(); return const []; }
  }
  bool addImportedItems(Iterable<VaultItemRecord> imported) {
    return _apply(() {
      final items = [..._library.items];
      for (final item in imported) {
        if (!_library.folders.any((f) => f.id == item.folderId && f.category == item.category)) {
          throw FolderRuleError.folderNotFound;
        }
        if (items.any((existing) => existing.id == item.id)) throw FolderRuleError.duplicateId;
        items.add(item);
      }
      if (imported.isEmpty) return;
      _library = _library.copyWith(items: items, revision: _library.revision + 1);
    });
  }
  String? ensureRestoredFolder({required MediaCategory category, required String name, required String id, required int nowMs}) {
    final clean = name.trim();
    if (clean.isEmpty) return null;
    final existing = _library.folders.where((f) => f.category == category && f.name == clean).firstOrNull;
    if (existing != null) return existing.id;
    final ok = _apply(() {
      _library = FolderRules.createFolder(_library, id: id, category: category, name: clean, nowMs: nowMs);
    });
    return ok ? id : null;
  }
  bool addRestoredTrashItems(Iterable<TrashItemRecord> entries) {
    if (!_trashReady) { _error = '请先解锁回收站'; notifyListeners(); return false; }
    final list = entries.toList(growable: false);
    return _apply(() {
      final items = [..._trash.items];
      for (final entry in list) {
        if (items.any((existing) => existing.item.id == entry.item.id)) throw TrashRuleError.duplicateId;
        items.add(entry);
      }
      if (list.isEmpty) return;
      _trash = _trash.copyWith(items: items, revision: _trash.revision + 1);
    });
  }
  bool deleteItem({required String itemId, required int nowMs}) {
    if (!_library.items.any((i) => i.id == itemId)) { _error = '条目不存在'; notifyListeners(); return false; }
    return _apply(() {
      final item = _library.items.firstWhere((i) => i.id == itemId);
      if (_trash.items.any((e) => e.item.id == itemId) || _library.pendingTrash.any((e) => e.item.id == itemId)) {
        throw FolderRuleError.duplicateId;
      }
      final entry = TrashItemRecord(item: item, deletedAtUtcMs: nowMs);
      final nextLibrary = _library.copyWith(items: _library.items.where((i) => i.id != itemId).toList(), revision: _library.revision + 1);
      if (_trashReady) {
        _library = nextLibrary;
        _trash = _trash.copyWith(items: [..._trash.items, entry], revision: _trash.revision + 1);
      } else {
        _library = nextLibrary.copyWith(pendingTrash: [..._library.pendingTrash, entry]);
      }
    });
  }
  bool toggleFavorite(String itemId) {
    return _apply(() {
      final index = _library.items.indexWhere((item) => item.id == itemId);
      if (index < 0) throw FolderRuleError.itemNotFound;
      final items = [..._library.items];
      items[index] = items[index].withFavorite(!items[index].isFavorite);
      _library = _library.copyWith(items: items, revision: _library.revision + 1);
    });
  }
  bool isFavorite(String itemId) => _library.items.any((item) => item.id == itemId && item.isFavorite);
  bool deleteItems({required Iterable<String> itemIds, required int nowMs}) {
    final ids = itemIds.toSet();
    if (ids.isEmpty) return false;
    return _apply(() {
      final moving = _library.items.where((item) => ids.contains(item.id)).toList();
      if (moving.length != ids.length) throw FolderRuleError.itemNotFound;
      if (moving.any((item) => _trash.items.any((entry) => entry.item.id == item.id) || _library.pendingTrash.any((entry) => entry.item.id == item.id))) {
        throw TrashRuleError.duplicateId;
      }
      final entries = [for (final item in moving) TrashItemRecord(item: item, deletedAtUtcMs: nowMs)];
      final nextLibrary = _library.copyWith(items: _library.items.where((item) => !ids.contains(item.id)).toList(), revision: _library.revision + 1);
      if (_trashReady) {
        _library = nextLibrary;
        _trash = _trash.copyWith(items: [..._trash.items, ...entries], revision: _trash.revision + 1);
      } else {
        _library = nextLibrary.copyWith(pendingTrash: [..._library.pendingTrash, ...entries]);
      }
    });
  }
  VaultItemRecord? purgeTrashItem(String itemId) {
    final result = TrashRules.removeMany(_trash, {itemId});
    if (result.removed.isEmpty) { _error = '回收站条目不存在'; notifyListeners(); return null; }
    _trash = result.trash; _error = null; notifyListeners(); return result.removed.single;
  }
  List<VaultItemRecord> purgeTrashItems(Iterable<String> itemIds) {
    final result = TrashRules.removeMany(_trash, itemIds.toSet());
    if (result.removed.isEmpty) { _error = '回收站条目不存在'; notifyListeners(); return const []; }
    _trash = result.trash; _error = null; notifyListeners(); return result.removed;
  }
  bool _apply(void Function() operation) {
    try {
      operation(); _error = null; notifyListeners(); return true;
    } on Object catch (error) { _error = _message(error); notifyListeners(); return false; }
  }
  String _message(Object error) {
    if (error is FolderRuleError) {
      return switch (error) {
        FolderRuleError.defaultFolderProtected => '默认文件夹不能删除',
        FolderRuleError.folderNotFound => '文件夹不存在',
        FolderRuleError.itemNotFound => '条目不存在',
        FolderRuleError.invalidName => '文件夹名称无效',
        FolderRuleError.invalidOrder => '文件夹顺序无效',
        FolderRuleError.duplicateId => '记录重复',
        FolderRuleError.categoryMismatch => '不能移动到其他类别的文件夹',
        _ => '文件夹操作失败',
      };
    }
    if (error is TrashRuleError) return '回收站操作失败';
    return '操作失败';
  }
}
