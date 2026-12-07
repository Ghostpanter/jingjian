import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:jingjian/models/note.dart';
import 'package:jingjian/services/app_prefs.dart';
import 'package:jingjian/services/ebook_store.dart';
import 'package:jingjian/services/note_store.dart';
import 'package:jingjian/services/title_clean.dart';
import 'package:shared_preferences/shared_preferences.dart';

Note _article(String id) => Note(id: id, content: '# $id\n正文', createdAt: 1, updatedAt: 1);

Note _chapter(String id, {String book = 'book-1', String title = '第一章', int idx = 0}) => Note(
      id: id,
      content: '# $title\n章节正文 $id',
      createdAt: 1,
      updatedAt: 1,
      bookId: book,
      bookTitle: '示例书',
      chapterIndex: idx,
    );

void main() {
  test('cleanDisplayTitle drops BOM, replacement chars and junk before 第/章', () {
    expect(cleanDisplayTitle('\uFEFF第一章'), '第一章');
    expect(cleanDisplayTitle('☒\uFFFD檴第一卷 临江仙'), '第一卷 临江仙');
    expect(cleanDisplayTitle('序章 开篇'), '序章 开篇');
    expect(cleanDisplayTitle('普通标题'), '普通标题');
  });

  test('Note.title cleans ebook headings but leaves articles alone', () {
    final article = Note(id: 'a', content: '# ☒第一篇\n', createdAt: 1, updatedAt: 1);
    expect(article.title, '☒第一篇');
    final chapter = _chapter('c', title: '☒\uFFFD檴第一卷 临江仙');
    expect(chapter.title, '第一卷 临江仙');
  });

  test('NoteStore lists, search surface and replaceAll stay article-only after handoff', () async {
    SharedPreferences.setMockInitialValues({});
    await AppPrefs.instance.init();
    final root = Directory.systemTemp.createTempSync('jingjian-ebook-layer');
    addTearDown(() {
      if (root.existsSync()) root.deleteSync(recursive: true);
    });
    final store = NoteStore.instance;
    await store.init(root: root.path);
    for (final n in List.of(store.rawAll)) {
      await store.purge(n.id);
    }
    await store.insert(_article('a1'));
    await store.insert(_chapter('c1', idx: 0));
    await store.insert(_chapter('c2', idx: 1));
    expect(store.rawAll.length, 3);
    expect(store.notes.map((n) => n.id), ['a1']);
    expect(store.allNotes.map((n) => n.id), ['a1']);

    final moved = await EbookStore.instance.attach(store);
    expect(moved, 2);
    expect(store.notes.map((n) => n.id), ['a1']);
    expect(EbookStore.instance.books.length, 1);
    expect(EbookStore.instance.chaptersOf('book-1').map((c) => c.id), ['c1', 'c2']);
    expect(EbookStore.instance.chapterById('c1'), isNotNull);
    expect(store.byId('c1'), isNull);

    await store.replaceAll([_article('a1'), _article('a2')]);
    expect(store.notes.map((n) => n.id).toSet(), {'a1', 'a2'});
    expect(EbookStore.instance.chapterById('c1'), isNotNull);

    // Reload from disk: chapter JSON must survive article sync.
    await store.init(root: root.path);
    await EbookStore.instance.attach(store);
    expect(store.notes.map((n) => n.id).toSet(), {'a1', 'a2'});
    expect(EbookStore.instance.chapterById('c1'), isNotNull);
    expect(EbookStore.instance.chapterById('c2'), isNotNull);

    await EbookStore.instance.markOpened('c2');
    expect(EbookStore.instance.resumeChapter('book-1')?.id, 'c2');

    final hits = EbookStore.instance.searchInBook('book-1', 'c2');
    expect(hits.map((c) => c.id), ['c2']);

    final removed = await EbookStore.instance.removeBook('book-1');
    expect(removed, 2);
    expect(EbookStore.instance.books, isEmpty);
    expect(store.notes.map((n) => n.id).toSet(), {'a1', 'a2'});
  });
}
