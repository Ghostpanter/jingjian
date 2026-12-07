import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:fast_gbk/fast_gbk.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jingjian/models/note.dart';
import 'package:jingjian/services/app_prefs.dart';
import 'package:jingjian/services/ebook_store.dart';
import 'package:jingjian/services/external_body.dart';
import 'package:jingjian/services/image_store.dart';
import 'package:jingjian/services/note_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late Directory root;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await AppPrefs.instance.init();
    root = await Directory.systemTemp.createTemp('jjlog');
    await ImageStore.instance.init(root: root.path);
    await NoteStore.instance.init(root: root.path);
    for (final n in List.of(NoteStore.instance.rawAll)) {
      await NoteStore.instance.purge(n.id);
    }
    await EbookStore.instance.attach(NoteStore.instance);
  });

  tearDown(() async {
    try {
      await root.delete(recursive: true);
    } catch (_) {}
  });

  test('reject over 100MB', () async {
    expect(
      () => LogImportService.instance.importBytes(
        Uint8List(kLogMaxBytes + 1),
        'big.log',
      ),
      throwsA(isA<LogTooLargeException>()),
    );
    final huge = File('${root.path}/huge.log');
    final raf = await huge.open(mode: FileMode.write);
    await raf.truncate(kLogMaxBytes + 1);
    await raf.close();
    expect(await huge.length(), kLogMaxBytes + 1);
    await expectLater(
      LogImportService.instance.importFilePath(huge.path, 'huge.log'),
      throwsA(isA<LogTooLargeException>()),
    );
  });

  test('boundary 100MB path is accepted (sparse) and stays external', () async {
    final f = File('${root.path}/ok.log');
    final raf = await f.open(mode: FileMode.write);
    await raf.writeString('line-0 header\n');
    await raf.truncate(kLogMaxBytes);
    await raf.setPosition(kLogMaxBytes - 9);
    await raf.writeString('line-end\n');
    await raf.close();
    expect(await f.length(), kLogMaxBytes);
    final note = await LogImportService.instance.importFilePath(f.path, 'ok.log');
    expect(note.externalBody, isTrue);
    expect(note.format.toString(), contains('txt'));
    expect(note.isEbook, isFalse);
    expect(NoteStore.instance.notes.any((n) => n.id == note.id), isTrue);
    final doc = await LogImportService.instance.openDocFor(note);
    expect(doc, isNotNull);
    expect(doc!.byteLength, lessThanOrEqualTo(kLogMaxBytes));
    // Must not have stuffed the whole body into note JSON.
    final jsonPath = NoteStore.instance.blobs!.pathFor(NoteStore.keyFor(note.id))!;
    expect(File(jsonPath).lengthSync(), lessThan(64 * 1024));
  });

  test('small log becomes normal inline article with find-able content', () async {
    final text = List.generate(20, (i) => '日志行 $i ERROR ok').join('\n');
    final note = await LogImportService.instance.importBytes(Uint8List.fromList(utf8.encode(text)), 'small.log');
    expect(note.externalBody, isFalse);
    expect(note.content.contains('ERROR'), isTrue);
    expect(note.title, 'small');
    expect(note.content.contains(text.split('\n').first), isTrue);
  });

  test('GBK log is detected and decoded', () async {
    final raw = '系统启动\n错误码=42\n完成';
    final bytes = Uint8List.fromList(gbk.encode(raw));
    expect(detectLogEncoding(bytes), LogEncoding.gbk);
    final note = await LogImportService.instance.importBytes(bytes, 'gbk.log', encoding: LogEncoding.gbk);
    expect(note.content.contains('系统启动'), isTrue);
    expect(note.content.contains('错误码=42'), isTrue);
  });

  test('UTF-8 preferred when valid', () {
    final bytes = Uint8List.fromList(utf8.encode('你好 UTF-8\nline2'));
    expect(detectLogEncoding(bytes), LogEncoding.utf8);
  });

  test('ExternalBodyDoc: edit + find without loading whole file as one String', () async {
    final f = File('${root.path}/edit.log');
    final lines = List.generate(5000, (i) => 'row-$i-${i == 2500 ? "NEEDLE" : "x"}');
    await f.writeAsString(lines.join('\n'), flush: true);
    final doc = await ExternalBodyDoc.open(f.path);
    expect(doc.lineCount, greaterThan(4990));
    expect(doc.lineAt(0), 'row-0-x');
    final hits = doc.findLineIndices('NEEDLE');
    expect(hits, isNotEmpty);
    expect(doc.lineAt(hits.first).contains('NEEDLE'), isTrue);
    doc.setLine(hits.first, 'row-2500-FIXED');
    await doc.flush();
    final again = await ExternalBodyDoc.open(f.path);
    expect(again.findLineIndices('FIXED'), isNotEmpty);
    expect(again.findLineIndices('NEEDLE'), isEmpty);
  });

  test('logs are articles, not ebooks; external ones skipped by sync filter shape', () async {
    final note = await LogImportService.instance.importBytes(
      Uint8List.fromList(utf8.encode('a\nb\n')),
      'a.log',
    );
    expect(note.isEbook, isFalse);
    expect(NoteStore.instance.allNotes.any((n) => n.id == note.id), isTrue);
  });
  test('bodyKeyFor ends with .body and never equals json key', () {
    const id = '45ce55e0-00bf-43e7-b956-d738c22c4f54';
    expect(NoteStore.bodyKeyFor(id), '$id.body');
    expect(NoteStore.bodyKeyFor(id), isNot(NoteStore.keyFor(id)));
    expect(NoteStore.keyFor(id), '$id.json');
  });

  test('title uses file name; body file is log text not note JSON', () async {
    final f = File('${root.path}/app-server.log');
    final buf = StringBuffer();
    for (var i = 0; i < 100; i++) {
      buf.writeln('2026-11-24 16:00:48.$i [http] INFO deer test $i');
    }
    buf.write('a' * (900 * 1024));
    buf.writeln();
    buf.writeln('END');
    await f.writeAsString(buf.toString());
    expect(await f.length(), greaterThan(kLogInlineMaxBytes));

    final note = await LogImportService.instance.importFilePath(f.path, 'app-server.log');
    expect(note.externalBody, isTrue);
    expect(note.title, 'app-server');
    expect(note.content.startsWith('app-server'), isTrue);
    expect(looksLikeNoteJson(note.content), isFalse);

    final bodyPath = NoteStore.instance.blobs!.pathFor(NoteStore.bodyKeyFor(note.id))!;
    final jsonPath = NoteStore.instance.blobs!.pathFor(NoteStore.keyFor(note.id))!;
    expect(bodyPath.endsWith('.body'), isTrue);
    expect(jsonPath.endsWith('.json'), isTrue);
    expect(bodyPath, isNot(jsonPath));

    final raf = await File(bodyPath).open();
    final head = Uint8List(80);
    final nread = await raf.readInto(head);
    await raf.close();
    final sample = utf8.decode(head.sublist(0, nread));
    expect(sample.startsWith('2026-11-24'), isTrue);
    expect(looksLikeNoteJson(sample), isFalse);

    final doc = await LogImportService.instance.openDocFor(note);
    expect(doc, isNotNull);
    expect(doc!.lineAt(0).startsWith('2026-11-24'), isTrue);
    expect(doc.lineCount, greaterThan(50));
  });

  test('repair demotes notes with missing body (vc193)', () async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final note = Note(
      id: 'repair-me',
      content: 'app.log\n\n2026-11-24 16:00:48 INFO only-preview',
      createdAt: now,
      updatedAt: now,
      format: NoteFormat.txt,
      externalBody: true,
    );
    await NoteStore.instance.insert(note);
    final n = await LogImportService.instance.repairBrokenExternalBodies();
    expect(n, greaterThanOrEqualTo(1));
    final fixed = NoteStore.instance.byId('repair-me')!;
    expect(fixed.externalBody, isFalse);
    expect(fixed.content.contains('only-preview'), isTrue);
  });

  test('small log title is file name not first log line', () async {
    final text = '2026-11-24 16:00:48.457 [http] INFO deer test1: 1\nsecond';
    final note = await LogImportService.instance.importBytes(
      Uint8List.fromList(utf8.encode(text)),
      'OutQuery.log',
    );
    expect(note.externalBody, isFalse);
    expect(note.title, 'OutQuery');
    expect(note.content.contains('deer test1'), isTrue);
  });
}
