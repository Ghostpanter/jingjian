/// Clean titles that picked up BOM, replacement characters, or a short run of
/// garbage before a normal chapter heading (e.g. "☒�檴第一卷 临江仙").
String cleanDisplayTitle(String raw) {
  var s = raw.replaceAll('\uFEFF', '').replaceAll('\uFFFD', '').trim();
  s = s.replaceAll(RegExp(r'[\u0000-\u001F\u007F-\u009F]'), '');
  s = s.replaceAll(RegExp(r'^[\uE000-\uF8FF\u200B-\u200F☒☑☐■□◆◇●○★☆�]+'), '');
  final heading = RegExp(
    r'(第[一二三四五六七八九十百千万零〇两\d]+[章节回部卷集篇].*|序章.*|序言.*|楔子.*|引子.*|尾声.*|后记.*|番外.*|Chapter\s+\d+.*|CHAPTER\s+\d+.*)',
    caseSensitive: false,
  ).firstMatch(s);
  if (heading != null && heading.start > 0 && heading.start <= 12) {
    s = s.substring(heading.start);
  }
  return s.trim();
}

bool isEbookBookId(String? bookId) => bookId != null && bookId.isNotEmpty;
