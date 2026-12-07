import 'html_markdown.dart';

/// Clean titles that picked up BOM, replacement characters, CSS residue, or a
/// short run of garbage before a normal chapter heading
/// (e.g. "☒�檴第一卷 临江仙", `◆0em"◆◆六十四章`).
String cleanDisplayTitle(String raw) {
  var s = scrubCssResidue(raw.replaceAll('\uFEFF', '').replaceAll('\uFFFD', '')).trim();
  s = s.replaceAll(RegExp(r'[\u0000-\u001F\u007F-\u009F]'), '');
  // Decorative / private-use junk, repeatedly (CSS scrub may leave more).
  for (var i = 0; i < 3; i++) {
    final next = s.replaceAll(RegExp(r'^[\uE000-\uF8FF\u200B-\u200F☒☑☐■□◆◇●○★☆▪▫•·　\s"]+'), '').trim();
    if (next == s) break;
    s = next;
  }
  final heading = RegExp(
    r'(第[一二三四五六七八九十百千万零〇两\d]+[章节回部卷集篇].*|序章.*|序言.*|楔子.*|引子.*|尾声.*|后记.*|番外.*|Chapter\s+\d+.*|CHAPTER\s+\d+.*)',
    caseSensitive: false,
  ).firstMatch(s);
  // Allow a longer junk prefix when CSS residue sat in front of the heading.
  if (heading != null && heading.start > 0 && heading.start <= 48) {
    s = s.substring(heading.start);
  }
  return s.trim();
}

/// Clean a book title. Prefer literary metadata over pirate-site filenames
/// like `大道朝天_校对版全本_作者_猫腻_z_library_sk`.
String cleanBookTitle(String raw, {String? filenameHint}) {
  var s = cleanDisplayTitle(raw);
  s = _stripPirateFilenameNoise(s);
  // If still looks like a dump of site tags, try the filename hint the same way.
  if (_looksLikePirateFilename(s) && filenameHint != null && filenameHint.trim().isNotEmpty) {
    final fromFile = _stripPirateFilenameNoise(cleanDisplayTitle(_basenameNoExt(filenameHint)));
    if (fromFile.isNotEmpty && fromFile.length < s.length) s = fromFile;
  }
  // Never keep a chapter heading glued into the book title.
  final chap = RegExp(
    r'[_\s·\-]+(第[一二三四五六七八九十百千万零〇两\d]+[章节回部卷集篇].*)$',
  ).firstMatch(s);
  if (chap != null) s = s.substring(0, chap.start).trim();
  return s.trim().isEmpty ? cleanDisplayTitle(raw) : s.trim();
}

/// Clean ebook body markdown after HTML conversion (or for already-imported notes).
String cleanEbookBody(String raw) {
  var s = scrubCssResidue(raw);
  // Line-leading decorative junk before a real heading / paragraph.
  s = s.split('\n').map((line) {
    var l = line;
    final m = RegExp(
      r'^([#>\-\s]*)([\uE000-\uF8FF☒☑☐■□◆◇●○★☆▪▫•·　"\s]*)(?=第[一二三四五六七八九十百千万零〇两\d]+[章节回部卷集篇]|序章|序言|[\u4e00-\u9fffA-Za-z0-9「『《（(])',
    ).firstMatch(l);
    if (m != null && (m[2] ?? '').isNotEmpty) {
      l = '${m[1]}${l.substring(m.end)}';
    }
    return l;
  }).join('\n');
  // Collapse leftover multi-diamond ornaments sitting alone.
  s = s.replaceAll(RegExp(r'[◆◇■□☒☑●○★☆▪▫]{2,}'), '');
  s = s.replaceAll(RegExp(r'[ \t]+\n'), '\n').replaceAll(RegExp(r'\n{3,}'), '\n\n');
  return s.trim();
}

bool isEbookBookId(String? bookId) => bookId != null && bookId.isNotEmpty;

String _basenameNoExt(String path) {
  var n = path.replaceAll('\\', '/').split('/').last;
  n = n.replaceAll(RegExp(r'\.[^.]+$'), '');
  return n;
}

bool _looksLikePirateFilename(String s) {
  final lower = s.toLowerCase();
  return lower.contains('z_library') ||
      lower.contains('z-library') ||
      lower.contains('z_lib') ||
      lower.contains('llib') ||
      lower.contains('校对版') ||
      RegExp(r'作者[_\-]').hasMatch(s) ||
      s.split(RegExp(r'[_\-]')).length >= 5;
}

String _stripPirateFilenameNoise(String raw) {
  var s = raw;
  // Cut at known site / mirror markers.
  s = s.split(RegExp(r'[_\-\s]+(?=(?:z[_-]?library|z[_-]?lib|llib)\b)', caseSensitive: false)).first;
  // Drop trailing ,sk / _sk junk.
  s = s.replaceAll(RegExp(r'[_\-\s,]*\bsk\b.*$', caseSensitive: false), '');
  // `书名_校对版全本_作者_猫腻_猫腻` → prefer the head literary title.
  final author = RegExp(r'[_\-\s]+作者[_\-\s].*$').firstMatch(s);
  if (author != null) s = s.substring(0, author.start);
  s = s.replaceAll(RegExp(r'[_\-\s]+校对版.*$'), '');
  s = s.replaceAll(RegExp(r'[_\-\s]+全本.*$'), '');
  // Underscores that remain between CJK words → nothing; keep spaces.
  if (RegExp(r'[\u4e00-\u9fff]').hasMatch(s)) {
    s = s.replaceAll('_', '');
  } else {
    s = s.replaceAll('_', ' ');
  }
  return s.trim();
}
