import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jingjian/models/note.dart';
import 'package:jingjian/screens/home_shell.dart';
import 'package:jingjian/services/app_prefs.dart';
import 'package:jingjian/services/ebook_store.dart';
import 'package:jingjian/services/image_store.dart';
import 'package:jingjian/services/note_store.dart';
import 'package:jingjian/theme/app_theme.dart';
import 'package:jingjian/widgets/toc_reveal_scroll.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('tocRevealTarget: null when visible, ~30% from top otherwise, clamped', () {
    double? f(int i, {double pixels = 0}) => tocRevealTarget(
        anchorOffset: 100, anchorHeight: 48, index: i, itemExtent: 36, viewport: 600, pixels: pixels, maxExtent: 40000);
    expect(f(3), isNull); // already on screen
    final t = f(900)!;
    expect(t, closeTo(100 + 48 + 900 * 36 - 600 * 0.3, 0.001));
    expect(f(900, pixels: t), isNull); // idempotent once revealed
    expect(f(1, pixels: 5000), 100 + 48 + 36 - 180 < 0 ? 0 : 100 + 48 + 36 - 180);
    expect(tocRevealTarget(anchorOffset: 0, anchorHeight: 48, index: 5000, itemExtent: 36, viewport: 600, pixels: 0, maxExtent: 1000), 1000);
  });

  Widget host(Key key, int index, Object token, GlobalKey anchor) => MaterialApp(
        home: SizedBox(
          height: 600,
          child: TocRevealScroll(
            key: key,
            anchorKey: anchor,
            index: index,
            token: token,
            slivers: [
              SliverToBoxAdapter(child: SizedBox(height: 400, child: Text('notes'))),
              SliverToBoxAdapter(child: KeyedSubtree(key: anchor, child: const SizedBox(height: 48, child: Text('book')))),
              SliverFixedExtentList(
                itemExtent: 36,
                delegate: SliverChildBuilderDelegate((c, i) => Text('章$i', key: ValueKey('c$i')), childCount: 1026),
              ),
            ],
          ),
        ),
      );

  testWidgets('long TOC: current chapter in unbuilt area is revealed, then follows changes', (t) async {
    final anchor = GlobalKey();
    await t.pumpWidget(host(const ValueKey('a'), 900, 'c900', anchor));
    await t.pump();
    await t.pump();
    await t.pump();
    expect(find.byKey(const ValueKey('c900')), findsOneWidget);
    // Chapter change (auto next / tap) → still visible.
    await t.pumpWidget(host(const ValueKey('a'), 1000, 'c1000', anchor));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('c1000')), findsOneWidget);
    // Re-open (new State, like opening the drawer again) lands on the chapter, not the top.
    await t.pumpWidget(const MaterialApp(home: SizedBox()));
    await t.pumpWidget(host(const ValueKey('b'), 1000, 'c1000', GlobalKey()));
    await t.pump();
    await t.pump();
    await t.pump();
    expect(find.byKey(const ValueKey('c1000')), findsOneWidget);
    expect(find.text('notes'), findsNothing);
  });

  group('HomeShell', () {
    late Directory root;
    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      await AppPrefs.instance.init();
      root = await Directory.systemTemp.createTemp('jjtoc');
      await ImageStore.instance.init(root: root.path);
      await NoteStore.instance.init(root: root.path);
      for (final n in List.of(NoteStore.instance.rawAll)) {
        await NoteStore.instance.purge(n.id);
      }
      await NoteStore.instance.create(content: '# 测试\n\n正文');
      await EbookStore.instance.attach(NoteStore.instance);
      for (var i = 0; i < 1026; i++) {
        await EbookStore.instance.insertChapter(Note(
          id: 'ch$i',
          content: '# 第${i + 1}章 标题\n\n正文$i',
          createdAt: 1,
          updatedAt: 1,
          bookId: 'bk',
          bookTitle: '大书',
          chapterIndex: i,
        ));
      }
    });
    tearDown(() async {
      await EbookStore.instance.removeBook('bk');
    });

    Future<void> pumpHome(WidgetTester t, Size size) async {
      t.view.physicalSize = size;
      t.view.devicePixelRatio = 1;
      await ThemeController.instance.init();
      await t.pumpWidget(const MaterialApp(home: HomeShell()));
      await t.pump(const Duration(milliseconds: 500));
    }

    testWidgets('restart: expanded book + saved chapter → sidebar TOC shows it highlighted', (t) async {
      await t.runAsync(() async {});
      await AppPrefs.instance.writeExpandedBooks({'bk'});
      await AppPrefs.instance.writeEbookProgress('bk', 'ch700', offset: 123);
      await pumpHome(t, const Size(1280, 800));
      await t.pump(const Duration(milliseconds: 300));
      await t.pump(const Duration(milliseconds: 300));
      final tile = find.byKey(const ValueKey('toc-ch700'));
      expect(tile, findsOneWidget);
      final listTile = t.widget<ListTile>(tile);
      expect(listTile.selected, isTrue);
      expect(find.byKey(const ValueKey('toc-ch0')), findsNothing); // not left at the top
      t.view.reset();
    });


    testWidgets('wide: tapping a chapter moves highlight, persists progress and keeps it visible', (t) async {
      await t.runAsync(() async {});
      await AppPrefs.instance.writeExpandedBooks({'bk'});
      await AppPrefs.instance.writeEbookProgress('bk', 'ch700');
      await pumpHome(t, const Size(1280, 800));
      await t.pump(const Duration(milliseconds: 300));
      await t.pump(const Duration(milliseconds: 300));
      await t.tap(find.byKey(const ValueKey('toc-ch702')));
      await t.pump(const Duration(milliseconds: 500));
      await t.pump(const Duration(milliseconds: 500));
      expect(EbookStore.instance.lastChapterId('bk'), 'ch702');
      expect(t.widget<ListTile>(find.byKey(const ValueKey('toc-ch702'))).selected, isTrue);
      expect(t.widget<ListTile>(find.byKey(const ValueKey('toc-ch700'))).selected, isFalse);
      t.view.reset();
    });

    testWidgets('phone: opening the drawer scrolls the TOC to the saved chapter', (t) async {
      await t.runAsync(() async {});
      await AppPrefs.instance.writeExpandedBooks({'bk'});
      await AppPrefs.instance.writeEbookProgress('bk', 'ch500');
      await pumpHome(t, const Size(400, 800));
      await t.tap(find.byTooltip('文件夹与书架'));
      await t.pumpAndSettle();
      expect(t.widget<ListTile>(find.byKey(const ValueKey('toc-ch500'))).selected, isTrue);
      // Auto-advance to another chapter while the drawer is closed, then reopen.
      t.state<ScaffoldState>(find.byType(Scaffold).first).closeDrawer();
      await t.pumpAndSettle();
      await EbookStore.instance.markOpened('ch900', offset: 0);
      await t.tap(find.byTooltip('文件夹与书架'));
      await t.pumpAndSettle();
      expect(t.widget<ListTile>(find.byKey(const ValueKey('toc-ch900'))).selected, isTrue);
      expect(find.byKey(const ValueKey('toc-ch500')), findsNothing);
      t.view.reset();
    });
  });
}
