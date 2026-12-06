import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jingjian/screens/home_shell.dart';
import 'package:jingjian/services/app_prefs.dart';
import 'package:jingjian/services/image_store.dart';
import 'package:jingjian/services/note_store.dart';
import 'package:jingjian/theme/app_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late Directory root;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await AppPrefs.instance.init();
    root = await Directory.systemTemp.createTemp('jjl');
    await ImageStore.instance.init(root: root.path);
    await NoteStore.instance.init(root: root.path);
    for (final n in List.of(NoteStore.instance.allNotes)) {
      await NoteStore.instance.purge(n.id); // welcome note has Mermaid (needs a WebView)
    }
    await NoteStore.instance.create(content: '# 测试\n\n正文', folder: '甲');
  });

  test('new install defaults to dark + OLED; saved choice and existing users win', () async {
    SharedPreferences.setMockInitialValues({});
    await ThemeController.instance.init(newInstall: true);
    expect(ThemeController.instance.themeId, ThemeId.ink);
    expect(ThemeController.instance.oledActive, true);

    SharedPreferences.setMockInitialValues({'jingjian.theme.v1': 'paper', 'jingjian.theme.oled.v1': false});
    await ThemeController.instance.init(newInstall: true);
    expect(ThemeController.instance.themeId, ThemeId.paper);
    expect(ThemeController.instance.oled, false);

    SharedPreferences.setMockInitialValues({});
    await ThemeController.instance.init(newInstall: false);
    expect(ThemeController.instance.themeId, ThemeId.system);
    expect(ThemeController.instance.oled, false);
  });

  Future<void> pump(WidgetTester t, Size size) async {
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
    await ThemeController.instance.init();
    await t.pumpWidget(const MaterialApp(home: HomeShell()));
    await t.pump(const Duration(milliseconds: 500));
  }

  testWidgets('tablet: sidebar drag-to-collapse and button expand at 1280px', (t) async {
    await t.runAsync(() async {});
    await pump(t, const Size(1280, 800));
    expect(find.text('全部笔记'), findsOneWidget);
    final handle = find.byTooltip('拖动调整宽度，拖到很窄松手会收起；双击恢复').first;
    await t.drag(handle, const Offset(-400, 0));
    await t.pump(const Duration(seconds: 1));
    await t.pump(const Duration(milliseconds: 300));
    await t.pump();
    expect(ThemeController.instance.sidebarCollapsed, true);
    expect(find.text('全部笔记'), findsNothing);
    await t.tap(find.byTooltip('展开文件夹栏'));
    await t.pump();
    expect(ThemeController.instance.sidebarCollapsed, false);
    expect(find.text('全部笔记'), findsOneWidget);
    await t.pump(const Duration(seconds: 1));
    await t.pump(const Duration(milliseconds: 300));
    await t.pump();
    final before = ThemeController.instance.sidebarWidth;
    await t.drag(find.byTooltip('拖动调整宽度，拖到很窄松手会收起；双击恢复').first, const Offset(40, 0));
    await t.pump(const Duration(seconds: 1));
    await t.pump(const Duration(milliseconds: 300));
    await t.pump();
    expect(ThemeController.instance.sidebarWidth, greaterThan(before));
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool('jingjian.sidebar.collapsed.v1'), false);
    final listHandle = find.byTooltip('拖动调整宽度，拖到很窄松手会收起；双击恢复');
    expect(listHandle, findsWidgets);
    await t.drag(listHandle.at(1), const Offset(-500, 0));
    await t.pump(const Duration(seconds: 1));
    await t.pump(const Duration(milliseconds: 300));
    expect(ThemeController.instance.listCollapsed, true);
    await t.pump(const Duration(seconds: 1));
    t.view.reset();
  });

  testWidgets('phone: folder drawer opens from menu; list is full width', (t) async {
    await t.runAsync(() async {});
    await pump(t, const Size(400, 800));
    // Drawer content is not in the tree until opened.
    expect(find.text('全部笔记'), findsNothing);
    expect(find.text('测试'), findsOneWidget); // note list visible
    await t.tap(find.byTooltip('文件夹与书架'));
    await t.pumpAndSettle();
    expect(find.text('全部笔记'), findsOneWidget);
    await t.tap(find.text('全部笔记'));
    await t.pumpAndSettle();
    expect(find.text('全部笔记'), findsNothing); // drawer closed
    expect(find.text('测试'), findsOneWidget);
    t.view.reset();
  });
}
