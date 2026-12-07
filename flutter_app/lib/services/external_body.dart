import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:fast_gbk/fast_gbk.dart';
import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import '../models/note.dart';
import 'ebook_service.dart';
import 'note_store.dart';

/// Hard cap for opening / importing a .log (and any external-body article).
const int kLogMaxBytes = 100 * 1024 * 1024;

/// Below this, the body is stored inline in the note JSON like a normal TXT.
const int kLogInlineMaxBytes = 768 * 1024;

enum LogEncoding { utf8, gbk }

String logEncodingLabel(LogEncoding e) => e == LogEncoding.gbk ? 'GBK' : 'UTF-8';

/// Detect UTF-8 vs GBK from a sample (BOM wins).
LogEncoding detectLogEncoding(Uint8List sample) {
  if (sample.length >= 3 && sample[0] == 0xef && sample[1] == 0xbb && sample[2] == 0xbf) {
    return LogEncoding.utf8;
  }
  if (sample.length >= 2 &&
      ((sample[0] == 0xff && sample[1] == 0xfe) || (sample[0] == 0xfe && sample[1] == 0xff))) {
    return LogEncoding.utf8; // will be transcoded via decodeBytes path
  }
  final text = utf8.decode(sample, allowMalformed: true);
  final bad = '\uFFFD'.allMatches(text).length;
  if (bad == 0) return LogEncoding.utf8;
  if (bad <= 4 || bad * 1000 < text.length) return LogEncoding.utf8;
  try {
    final g = const GbkCodec(allowMalformed: true).decode(sample);
    final gBad = '\uFFFD'.allMatches(g).length;
    if (gBad < bad) return LogEncoding.gbk;
  } catch (_) {}
  return LogEncoding.utf8;
}

String decodeLogBytes(Uint8List bytes, LogEncoding enc) {
  if (enc == LogEncoding.gbk) {
    return const GbkCodec(allowMalformed: true).decode(bytes);
  }
  return EbookService.instance.decodeBytes(bytes);
}

class LogTooLargeException implements Exception {
  LogTooLargeException(this.size);
  final int size;
  @override
  String toString() =>
      '日志文件过大（${_fmt(size)}），上限 ${ _fmt(kLogMaxBytes)}。请拆分后再打开。';
}

String _fmt(int n) {
  if (n >= 1024 * 1024) return '${(n / (1024 * 1024)).toStringAsFixed(1)} MB';
  if (n >= 1024) return '${(n / 1024).toStringAsFixed(1)} KB';
  return '$n B';
}

/// Random-access UTF-8 body on disk. Lines are indexed by byte offset so the
/// editor never holds the whole file in a [String] / [TextEditingController].
class ExternalBodyDoc {
  ExternalBodyDoc._(this.path, this.byteLength);

  final String path;
  int byteLength;
  Uint32List _starts = Uint32List(0);
  final Map<int, String> _dirty = {};
  bool _indexed = false;

  int get lineCount {
    _ensureIndex();
    return _starts.length;
  }

  static Future<ExternalBodyDoc> open(String path) async {
    final f = File(path);
    if (!await f.exists()) throw StateError('正文文件不存在');
    final len = await f.length();
    return ExternalBodyDoc._(path, len);
  }

  void _ensureIndex() {
    if (_indexed) return;
    final raf = File(path).openSync(mode: FileMode.read);
    try {
      final starts = <int>[0];
      final buf = Uint8List(64 * 1024);
      var pos = 0;
      while (true) {
        final n = raf.readIntoSync(buf);
        if (n <= 0) break;
        for (var i = 0; i < n; i++) {
          if (buf[i] == 0x0a) starts.add(pos + i + 1);
        }
        pos += n;
      }
      // Trailing newline leaves a final empty start at EOF — keep it so the
      // last empty line is addressable when the file ends with \n.
      if (starts.last != pos && pos > 0) {
        // last line has no trailing \n; starts already has its beginning
      } else if (pos == 0) {
        starts
          ..clear()
          ..add(0);
      }
      // Drop the phantom start past EOF when file ends with \n
      if (starts.isNotEmpty && starts.last >= pos && pos > 0) {
        // keep: empty last line
      }
      _starts = Uint32List.fromList(starts);
      byteLength = pos;
      _indexed = true;
    } finally {
      raf.closeSync();
    }
  }

  String lineAt(int index) {
    if (_dirty.containsKey(index)) return _dirty[index]!;
    _ensureIndex();
    if (index < 0 || index >= _starts.length) return '';
    final start = _starts[index];
    final end = index + 1 < _starts.length ? _starts[index + 1] : byteLength;
    if (end < start) return '';
    final raf = File(path).openSync(mode: FileMode.read);
    try {
      raf.setPositionSync(start);
      final n = end - start;
      final buf = Uint8List(n);
      var got = 0;
      while (got < n) {
        final r = raf.readIntoSync(buf, got);
        if (r <= 0) break;
        got += r;
      }
      var s = utf8.decode(buf.sublist(0, got), allowMalformed: true);
      if (s.endsWith('\n')) s = s.substring(0, s.length - 1);
      if (s.endsWith('\r')) s = s.substring(0, s.length - 1);
      return s;
    } finally {
      raf.closeSync();
    }
  }

  void setLine(int index, String text) {
    _ensureIndex();
    if (index < 0 || index >= _starts.length) return;
    _dirty[index] = text.replaceAll('\n', ' ').replaceAll('\r', '');
  }

  bool get isDirty => _dirty.isNotEmpty;

  /// Rewrite the whole file from current lines (including dirty). O(size).
  Future<void> flush() async {
    if (_dirty.isEmpty) return;
    _ensureIndex();
    final tmp = File('${path}.${DateTime.now().microsecondsSinceEpoch}.tmp');
    final sink = tmp.openWrite();
    try {
      final count = _starts.length;
      for (var i = 0; i < count; i++) {
        sink.write(lineAt(i));
        sink.writeln();
      }
      await sink.flush();
    } finally {
      await sink.close();
    }
    await tmp.rename(path);
    _dirty.clear();
    _indexed = false;
    byteLength = await File(path).length();
  }

  /// Stream-scan for [query]; returns line indices (capped).
  List<int> findLineIndices(String query, {bool caseSensitive = false, int limit = 5000}) {
    if (query.isEmpty) return const [];
    _ensureIndex();
    final q = caseSensitive ? query : query.toLowerCase();
    final out = <int>[];
    for (var i = 0; i < _starts.length; i++) {
      final line = lineAt(i);
      final hay = caseSensitive ? line : line.toLowerCase();
      if (hay.contains(q)) {
        out.add(i);
        if (out.length >= limit) break;
      }
    }
    return out;
  }

  Future<int> replaceAll(String query, String replacement, {bool caseSensitive = false}) async {
    if (query.isEmpty) return 0;
    _ensureIndex();
    var n = 0;
    for (var i = 0; i < _starts.length; i++) {
      final line = lineAt(i);
      final next = caseSensitive
          ? line.replaceAll(query, replacement)
          : line.replaceAll(RegExp(RegExp.escape(query), caseSensitive: false), replacement);
      if (next == line) continue;
      final matches = caseSensitive
          ? RegExp(RegExp.escape(query)).allMatches(line).length
          : RegExp(RegExp.escape(query), caseSensitive: false).allMatches(line).length;
      n += matches;
      setLine(i, next);
    }
    await flush();
    return n;
  }

  /// Preview string for the note list (first non-empty lines, capped).
  String preview({int maxChars = 4000}) {
    _ensureIndex();
    final buf = StringBuffer();
    for (var i = 0; i < _starts.length && buf.length < maxChars; i++) {
      final line = lineAt(i);
      if (line.trim().isEmpty && buf.isEmpty) continue;
      if (buf.isNotEmpty) buf.write('\n');
      buf.write(line);
    }
    var s = buf.toString();
    if (s.length > maxChars) s = s.substring(0, maxChars);
    return s;
  }
}

/// Import / open a .log as an article note.
class LogImportService {
  LogImportService._();
  static final LogImportService instance = LogImportService._();
  static const _uuid = Uuid();

  bool isLogName(String name) => RegExp(r'\.log$', caseSensitive: false).hasMatch(name);

  /// Stage bytes or a path into a note. [bytes] must already be ≤ [kLogMaxBytes].
  Future<Note> importBytes(
    Uint8List bytes,
    String fileName, {
    LogEncoding? encoding,
    String? folder,
  }) async {
    if (bytes.length > kLogMaxBytes) throw LogTooLargeException(bytes.length);
    final enc = encoding ?? detectLogEncoding(bytes.sublist(0, math.min(bytes.length, 64 * 1024)));
    final text = decodeLogBytes(bytes, enc);
    return _commitText(text, fileName, folder: folder, rawBytes: bytes.length);
  }

  /// Stream a file path into a note without holding the whole decoded string
  /// when the file is large.
  Future<Note> importFilePath(
    String filePath,
    String fileName, {
    LogEncoding? encoding,
    String? folder,
  }) async {
    final f = File(filePath);
    final size = await f.length();
    if (size > kLogMaxBytes) throw LogTooLargeException(size);
    if (kIsWeb) {
      throw StateError('网页版暂不支持打开超过 ${_fmt(kLogInlineMaxBytes)} 的日志，请用安卓或桌面版');
    }
    final sampleLen = math.min(size, 64 * 1024);
    final raf = await f.open();
    late Uint8List sample;
    try {
      sample = Uint8List(sampleLen);
      await raf.readInto(sample);
    } finally {
      await raf.close();
    }
    final enc = encoding ?? detectLogEncoding(sample);

    if (size <= kLogInlineMaxBytes) {
      final bytes = await f.readAsBytes();
      return importBytes(bytes, fileName, encoding: enc, folder: folder);
    }

    final store = NoteStore.instance;
    final blobs = store.blobs;
    if (blobs == null || blobs.localPath == null) {
      throw StateError('当前平台无法保存大日志正文');
    }

    final id = _uuid.v4();
    final bodyKey = NoteStore.bodyKeyFor(id);
    final dest = blobs.pathFor(bodyKey, create: true)!;
    await _transcodeToUtf8File(f, File(dest), enc);

    final doc = await ExternalBodyDoc.open(dest);
    final preview = doc.preview();
    final titleLine = preview.split('\n').firstWhere((l) => l.trim().isNotEmpty, orElse: () => fileName);
    final content = preview.isEmpty ? fileName : (preview.startsWith(titleLine) ? preview : '$titleLine\n$preview');
    final now = DateTime.now().millisecondsSinceEpoch;
    final note = Note(
      id: id,
      content: content.length > 8000 ? content.substring(0, 8000) : content,
      createdAt: now,
      updatedAt: now,
      format: NoteFormat.txt,
      folder: folder,
      externalBody: true,
    );
    await store.insert(note);
    return note;
  }

  Future<Note> _commitText(String text, String fileName, {String? folder, required int rawBytes}) async {
    final store = NoteStore.instance;
    final now = DateTime.now().millisecondsSinceEpoch;
    if (rawBytes <= kLogInlineMaxBytes && utf8.encode(text).length <= kLogInlineMaxBytes) {
      final note = Note(
        id: _uuid.v4(),
        content: text.isEmpty ? fileName : text,
        createdAt: now,
        updatedAt: now,
        format: NoteFormat.txt,
        folder: folder,
      );
      await store.insert(note);
      return note;
    }
    if (kIsWeb) {
      throw StateError('网页版暂不支持打开超过 ${_fmt(kLogInlineMaxBytes)} 的日志，请用安卓或桌面版');
    }
    final blobs = store.blobs;
    if (blobs == null || blobs.localPath == null) {
      throw StateError('当前平台无法保存大日志正文');
    }
    final id = _uuid.v4();
    final bodyKey = NoteStore.bodyKeyFor(id);
    final dest = File(blobs.pathFor(bodyKey, create: true)!);
    await dest.writeAsString(text, encoding: utf8, flush: true);
    final doc = await ExternalBodyDoc.open(dest.path);
    final preview = doc.preview();
    final note = Note(
      id: id,
      content: preview.isEmpty ? fileName : (preview.length > 8000 ? preview.substring(0, 8000) : preview),
      createdAt: now,
      updatedAt: now,
      format: NoteFormat.txt,
      folder: folder,
      externalBody: true,
    );
    await store.insert(note);
    return note;
  }

  Future<void> _transcodeToUtf8File(File src, File dest, LogEncoding enc) async {
    if (enc == LogEncoding.utf8) {
      // Strip UTF-8 BOM if present; copy in chunks without decoding whole file.
      final raf = await src.open();
      final out = dest.openWrite();
      try {
        final bom = Uint8List(3);
        final n = await raf.readInto(bom);
        var skip = 0;
        if (n >= 3 && bom[0] == 0xef && bom[1] == 0xbb && bom[2] == 0xbf) {
          skip = 3;
        } else if (n > 0) {
          out.add(bom.sublist(0, n));
        }
        if (skip == 3 && n > 3) out.add(bom.sublist(3, n));
        final buf = Uint8List(64 * 1024);
        while (true) {
          final r = await raf.readInto(buf);
          if (r <= 0) break;
          out.add(buf.sublist(0, r));
        }
      } finally {
        await out.close();
        await raf.close();
      }
      return;
    }
    // GBK: decode in chunks carefully is hard; read as bytes then decode.
    // For files up to 100MB this peaks at ~100MB + decoded string — borderline.
    // Stream by reading binary and decoding with GbkCodec via converter.
    final input = src.openRead();
    final sink = dest.openWrite();
    try {
      final decoder = const GbkCodec(allowMalformed: true).decoder;
      await for (final chunk in input.transform(decoder)) {
        sink.write(chunk);
      }
    } finally {
      await sink.close();
    }
  }

  Future<ExternalBodyDoc?> openDocFor(Note note) async {
    if (!note.externalBody) return null;
    final blobs = NoteStore.instance.blobs;
    final path = blobs?.pathFor(NoteStore.bodyKeyFor(note.id));
    if (path == null || !File(path).existsSync()) return null;
    return ExternalBodyDoc.open(path);
  }
}
