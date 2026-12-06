import 'package:flutter_test/flutter_test.dart';
import 'package:jingjian/models/note.dart';
import 'package:jingjian/services/ebook_service.dart';
import 'package:jingjian/services/import_service.dart';

void main() {
  test('article notes have no bookId; ebook chapters do', () {
    final article = Note(id: 'a', content: '# 文章\n', createdAt: 1, updatedAt: 1);
    expect(article.bookId, isNull);
    final chapter = Note(
      id: 'c',
      content: '# 第一章\n',
      createdAt: 1,
      updatedAt: 1,
      bookId: 'book-1',
      bookTitle: '示例书',
      chapterIndex: 0,
    );
    expect(chapter.bookId, isNotNull);
  });

  test('import service recognizes note extensions only', () {
    final s = ImportService.instance;
    expect(s.isNoteName('a.md'), true);
    expect(s.isNoteName('a.markdown'), true);
    expect(s.isNoteName('a.txt'), true);
    expect(s.isNoteName('a.epub'), false);
    expect(s.isNoteName('a.mobi'), false);
  });

  test('ebook extensions include common formats', () {
    final ext = EbookService.supportedExtensions.map((e) => e.toLowerCase()).toSet();
    expect(ext.contains('epub'), true);
    expect(ext.contains('mobi'), true);
    expect(ext.contains('azw3'), true);
    expect(ext.contains('fb2'), true);
  });
}
