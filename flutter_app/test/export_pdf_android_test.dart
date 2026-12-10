import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jingjian/screens/editor_screen.dart';
import 'package:jingjian/services/app_prefs.dart';
import 'package:jingjian/services/export_service.dart';
import 'package:jingjian/services/image_store.dart';
import 'package:jingjian/services/note_history.dart';
import 'package:jingjian/services/note_store.dart';
import 'package:jingjian/theme/app_theme.dart';
import 'package:pdf/pdf.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late Directory root;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await AppPrefs.instance.init();
    root = await Directory.systemTemp.createTemp('jjpdf');
    await ImageStore.instance.init(root: root.path);
    await NoteHistory.instance.init(root: root.path);
    await NoteStore.instance.init(root: root.path);
    for (final n in List.of(NoteStore.instance.rawAll)) {
      await NoteStore.instance.purge(n.id);
    }
    await NoteStore.instance.create(content: '# 导出测试\n\n正文 中文');
  });

  test('vendored printing plugin carries the Android convertHtml fixes', () {
    final h = File('third_party/printing/android/src/main/java/net/nfet/flutter/printing/PrintingHandler.java').readAsStringSync();
    final j = File('third_party/printing/android/src/main/java/net/nfet/flutter/printing/PrintingJob.java').readAsStringSync();
    final c = File('third_party/printing/android/src/main/java/android/print/PdfConvert.java').readAsStringSync();
    // left margin converted with /72 like the others
    expect(h.contains('Double.valueOf(marginLeft * 1000.0 / 72.0)'), isTrue);
    expect(h.contains('htmlJobs.add(printJob)'), isTrue);
    // 72 dpi so WebView does not scale margins by 600/72
    expect(j.contains('new PrintAttributes.Resolution("pdf", "pdf", 72, 72)'), isTrue);
    expect(j.contains('htmlWebView'), isTrue);
    expect(c.contains('onLayoutFailed'), isTrue);
    expect(c.contains('onWriteFailed'), isTrue);
    // pubspec overrides to the vendored copy
    final ps = File('pubspec.yaml').readAsStringSync();
    expect(ps.contains('path: third_party/printing'), isTrue);
    // A4 default really has 2 cm margins (the trigger of the left-margin bug).
    expect(PdfPageFormat.a4.marginLeft, closeTo(2 * PdfPageFormat.cm, 0.01));
  });

  test('PDF timeout is bounded and export html keeps Chinese', () async {
    expect(ExportService.pdfTimeout.inSeconds, lessThanOrEqualTo(120));
    final n = NoteStore.instance.notes.first;
    final html = await ExportService.instance.toHtmlDocument([n]);
    expect(html.contains('正文 中文'), isTrue);
  });

  for (final size in [const Size(400, 800), const Size(1280, 800)]) {
    testWidgets('export entry and PDF option reachable at ${size.width.toInt()}px', (t) async {
      t.view.physicalSize = size;
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await ThemeController.instance.init();
      final note = NoteStore.instance.notes.first;
      await t.pumpWidget(MaterialApp(home: EditorScreen(noteId: note.id)));
      await t.pump(const Duration(milliseconds: 500));
      await t.tap(find.byTooltip('更多'));
      await t.pumpAndSettle();
      final export = find.text('导出 / 分享…');
      expect(export, findsOneWidget);
      await t.tap(export);
      await t.pumpAndSettle();
      expect(find.text('PDF (.pdf)'), findsOneWidget);
    });
  }
}
