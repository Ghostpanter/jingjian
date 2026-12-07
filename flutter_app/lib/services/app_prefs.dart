import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/blog_config.dart';
import '../models/sync_config.dart';

class AppPrefs {
  AppPrefs._();
  static final AppPrefs instance = AppPrefs._();

  SharedPreferences? _prefs;
  static const _syncKey = 'jingjian.sync.v1';
  static const _tombKey = 'jingjian.sync.tombstones.v1';
  static const _blogKey = 'jingjian.blog.v1';
  static const _publishedKey = 'jingjian.blog.published.v1';
  static const _extraFoldersKey = 'jingjian.folders.extra.v1';
  static const _ebookProgressKey = 'jingjian.ebook.progress.v1';
  static const _ebookExpandedKey = 'jingjian.ebook.toc.expanded.v1';

  Future<void> init() async {
    _prefs ??= await SharedPreferences.getInstance();
  }

  SyncConfig readSyncConfig() {
    final raw = _prefs?.getString(_syncKey);
    if (raw == null) return SyncConfig();
    try {
      return SyncConfig.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {
      return SyncConfig();
    }
  }

  Future<void> writeSyncConfig(SyncConfig config) async {
    await _prefs?.setString(_syncKey, jsonEncode(config.toJson()));
  }

  Map<String, int> readTombstones() {
    final raw = _prefs?.getString(_tombKey);
    if (raw == null) return {};
    try {
      final map = jsonDecode(raw) as Map<String, dynamic>;
      return map.map((k, v) => MapEntry(k, (v as num).toInt()));
    } catch (_) {
      return {};
    }
  }

  Future<void> writeTombstones(Map<String, int> tombstones) async {
    await _prefs?.setString(_tombKey, jsonEncode(tombstones));
  }

  BlogConfig readBlogConfig() {
    final raw = _prefs?.getString(_blogKey);
    if (raw == null) return BlogConfig();
    try {
      return BlogConfig.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {
      return BlogConfig();
    }
  }

  Future<void> writeBlogConfig(BlogConfig config) async {
    await _prefs?.setString(_blogKey, jsonEncode(config.toJson()));
  }

  Map<String, String> readPublished() {
    final raw = _prefs?.getString(_publishedKey);
    if (raw == null) return {};
    try {
      final map = jsonDecode(raw) as Map<String, dynamic>;
      return map.map((k, v) => MapEntry(k, v.toString()));
    } catch (_) {
      return {};
    }
  }

  Future<void> rememberPublished(String noteId, String path) async {
    final map = readPublished();
    map[noteId] = path;
    await _prefs?.setString(_publishedKey, jsonEncode(map));
  }

  List<String> readExtraFolders() {
    final raw = _prefs?.getString(_extraFoldersKey);
    if (raw == null) return [];
    try {
      return (jsonDecode(raw) as List).map((e) => e.toString()).toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> writeExtraFolders(List<String> folders) async {
    await _prefs?.setString(_extraFoldersKey, jsonEncode(folders));
  }

  /// bookId → {chapterId, offset}. Old installs may store a bare chapterId string.
  Map<String, EbookReadingPos> _readEbookProgressMap() {
    final raw = _prefs?.getString(_ebookProgressKey);
    if (raw == null) return {};
    try {
      final map = jsonDecode(raw) as Map<String, dynamic>;
      final out = <String, EbookReadingPos>{};
      map.forEach((k, v) {
        if (v is String) {
          out[k] = EbookReadingPos(chapterId: v, offset: 0);
        } else if (v is Map) {
          final id = v['chapterId']?.toString() ?? '';
          if (id.isEmpty) return;
          final off = (v['offset'] as num?)?.toDouble() ?? 0;
          out[k] = EbookReadingPos(chapterId: id, offset: off);
        }
      });
      return out;
    } catch (_) {
      return {};
    }
  }

  String? readEbookProgress(String bookId) => _readEbookProgressMap()[bookId]?.chapterId;

  EbookReadingPos? readEbookReadingPos(String bookId) => _readEbookProgressMap()[bookId];

  Future<void> writeEbookProgress(String bookId, String chapterId, {double offset = 0}) async {
    final map = {
      for (final e in _readEbookProgressMap().entries)
        e.key: {'chapterId': e.value.chapterId, 'offset': e.value.offset},
    };
    map[bookId] = {'chapterId': chapterId, 'offset': offset < 0 ? 0 : offset};
    await _prefs?.setString(_ebookProgressKey, jsonEncode(map));
  }

  Set<String> readExpandedBooks() {
    final raw = _prefs?.getString(_ebookExpandedKey);
    if (raw == null) return {};
    try {
      return (jsonDecode(raw) as List).map((e) => e.toString()).toSet();
    } catch (_) {
      return {};
    }
  }

  Future<void> writeExpandedBooks(Set<String> ids) async {
    await _prefs?.setString(_ebookExpandedKey, jsonEncode(ids.toList()));
  }

  Future<void> clearEbookProgress(String bookId) async {
    final map = {
      for (final e in _readEbookProgressMap().entries)
        if (e.key != bookId) e.key: {'chapterId': e.value.chapterId, 'offset': e.value.offset},
    };
    await _prefs?.setString(_ebookProgressKey, jsonEncode(map));
  }
}

class EbookReadingPos {
  const EbookReadingPos({required this.chapterId, required this.offset});
  final String chapterId;
  final double offset;
}
