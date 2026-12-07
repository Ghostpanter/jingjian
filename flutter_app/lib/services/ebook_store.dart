import 'dart:convert';

import '../models/note.dart';
import 'app_prefs.dart';
import 'bookshelf.dart';
import 'note_history.dart';
import 'note_store.dart';
import 'storage/blob_store.dart';
import 'title_clean.dart';

/// Separate repository for imported ebooks. Chapters are still stored as the
/// same JSON files on disk (so 1.8.5 data is reused), but they are no longer
/// part of [NoteStore] lists, search, or note-sync merge.
class EbookStore {
  EbookStore._();
  static final EbookStore instance = EbookStore._();
  BlobStore? _blobs;
  final List<Note> _chapters = [];

  List<Note> get allChapters => List.unmodifiable(_chapters);

  Set<String> get ids => {for (final c in _chapters) c.id};

  bool get isEmpty => _chapters.isEmpty;

  List<BookEntry> get books => bookshelf(_chapters);

  List<Note> chaptersOf(String bookId) => bookChapters(_chapters, bookId);

  BookEntry? book(String bookId) => books.where((b) => b.id == bookId).firstOrNull;

  Note? chapterById(String id) {
    for (final c in _chapters) {
      if (c.id == id) return c;
    }
    return null;
  }

  bool isChapter(String id) => chapterById(id) != null;

  /// Take every note with a bookId out of [store]. Files stay where they are.
  Future<int> attach(NoteStore store) async {
    _blobs = store.blobs;
    final moved = store.detachEbooks();
    _chapters
      ..clear()
      ..addAll(moved);
    // Soft-migrate already-imported books: scrub CSS residue / pirate filenames.
    for (var i = 0; i < _chapters.length; i++) {
      final c = _chapters[i];
      var body = cleanEbookBody(c.content);
      final heading = cleanDisplayTitle(c.title);
      final first = RegExp(r'^#\s+.+$', multiLine: true).firstMatch(body);
      if (first != null && first.start < 80 && heading.isNotEmpty) {
        body = body.replaceFirst(first[0]!, '# $heading');
      }
      final bookTitle = c.bookTitle == null || c.bookTitle!.trim().isEmpty
          ? c.bookTitle
          : cleanBookTitle(c.bookTitle!);
      if (body == c.content && bookTitle == c.bookTitle) continue;
      final next = c.copyWith(content: body, bookTitle: bookTitle);
      _chapters[i] = next;
      await _persist(next);
    }
    return moved.length;
  }

  Future<void> _persist(Note note) async {
    final blobs = _blobs;
    if (blobs == null) return;
    await blobs.write(NoteStore.keyFor(note.id), utf8.encode(jsonEncode(note.toJson())));
  }

  /// Persist a fully-formed chapter that already has book metadata.
  Future<void> insertChapter(Note note) async {
    if (!isEbookBookId(note.bookId)) {
      throw ArgumentError('insertChapter requires a bookId');
    }
    final i = _chapters.indexWhere((c) => c.id == note.id);
    if (i >= 0) {
      _chapters[i] = note;
    } else {
      _chapters.add(note);
    }
    await _persist(note);
  }


  Future<void> markOpened(String chapterId, {double? offset}) async {
    final ch = chapterById(chapterId);
    if (ch == null || ch.bookId == null) return;
    final prev = AppPrefs.instance.readEbookReadingPos(ch.bookId!);
    final off = offset ?? (prev?.chapterId == chapterId ? prev!.offset : 0);
    await AppPrefs.instance.writeEbookProgress(ch.bookId!, chapterId, offset: off);
  }

  Future<void> saveOffset(String chapterId, double offset) async {
    final ch = chapterById(chapterId);
    if (ch == null || ch.bookId == null) return;
    await AppPrefs.instance.writeEbookProgress(ch.bookId!, chapterId, offset: offset);
  }

  String? lastChapterId(String bookId) => AppPrefs.instance.readEbookProgress(bookId);

  double lastOffset(String bookId, String chapterId) {
    final p = AppPrefs.instance.readEbookReadingPos(bookId);
    if (p == null || p.chapterId != chapterId) return 0;
    return p.offset;
  }

  Note? resumeChapter(String bookId) {
    final id = lastChapterId(bookId);
    if (id != null) {
      final hit = chapterById(id);
      if (hit != null && hit.bookId == bookId && !hit.isTrashed) return hit;
    }
    final list = chaptersOf(bookId);
    return list.isEmpty ? null : list.first;
  }

  List<Note> searchInBook(String bookId, String query) {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return chaptersOf(bookId);
    return [
      for (final c in chaptersOf(bookId))
        if (cleanDisplayTitle(c.title).toLowerCase().contains(q) || c.content.toLowerCase().contains(q)) c,
    ];
  }

  /// Remove a book from the shelf (deletes chapter files). Notes are untouched.
  Future<int> removeBook(String bookId) async {
    final list = [for (final c in _chapters) if (c.bookId == bookId) c];
    for (final c in list) {
      _chapters.removeWhere((n) => n.id == c.id);
      await NoteHistorySafe.clear(c.id);
      await _blobs?.delete(NoteStore.keyFor(c.id));
    }
    await AppPrefs.instance.clearEbookProgress(bookId);
    return list.length;
  }
}

/// Avoid a hard import cycle if history is mid-init; ignore failures.
class NoteHistorySafe {
  static Future<void> clear(String id) async {
    try {
      await NoteHistory.instance.clear(NoteStore.keyFor(id));
    } catch (_) {}
  }
}
