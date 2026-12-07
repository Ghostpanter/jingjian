import 'package:flutter_test/flutter_test.dart';
import 'package:jingjian/services/html_markdown.dart';
import 'package:jingjian/services/title_clean.dart';

void main() {
  test('htmlToMarkdown drops style blocks and hidden nodes; no CSS units in body', () {
    const html = '''
<html><head><style type="text/css">
p.calibre { margin-top:0em; font-size:1.0em }
</style></head><body>
<div style="display:none">隐藏目录垃圾 0em"</div>
<h1>◆0em"◆◆ ☒ ◆◆六十四章 你承受得住吗?</h1>
<p style="margin-top:0em">天近人说破了这下◆吞噬掉的时间。</p>
<p>正常段落。</p>
</body></html>
''';
    final md = htmlToMarkdown(html);
    expect(md.toLowerCase().contains('margin'), isFalse);
    expect(md.contains('0em'), isFalse);
    expect(md.contains('隐藏目录垃圾'), isFalse);
    expect(md, contains('六十四章 你承受得住吗?'));
    expect(md, contains('吞噬掉的时间'));
    expect(md, contains('正常段落'));
  });

  test('cleanDisplayTitle strips CSS residue and ornaments before 第N章', () {
    expect(cleanDisplayTitle('◆0em"◆◆ ☒ ◆◆六十四章 你承受得住吗?'), '六十四章 你承受得住吗?');
    expect(cleanDisplayTitle('☒\uFFFD檴第一卷 临江仙'), '第一卷 临江仙');
  });

  test('cleanBookTitle prefers literary title over z-library filename', () {
    const dirty = '大道朝天_校对版全本_作者_猫腻_猫腻_z_library_sk,_llib_sk,_z_lib_sk';
    expect(cleanBookTitle(dirty), '大道朝天');
    expect(cleanBookTitle(dirty), isNot(contains('z_library')));
    expect(cleanBookTitle('$dirty 0em"六十四章 你承受得住吗?'), '大道朝天');
  });

  test('cleanEbookBody removes mid-text CSS leftovers', () {
    final body = cleanEbookBody('# ◆0em"六十四章\n\n天近人说破了这下 0em" 吞噬掉的时间。\n');
    expect(body.contains('0em'), isFalse);
    expect(body, contains('六十四章'));
    expect(body, contains('吞噬掉的时间'));
  });

  test('scrubCssResidue keeps normal decimals that are not CSS units', () {
    expect(scrubCssResidue('版本 1.2 发布'), contains('1.2'));
  });
}
