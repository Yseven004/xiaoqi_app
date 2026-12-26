import 'package:shared_preferences/shared_preferences.dart' as native;

import '../models/note.dart';
import '../models/notebook.dart';
import 'account_preferences.dart';
import 'database_service.dart';

enum NoteListOrder {
  updated('最近编辑'),
  newest('创建时间'),
  oldest('创建时间'),
  name('按标题');

  const NoteListOrder(this.label);
  final String label;

  String get notebookLabel => this == name ? '名称' : label;
  bool get byCreation => this == newest || this == oldest;
  NoteListOrder get nextCreation => this == newest ? oldest : newest;
  String get direction => switch (this) {
    newest => '新到旧',
    oldest => '旧到新',
    _ => '',
  };

  // Updated lists already come from the store in pinned / updated order.
  void sortNotes(List<Note> items) {
    if (this == updated) return;
    _Entry key(Note n) => (
      pinned: n.isPinned,
      value: this == name ? n.title : n.createdAt,
      id: n.id!,
    );
    items.sort((a, b) => _compare(key(a), key(b)));
  }

  void sortNotebooks(List<Notebook> items) {
    if (this == updated) return;
    _Entry key(Notebook b) => (
      pinned: b.isPinned,
      value: this == name ? b.name.toLowerCase() : b.createdAt,
      id: b.id!,
    );
    items.sort((a, b) => _compare(key(a), key(b)));
  }

  int _compare(_Entry a, _Entry b) {
    if (a.pinned != b.pinned) return a.pinned ? -1 : 1;
    final comparison = a.value.compareTo(b.value);
    final result = comparison == 0 ? a.id.compareTo(b.id) : comparison;
    return this == newest ? -result : result;
  }
}

typedef _Entry = ({bool pinned, String value, int id});

/// Browser state only. The chat excerpt target and the task write target
/// belong to separate workflows and must not change when a cover is tapped.
class NoteListPreferences {
  NoteListPreferences._(this._key, this._prefs, this.taskId, this.bookId);

  final String _key;
  final native.SharedPreferences _prefs;
  final int? taskId;
  final int? bookId;

  // Null means first visit. Zero records an explicit "全部笔记" selection.
  int? get notebook => _prefs.getInt(_key);
  NoteListOrder get notes => _order('notes');
  NoteListOrder get books => _order('books');
  NoteListOrder _order(String name) =>
      NoteListOrder.values.asNameMap()[_prefs.getString('$_key.$name')] ??
      NoteListOrder.updated;

  static Future<NoteListPreferences?> load({int? taskId, int? bookId}) async {
    final scope = await DatabaseService.currentPrivateNoteScope();
    if (scope == null) return null;
    final where = taskId != null
        ? 'task.$taskId'
        : bookId != null
        ? 'book.$bookId'
        : 'home';
    final key = 'notes.browser.$scope.$where';
    final prefs = await SharedPreferences.getInstance();
    // Account preferences update their in-memory values after the file write.
    // A newly opened panel must see the choice from the panel just dismissed.
    if (prefs is SharedPreferences) await prefs.commit();
    return NoteListPreferences._(key, prefs, taskId, bookId);
  }

  Future<bool> select(int? notebookId) => _prefs.setInt(_key, notebookId ?? 0);

  Future<bool> sort(NoteListOrder order, {required bool notebooks}) =>
      _prefs.setString('$_key.${notebooks ? 'books' : 'notes'}', order.name);
}
