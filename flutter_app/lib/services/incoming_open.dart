import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../models/note.dart';
import 'ebook_service.dart';
import 'image_store.dart';
import 'external_body.dart';
import 'import_service.dart';
import 'note_store.dart';

/// Result of handling an external open / share intent.
class IncomingResult {
  IncomingResult({required this.message, this.openNoteId, this.speak = false});
  final String message;
  final String? openNoteId;
  final bool speak;
}

/// Android VIEW / SEND bridge. No-op on other platforms.
class IncomingOpen {
  IncomingOpen._();
  static final IncomingOpen instance = IncomingOpen._();

  static const _methods = MethodChannel('jingjian/incoming');
  static const _events = EventChannel('jingjian/incoming/events');

  StreamSubscription? _sub;
  final _controller = StreamController<IncomingResult>.broadcast();

  Stream<IncomingResult> get results => _controller.stream;

  bool get supported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  Future<void> start() async {
    if (!supported) return;
    await _consumeOnce();
    _sub ??= _events.receiveBroadcastStream().listen((event) async {
      if (event is Map) {
        final r = await _handle(Map<String, dynamic>.from(event));
        if (r != null) _controller.add(r);
      }
    }, onError: (_) {});
  }

  Future<IncomingResult?> consumePending() async {
    if (!supported) return null;
    return _consumeOnce();
  }

  Future<IncomingResult?> _consumeOnce() async {
    try {
      final raw = await _methods.invokeMethod<dynamic>('consumeLaunch');
      if (raw is! Map) return null;
      return await _handle(Map<String, dynamic>.from(raw));
    } catch (_) {
      return null;
    }
  }

  Future<IncomingResult?> _handle(Map<String, dynamic> payload) async {
    final kind = payload['kind'] as String? ?? '';
    if (kind == 'text') {
      final text = (payload['text'] as String? ?? '').trim();
      if (text.isEmpty) return null;
      final note = await NoteStore.instance.create(
        content: text.contains('\n') || text.length > 80 ? text : '# 分享\n\n$text\n',
      );
      return IncomingResult(message: '已收入分享文字', openNoteId: note.id);
    }
    if (kind != 'uri') return null;
    final uri = payload['uri'] as String?;
    if (uri == null || uri.isEmpty) return null;
    final name = (payload['name'] as String?) ?? '未命名';
    final mime = (payload['mime'] as String?) ?? '';

    final looksLog = LogImportService.instance.isLogName(name) ||
        mime.toLowerCase().contains('log');
    if (looksLog) {
      try {
        final raw = await _methods.invokeMethod<dynamic>('stageUri', {'uri': uri, 'name': name});
        if (raw is! Map) return IncomingResult(message: '无法读取日志');
        final staged = Map<String, dynamic>.from(raw);
        final path = staged['path'] as String?;
        final fileName = (staged['name'] as String?) ?? name;
        final size = (staged['size'] as num?)?.toInt() ?? 0;
        if (path == null) return IncomingResult(message: '无法读取日志');
        if (size > kLogMaxBytes) {
          return IncomingResult(message: LogTooLargeException(size).toString());
        }
        final note = await LogImportService.instance.importFilePath(path, fileName);
        return IncomingResult(message: '已打开日志「${note.title}」', openNoteId: note.id);
      } catch (e) {
        return IncomingResult(message: e.toString().replaceFirst('Exception: ', '').replaceFirst('IllegalArgumentException: ', ''));
      }
    }

    Map<String, dynamic> file;
    try {
      final raw = await _methods.invokeMethod<dynamic>('readUri', {'uri': uri, 'name': name});
      if (raw is! Map) return IncomingResult(message: '无法读取文件');
      file = Map<String, dynamic>.from(raw);
    } catch (e) {
      return IncomingResult(message: '无法读取文件：${e.toString().replaceFirst('Exception: ', '')}');
    }

    final fileName = (file['name'] as String?) ?? name;
    final fileMime = (file['mime'] as String?) ?? mime;
    final b64 = file['data'] as String?;
    if (b64 == null) return IncomingResult(message: '文件内容为空');
    final bytes = Uint8List.fromList(base64Decode(b64));

    if (_isImage(fileName, fileMime)) {
      final img = await ImageStore.instance.saveBytes(bytes, fileName);
      final note = await NoteStore.instance.create(
        content: '# 分享的图片\n\n![](images/${img.id})\n',
      );
      return IncomingResult(message: '已收入分享图片', openNoteId: note.id);
    }

    if (_isEbook(fileName, fileMime)) {
      try {
        final book = EbookService.instance.parse(bytes, fileName);
        final notes = await EbookService.instance.importAsNotes(book);
        if (notes.isEmpty) return IncomingResult(message: '电子书没有可导入的章节');
        return IncomingResult(
          message: '已导入电子书「${book.title}」（${notes.length} 章）',
          openNoteId: notes.first.id,
        );
      } catch (e) {
        return IncomingResult(message: '电子书导入失败：${e.toString().replaceFirst('Exception: ', '')}');
      }
    }

    if (ImportService.instance.isNoteName(fileName) || _isTextMime(fileMime)) {
      final n = await ImportService.instance.importFile(fileName, bytes);
      if (n <= 0) return IncomingResult(message: '无法识别该文件');
      final stem = fileName.replaceAll(RegExp(r'\.(md|markdown|txt)$', caseSensitive: false), '');
      final notes = NoteStore.instance.notes;
      Note? hit;
      for (final x in notes) {
        if (x.title.contains(stem) || stem.contains(x.title)) {
          hit = x;
          break;
        }
      }
      hit ??= notes.isEmpty ? null : notes.first;
      return IncomingResult(message: '已导入 $fileName', openNoteId: hit?.id);
    }

    return IncomingResult(message: '暂不支持打开此类型的文件');
  }

  bool _isImage(String name, String mime) {
    final lower = name.toLowerCase();
    if (RegExp(r'\.(png|jpe?g|gif|webp|bmp)$').hasMatch(lower)) return true;
    return mime.startsWith('image/');
  }

  bool _isEbook(String name, String mime) {
    final lower = name.toLowerCase();
    // Open/share: only true ebooks go to the shelf. md/txt (and shared text)
    // always become notes — even though the import-ebook picker can still take TXT.
    const shelf = ['epub', 'mobi', 'azw', 'azw3', 'prc', 'fb2'];
    if (shelf.any((e) => lower.endsWith('.$e'))) return true;
    final m = mime.toLowerCase();
    return m.contains('epub') || m.contains('mobipocket') || m.contains('amazon.mobi') || m.contains('fictionbook');
  }

  bool _isTextMime(String mime) {
    final m = mime.toLowerCase();
    return m.startsWith('text/') || m.contains('markdown');
  }

  Future<void> dispose() async {
    await _sub?.cancel();
    _sub = null;
  }
}
