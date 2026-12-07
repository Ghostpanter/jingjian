import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jingjian/models/note.dart';
import 'package:jingjian/screens/home_shell.dart';
import 'package:jingjian/services/app_prefs.dart';
import 'package:jingjian/services/external_body.dart';
import 'package:jingjian/services/image_store.dart';
import 'package:jingjian/services/note_file.dart';
import 'package:jingjian/services/note_history.dart';
import 'package:jingjian/services/note_store.dart';
import 'package:jingjian/theme/app_theme.dart';
import 'package:jingjian/widgets/large_text_editor.dart';
import 'package:jingjian/widgets/log_text.dart';
import 'package:shared_preferences/shared_preferences.dart';

String _longLine(int cols) => 'ERROR ${'x' * cols} TAIL-MARK';

void main() {
  late Directory root;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await AppPrefs.instance.init();
    root = await Directory.systemTemp.createTemp('jjhs');
    await ImageStore.instance.init(root: root.path);
    await NoteHistory.instance.init(root: root.path);
    await NoteStore.instance.init(root: root.path);
    for (final n in List.of(NoteStore.instance.rawAll)) {
      await NoteStore.instance.purge(n.id);
    }
  });

  tearDown(() async {
    try {
      await root.delete(recursive: true);
    } catch (_) {}
  });

  test('displayCols counts CJK as wide; ExternalBodyDoc.maxLineCols is exact across chunks', () async {
    expect(displayCols('abc'), 3);
    expect(displayCols('日志ab'), 6);
    final f = File('${root.path}/cols.log');
    final b = StringBuffer();
    for (var i = 0; i < 3000; i++) {
      b.writeln('short $i');
    }
    b.writeln('宽' * 40000); // 80000 cols, spans several 64KB read chunks
    b.writeln('tail');
    await f.writeAsString(b.toString());
    final doc = await ExternalBodyDoc.open(f.path);
    expect(doc.maxLineCols, kLogMaxCols); // capped, not truncated to viewport
    final g = File('${root.path}/cols2.log');
    await g.writeAsString('a\n${'日' * 100}x\nb');
    final d2 = await ExternalBodyDoc.open(g.path);
    expect(d2.maxLineCols, 201);
    d2.setLine(0, 'z' * 500);
    expect(d2.maxLineCols, 500);
  });

  test('width and reveal helpers', () {
    final cw = logCharWidth();
    expect(logContentWidth(0, 300), 300);
    expect(logContentWidth(1000, 300), greaterThan(1000 * cw));
    expect(logContentWidth(kLogMaxCols * 2, 300), logContentWidth(kLogMaxCols, 300));
    expect(logRevealX(col: 2, len: 3, offset: 0, viewport: 400, maxExtent: 5000), isNull);
    final x = logRevealX(col: 900, len: 5, offset: 0, viewport: 400, maxExtent: 100000)!;
    expect(x, greaterThan(900 * cw - 400));
    expect(logRevealX(col: 900, len: 5, offset: x, viewport: 400, maxExtent: 100000), isNull);
  });

  test('noWrap survives JSON and the sync file format; logs import with noWrap', () async {
    final n = Note(id: 'a', content: 'x', createdAt: 1, updatedAt: 1, format: NoteFormat.txt, noWrap: true);
    expect(Note.fromJson(n.toJson()).noWrap, isTrue);
    expect(parseNoteFile(serializeNote(n), 'a').noWrap, isTrue);
    expect(Note.fromJson(Note(id: 'b', content: '', createdAt: 1, updatedAt: 1).toJson()).noWrap, isFalse);
    final log = await LogImportService.instance
        .importBytes(Uint8List.fromList(utf8.encode('a\nb')), 'x.log');
    expect(log.noWrap, isTrue);
  });

  testWidgets('external log: long line is not truncated; drag sideways; lazily built', (t) async {
    final f = File('${root.path}/big.log');
    final sb = StringBuffer();
    for (var i = 0; i < 20000; i++) {
      sb.writeln(i == 5 ? _longLine(1500) : 'line $i INFO ok');
    }
    await t.runAsync(() async => f.writeAsString(sb.toString()));
    final doc = await t.runAsync(() => ExternalBodyDoc.open(f.path)) as ExternalBodyDoc;

    t.view.physicalSize = const Size(400, 600);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final key = GlobalKey<LargeTextEditorState>();
    await t.pumpWidget(MaterialApp(home: Scaffold(body: LargeTextEditor(key: key, doc: doc))));
    await t.pump();

    final st = key.currentState!;
    // Wider than the screen, and nothing wraps or is cut with "…".
    expect(st.horizontalController.position.maxScrollExtent, greaterThan(1500 * 4));
    for (final w in t.widgetList<Text>(find.byType(Text))) {
      expect(w.softWrap, isFalse);
      expect(w.overflow, TextOverflow.clip);
    }
    // Only visible rows exist (virtual list), not 20000.
    expect(find.byType(Text).evaluate().length, lessThan(60));

    // Finger drag left/right reveals the right side.
    expect(st.horizontalController.offset, 0);
    await t.dragFrom(const Offset(300, 300), const Offset(-250, 0));
    await t.pump();
    expect(st.horizontalController.offset, greaterThan(100));
    // ...and vertical scrolling still works.
    await t.dragFrom(const Offset(200, 400), const Offset(0, -300));
    await t.pump();
    expect(st.verticalController.offset, greaterThan(100));
  });

  testWidgets('find jump scrolls to the match column and highlights it', (t) async {
    final f = File('${root.path}/find.log');
    final lines = List.generate(200, (i) => i == 3 ? _longLine(1200) : 'row $i');
    await t.runAsync(() async => f.writeAsString(lines.join('\n')));
    final doc = await t.runAsync(() => ExternalBodyDoc.open(f.path)) as ExternalBodyDoc;
    t.view.physicalSize = const Size(400, 600);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final key = GlobalKey<LargeTextEditorState>();
    final jump = ValueNotifier<LogJump?>(null);
    LogJump? hi;
    await t.pumpWidget(StatefulBuilder(builder: (c, set) {
      return MaterialApp(
        home: Scaffold(
          body: LargeTextEditor(key: key, doc: doc, jumpTo: jump, highlight: hi),
        ),
      );
    }));
    await t.pump();
    final hit = doc.lineAt(3).indexOf('TAIL-MARK');
    expect(hit, greaterThan(1000));
    jump.value = LogJump(3, col: hit, len: 9);
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    expect(key.currentState!.horizontalController.offset, greaterThan(1000 * 4));
  });

  testWidgets('NoWrapTextView (inline log read mode) scrolls both ways, no ellipsis', (t) async {
    final text = List.generate(300, (i) => i == 2 ? _longLine(900) : 'row $i').join('\n');
    t.view.physicalSize = const Size(400, 600);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final v = ScrollController();
    await t.pumpWidget(MaterialApp(home: Scaffold(body: NoWrapTextView(text: text, controller: v))));
    await t.pump();
    final h = t.state<ScrollableState>(find.byType(Scrollable).first);
    expect(h.position.axis, Axis.horizontal);
    expect(h.position.maxScrollExtent, greaterThan(900 * 4));
    await t.dragFrom(const Offset(300, 300), const Offset(-200, 0));
    await t.pump();
    expect(h.position.pixels, greaterThan(100));
    await t.dragFrom(const Offset(200, 400), const Offset(0, -300));
    await t.pump();
    expect(v.offset, greaterThan(100));
    for (final w in t.widgetList<Text>(find.byType(Text))) {
      expect(w.softWrap, isFalse);
    }
    expect(find.byType(Text).evaluate().length, lessThan(60));
  });

  Future<void> openNote(WidgetTester t, String id) async {
    t.view.physicalSize = const Size(1280, 800);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await ThemeController.instance.init();
    await t.pumpWidget(const MaterialApp(home: HomeShell()));
    await t.pump(const Duration(milliseconds: 500));
    await t.pump(const Duration(milliseconds: 500));
  }

  testWidgets('inline no-wrap log note edits in a horizontally scrollable field; normal notes still wrap', (t) async {
    await t.runAsync(() async {
      await NoteStore.instance
          .create(content: 'wrapme 普通文章 ${'word ' * 80}', format: NoteFormat.markdown);
      final log = await LogImportService.instance.importBytes(
        Uint8List.fromList(utf8.encode('${_longLine(1800)}\nsecond line')),
        'app.log',
      );
      expect(log.noWrap, isTrue);
    });
    await openNote(t, '');
    // Notes are listed newest first: the log is on top. Open it.
    await t.tap(find.text('app').first);
    await t.pump(const Duration(milliseconds: 500));
    final field = find.byWidgetPredicate((w) => w is TextField && (w.controller?.text.contains('TAIL-MARK') ?? false));
    expect(field, findsOneWidget);
    // The text field sits inside a horizontal scroll view wider than the screen.
    final hs = find.ancestor(of: field, matching: find.byType(SingleChildScrollView));
    expect(hs, findsOneWidget);
    final sv = t.widget<SingleChildScrollView>(hs);
    expect(sv.scrollDirection, Axis.horizontal);
    final box = t.getSize(find.descendant(of: hs, matching: find.byType(SizedBox)).first);
    expect(box.width, greaterThan(1800 * 4));

    // A find hit / caret far to the right scrolls into view horizontally.
    final ctl = t.widget<TextField>(field).controller!;
    final at = ctl.text.indexOf('TAIL-MARK');
    ctl.selection = TextSelection(baseOffset: at, extentOffset: at + 9);
    await t.pump();
    await t.pump(const Duration(milliseconds: 100));
    final hState = t.state<ScrollableState>(find.descendant(of: hs, matching: find.byType(Scrollable)).first);
    expect(hState.position.axis, Axis.horizontal);
    expect(hState.position.pixels, greaterThan(1000 * 4));

    // A normal note keeps soft wrapping: no horizontal scroll view around its field.
    await t.tap(find.textContaining('wrapme').first);
    await t.pump(const Duration(milliseconds: 500));
    final normal = find.byWidgetPredicate((w) => w is TextField && (w.controller?.text.startsWith('wrapme') ?? false));
    expect(normal, findsOneWidget);
    final wrapAncestors = find.ancestor(of: normal, matching: find.byWidgetPredicate(
        (w) => w is SingleChildScrollView && w.scrollDirection == Axis.horizontal));
    expect(wrapAncestors, findsNothing);
  });
}
