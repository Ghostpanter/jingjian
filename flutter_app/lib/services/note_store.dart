import 'dart:convert';

import 'package:uuid/uuid.dart';

import '../models/note.dart';
import 'app_prefs.dart';
import 'folder_tree.dart';
import 'note_history.dart';
import 'storage/blob_store.dart';
import 'title_clean.dart';

class NoteStore {
  NoteStore._();
  static final NoteStore instance = NoteStore._();

  static const _uuid = Uuid();
  BlobStore? _blobs;

  /// True when this launch found no notes at all (fresh install).
  bool firstRun = false;
  final List<Note> _notes = [];
  final List<String> _extraFolders = [];

  List<String> get extraFolders => List.unmodifiable(_extraFolders);

  BlobStore? get blobs => _blobs;

  bool _isArticle(Note n) => !isEbookBookId(n.bookId);

  /// Every loaded record including ebook chapters. Used only for migration
  /// and handoff into [EbookStore]. Prefer [allNotes] elsewhere.
  List<Note> get rawAll => List.unmodifiable(_notes);

  /// Articles only (ebooks live in [EbookStore] after attach).
  List<Note> get allNotes => List.unmodifiable(_notes.where(_isArticle));

  List<Note> get notes =>
      List.unmodifiable(_notes.where((n) => _isArticle(n) && !n.isTrashed).toList()
        ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt)));

  List<Note> get trash =>
      List.unmodifiable(_notes.where((n) => _isArticle(n) && n.isTrashed).toList()
        ..sort((a, b) => (b.trashedAt ?? 0).compareTo(a.trashedAt ?? 0)));

  /// Move ebook chapters out of the article list. Files stay on disk.
  List<Note> detachEbooks() {
    final moved = _notes.where((n) => !_isArticle(n)).toList();
    _notes.removeWhere((n) => !_isArticle(n));
    return moved;
  }

  Future<void> init({String? root}) async {
    _blobs = await BlobStore.open('notes', root: root);
    _extraFolders
      ..clear()
      ..addAll(AppPrefs.instance.readExtraFolders());
    await _load();
  }

  Future<void> _load() async {
    _notes.clear();
    final blobs = _blobs!;
    for (final key in blobs.keys.where((k) => k.endsWith('.json'))) {
      try {
        final map = jsonDecode(utf8.decode(blobs.readSync(key)!)) as Map<String, dynamic>;
        _notes.add(Note.fromJson(map));
      } catch (_) {
        await blobs.quarantine(key);
      }
    }
    firstRun = _notes.isEmpty;
    if (NoteHistory.instance.ready && _notes.isNotEmpty) {
      try {
        await NoteHistory.instance.prune({for (final n in _notes) _key(n.id)});
      } catch (_) {}
    }
    if (_notes.isEmpty) {
      await create(
        content: '# 欢迎使用静笺\n\n在左侧新建笔记，右侧预览 Markdown。\n\n'
            '- [ ] 任务列表\n'
            '- **加粗** *斜体*\n\n'
            r'$$E = mc^2$$'
            '\n\n'
            '使用 [[欢迎使用静笺]] 双向链接。\n\n'
            '```mermaid\ngraph LR\n  A[编辑] --> B[预览]\n```\n',
      );
    }
  }

  /// File name for a note. Ids that are not plain (e.g. from a hand-made sync
  /// file) are encoded so they can never escape the notes folder.
  static String keyFor(String id) => RegExp(r'^[A-Za-z0-9_-]{1,100}$').hasMatch(id)
      ? '$id.json'
      : 'x-${base64Url.encode(utf8.encode(id)).replaceAll('=', '')}.json';
  static String bodyKeyFor(String id) {
    final k = keyFor(id);
    return k.endsWith('.json') ? '${k.substring(0, k.length - 5)}.body' : '$k.body';
  }
  String _key(String id) => keyFor(id);

  Future<void> _persist(Note note) => _blobs!.write(_key(note.id), utf8.encode(jsonEncode(note.toJson())));

  Future<Note> create({
    String content = '',
    NoteFormat format = NoteFormat.markdown,
    String? folder,
  }) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final note = Note(
      id: _uuid.v4(),
      content: content,
      createdAt: now,
      updatedAt: now,
      format: format,
      folder: folder != null && folder.isNotEmpty ? normalizeFolder(folder) : null,
    );
    _notes.add(note);
    await _persist(note);
    return note;
  }

  Future<void> insert(Note note) async {
    _notes.removeWhere((n) => n.id == note.id);
    _notes.add(note);
    await _persist(note);
  }

  Future<void> update(Note note, {String historyReason = 'auto'}) async {
    final i = _notes.indexWhere((n) => n.id == note.id);
    if (i < 0) return;
    final old = _notes[i].content;
    // External bodies are not versioned (can be tens of MB).
    if (!note.externalBody && old != note.content) {
      await NoteHistory.instance.record(_key(note.id), old, note.content, reason: historyReason);
    }
    _notes[i] = note;
    await _persist(note);
  }

  Future<void> replaceAll(List<Note> notes) async {
    // Articles only: ebook chapter files are never part of this keep-set.
    notes = notes.where(_isArticle).toList();
    final keep = notes.map((n) => n.id).toSet();
    final articles = _notes.where(_isArticle).toList();
    final ebooks = _notes.where((n) => !_isArticle(n)).toList();
    for (final existing in articles) {
      if (!keep.contains(existing.id)) {
        await _blobs!.delete(_key(existing.id));
        await NoteHistory.instance.clear(_key(existing.id));
      }
    }
    final before = {for (final n in articles) n.id: jsonEncode(n.toJson())};
    final oldText = {for (final n in articles) n.id: n.content};
    for (final n in notes) {
      final prev = oldText[n.id];
      if (prev != null && prev != n.content) {
        await NoteHistory.instance.record(_key(n.id), prev, n.content, reason: 'sync');
      }
    }
    _notes
      ..clear()
      ..addAll(ebooks)
      ..addAll(notes);
    // Only write notes that actually changed: a no-op sync used to rewrite
    // every file (≈4.6 s for 5000 notes).
    for (final note in notes) {
      final json = jsonEncode(note.toJson());
      if (before[note.id] == json) continue;
      await _blobs!.write(_key(note.id), utf8.encode(json));
    }
  }

  Future<void> moveToTrash(String id) async {
    final i = _notes.indexWhere((n) => n.id == id);
    if (i < 0) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    final next = _notes[i].copyWith(trashedAt: now, updatedAt: now);
    _notes[i] = next;
    await _persist(next);
  }

  Future<void> restore(String id) async {
    final i = _notes.indexWhere((n) => n.id == id);
    if (i < 0) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    final next = _notes[i].copyWith(restoredAt: now, updatedAt: now);
    _notes[i] = next;
    await _persist(next);
  }

  Future<void> purge(String id) async {
    _notes.removeWhere((n) => n.id == id);
    await NoteHistory.instance.clear(_key(id));
    await _blobs!.delete(_key(id));
    await _blobs!.delete(bodyKeyFor(id));
    final tombs = AppPrefs.instance.readTombstones();
    tombs[id] = DateTime.now().millisecondsSinceEpoch;
    await AppPrefs.instance.writeTombstones(tombs);
  }

  Future<void> setFolder(String id, String? folder) async {
    final note = byId(id);
    if (note == null) return;
    final updated = Note(
      id: note.id,
      content: note.content,
      createdAt: note.createdAt,
      updatedAt: DateTime.now().millisecondsSinceEpoch,
      trashedAt: note.trashedAt,
      restoredAt: note.restoredAt,
      format: note.format,
      folder: folder == null || folder.isEmpty ? null : normalizeFolder(folder),
      bookId: note.bookId,
      bookTitle: note.bookTitle,
      bookAuthor: note.bookAuthor,
      bookCover: note.bookCover,
      chapterIndex: note.chapterIndex,
      readRatio: note.readRatio,
      readAt: note.readAt,
      starred: note.starred,
      starredAt: note.starredAt,
      openedAt: note.openedAt,
      externalBody: note.externalBody,
      noWrap: note.noWrap,
    );
    await update(updated);
  }

  Future<void> toggleStar(String id) async {
    final note = byId(id);
    if (note == null) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    await update(note.copyWith(starred: !note.starred, starredAt: now));
  }

  Future<void> addExtraFolder(String path) async {
    final n = normalizeFolder(path);
    if (n.isEmpty || _extraFolders.contains(n)) return;
    _extraFolders.add(n);
    await AppPrefs.instance.writeExtraFolders(_extraFolders);
  }

  Future<void> removeExtraFolder(String path) async {
    _extraFolders.remove(normalizeFolder(path));
    await AppPrefs.instance.writeExtraFolders(_extraFolders);
  }

  Note? byId(String id) {
    try {
      return _notes.firstWhere((n) => n.id == id);
    } catch (_) {
      return null;
    }
  }

  bool _inFolder(String? folder, String path) =>
      folder != null && (folder == path || folder.startsWith('$path/'));

  /// Rename/move a folder (and its subfolders).
  Future<int> renameFolder(String from, String to) async {
    final a = normalizeFolder(from), b = normalizeFolder(to);
    if (a.isEmpty || b.isEmpty || a == b) return 0;
    if (b.startsWith('$a/')) throw Exception('不能把文件夹移到它自己的子文件夹里');
    var n = 0;
    final now = DateTime.now().millisecondsSinceEpoch;
    for (final note in List<Note>.from(_notes)) {
      if (_inFolder(note.folder, a)) {
        await update(note.copyWith(folder: b + note.folder!.substring(a.length), updatedAt: now));
        n++;
      }
    }
    final extras = List<String>.from(_extraFolders);
    for (final e in extras) {
      if (_inFolder(e, a)) {
        await removeExtraFolder(e);
        await addExtraFolder(b + e.substring(a.length));
      }
    }
    return n;
  }

  /// Move every note of a folder to trash and forget the folder.
  Future<int> trashFolder(String path) async {
    final a = normalizeFolder(path);
    var n = 0;
    for (final note in List<Note>.from(_notes)) {
      if (!note.isTrashed && _inFolder(note.folder, a)) {
        await moveToTrash(note.id);
        n++;
      }
    }
    for (final e in List<String>.from(_extraFolders)) {
      if (_inFolder(e, a)) await removeExtraFolder(e);
    }
    return n;
  }
}
