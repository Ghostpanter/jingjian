import 'dart:async';

import 'package:flutter/material.dart';

import '../services/external_body.dart';
import '../theme/app_theme.dart';
import 'log_text.dart';

/// Virtualized line editor for [ExternalBodyDoc]. Never puts the whole file
/// into a single [TextEditingController]. Lines do not wrap: the content is
/// as wide as the longest line (known from the file index) and scrolls
/// sideways, while only the visible rows are built.
class LargeTextEditor extends StatefulWidget {
  const LargeTextEditor({
    super.key,
    required this.doc,
    this.readOnly = false,
    this.onDirty,
    this.jumpTo,
    this.highlight,
  });

  final ExternalBodyDoc doc;
  final bool readOnly;
  final VoidCallback? onDirty;

  /// Scroll to a find hit (line, and column span horizontally).
  final ValueNotifier<LogJump?>? jumpTo;
  final LogJump? highlight;

  @override
  State<LargeTextEditor> createState() => LargeTextEditorState();
}

class LargeTextEditorState extends State<LargeTextEditor> {
  final _list = ScrollController();
  final _h = ScrollController();
  int? _editing;
  final _editCtl = TextEditingController();
  final _editFocus = FocusNode();
  double _viewW = 0;
  double _viewH = 0;

  ScrollController get horizontalController => _h;
  ScrollController get verticalController => _list;

  @override
  void initState() {
    super.initState();
    widget.jumpTo?.addListener(_onJump);
    _editCtl.addListener(_onEditChanged);
  }

  @override
  void didUpdateWidget(covariant LargeTextEditor oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.jumpTo != widget.jumpTo) {
      oldWidget.jumpTo?.removeListener(_onJump);
      widget.jumpTo?.addListener(_onJump);
    }
  }

  @override
  void dispose() {
    widget.jumpTo?.removeListener(_onJump);
    _commitEdit();
    _list.dispose();
    _h.dispose();
    _editCtl.dispose();
    _editFocus.dispose();
    super.dispose();
  }

  void _onJump() {
    final j = widget.jumpTo?.value;
    if (j == null) return;
    if (_list.hasClients) {
      final target = (j.line * kLogLineHeight - _viewH * 0.4).clamp(0.0, _list.position.maxScrollExtent);
      _list.animateTo(target, duration: const Duration(milliseconds: 200), curve: Curves.easeOut);
    }
    if (_h.hasClients) {
      final x = logRevealX(
        col: j.col,
        len: j.len,
        offset: _h.offset,
        viewport: _viewW,
        maxExtent: _h.position.maxScrollExtent,
      );
      if (x != null) _h.animateTo(x, duration: const Duration(milliseconds: 200), curve: Curves.easeOut);
    }
  }

  void _onEditChanged() {
    // Keep the caret visible and grow the content when the edited line gets longer.
    if (_editing == null || !_h.hasClients) return;
    final caret = _editCtl.selection.isValid ? _editCtl.selection.extentOffset : 0;
    final text = _editCtl.text;
    final col = displayCols(text.substring(0, caret.clamp(0, text.length)));
    final grew = displayCols(text) > widget.doc.maxLineCols;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_h.hasClients) return;
      if (grew) setState(() {});
      final x = logRevealX(
        col: col,
        len: 1,
        offset: _h.offset,
        viewport: _viewW,
        maxExtent: _h.position.maxScrollExtent,
      );
      if (x != null) _h.jumpTo(x);
    });
  }

  void jumpToTop() {
    if (_list.hasClients) _list.jumpTo(0);
  }

  void jumpToBottom() {
    if (_list.hasClients) _list.jumpTo(_list.position.maxScrollExtent);
  }

  void _commitEdit() {
    final i = _editing;
    if (i == null) return;
    widget.doc.setLine(i, _editCtl.text);
    widget.onDirty?.call();
    _editing = null;
  }

  void _startEdit(int i) {
    if (widget.readOnly) return;
    _commitEdit();
    setState(() {
      _editing = i;
      _editCtl.text = widget.doc.lineAt(i);
      _editCtl.selection = TextSelection.collapsed(offset: _editCtl.text.length);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _editFocus.requestFocus());
  }

  Widget _lineText(String text, bool on, LogJump? hi) {
    final style = logTextStyle(weight: on ? FontWeight.w600 : null);
    if (on && hi != null && hi.len > 0 && hi.col >= 0) {
      // Highlight the matched span (columns -> string offsets for wide chars).
      var col = 0;
      final runes = text.runes.toList();
      var startIdx = runes.length;
      var endIdx = runes.length;
      for (var k = 0; k < runes.length; k++) {
        if (col >= hi.col && startIdx == runes.length) startIdx = k;
        if (col >= hi.col + hi.len && endIdx == runes.length) endIdx = k;
        col += runes[k] >= 0x2E80 ? 2 : 1;
      }
      if (startIdx < endIdx) {
        return Text.rich(
          TextSpan(style: style, children: [
            TextSpan(text: String.fromCharCodes(runes.sublist(0, startIdx))),
            TextSpan(
              text: String.fromCharCodes(runes.sublist(startIdx, endIdx)),
              style: TextStyle(backgroundColor: JingjianColors.accent.withValues(alpha: 0.35)),
            ),
            TextSpan(text: String.fromCharCodes(runes.sublist(endIdx))),
          ]),
          maxLines: 1,
          softWrap: false,
          overflow: TextOverflow.clip,
        );
      }
    }
    return Text(
      text.isEmpty ? ' ' : text,
      maxLines: 1,
      softWrap: false,
      overflow: TextOverflow.clip,
      style: style,
    );
  }

  @override
  Widget build(BuildContext context) {
    final n = widget.doc.lineCount;
    final hi = widget.highlight;
    return LayoutBuilder(builder: (context, c) {
      _viewW = c.maxWidth;
      _viewH = c.maxHeight;
      var cols = widget.doc.maxLineCols;
      if (_editing != null) {
        final ec = displayCols(_editCtl.text);
        if (ec > cols) cols = ec;
      }
      final w = logContentWidth(cols, c.maxWidth);
      return Scrollbar(
        controller: _h,
        notificationPredicate: (n) => n.depth == 0 && n.metrics.axis == Axis.horizontal,
        child: SingleChildScrollView(
          controller: _h,
          scrollDirection: Axis.horizontal,
          child: SizedBox(
            width: w,
            child: ListView.builder(
              controller: _list,
              itemExtent: kLogLineHeight,
              padding: const EdgeInsets.fromLTRB(kLogHPad, 8, kLogHPad, 24),
              itemCount: n,
              itemBuilder: (ctx, i) {
                final on = hi != null && i == hi.line;
                if (_editing == i) {
                  return TextField(
                    controller: _editCtl,
                    focusNode: _editFocus,
                    style: logTextStyle(),
                    cursorColor: JingjianColors.accent,
                    maxLines: 1,
                    decoration: const InputDecoration(
                      isDense: true,
                      border: InputBorder.none,
                      contentPadding: EdgeInsets.zero,
                    ),
                    onEditingComplete: () {
                      _commitEdit();
                      setState(() {});
                    },
                    onTapOutside: (_) {
                      _commitEdit();
                      setState(() {});
                    },
                  );
                }
                final text = widget.doc.lineAt(i);
                return GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => _startEdit(i),
                  child: ColoredBox(
                    color: on ? JingjianColors.accent.withValues(alpha: 0.12) : Colors.transparent,
                    child: _lineText(text, on, on ? hi : null),
                  ),
                );
              },
            ),
          ),
        ),
      );
    });
  }
}

/// Find bar for large external bodies (line-based).
class LargeFindBar extends StatefulWidget {
  const LargeFindBar({
    super.key,
    required this.doc,
    required this.onClose,
    required this.onJump,
    this.onReplaced,
  });

  final ExternalBodyDoc doc;
  final VoidCallback onClose;
  final void Function(LogJump jump) onJump;
  final VoidCallback? onReplaced;

  @override
  State<LargeFindBar> createState() => _LargeFindBarState();
}

class _LargeFindBarState extends State<LargeFindBar> {
  final _find = TextEditingController();
  final _replace = TextEditingController();
  final _focus = FocusNode();
  var _case = false;
  var _replaceOpen = false;
  List<int> _hits = [];
  var _index = 0;
  Timer? _debounce;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _focus.requestFocus());
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _find.dispose();
    _replace.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _search() {
    _hits = widget.doc.findLineIndices(_find.text, caseSensitive: _case);
    _index = 0;
    setState(() {});
    if (_hits.isNotEmpty) _jumpTo(_hits.first);
  }

  void _jumpTo(int line) {
    final text = widget.doc.lineAt(line);
    final hay = _case ? text : text.toLowerCase();
    final q = _case ? _find.text : _find.text.toLowerCase();
    final at = hay.indexOf(q);
    final col = at < 0 ? 0 : displayCols(text.substring(0, at));
    final len = displayCols(_find.text);
    widget.onJump(LogJump(line, col: col, len: len));
  }

  void _step(int d) {
    if (_hits.isEmpty) {
      _search();
      return;
    }
    _index = (_index + d) % _hits.length;
    if (_index < 0) _index = _hits.length - 1;
    setState(() {});
    _jumpTo(_hits[_index]);
  }

  Future<void> _replaceAll() async {
    final n = await widget.doc.replaceAll(_find.text, _replace.text, caseSensitive: _case);
    widget.onReplaced?.call();
    _search();
    if (mounted) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text('已替换 $n 处')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final pos = _hits.isEmpty ? 0 : _index + 1;
    return Material(
      color: JingjianColors.surface,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 4, 4, 4),
        child: Column(children: [
          Row(children: [
            Expanded(
              child: TextField(
                controller: _find,
                focusNode: _focus,
                decoration: InputDecoration(
                  isDense: true,
                  hintText: '查找',
                  border: InputBorder.none,
                  suffixText: _find.text.isEmpty ? null : '$pos/${_hits.length}',
                ),
                onChanged: (_) {
                  _debounce?.cancel();
                  _debounce = Timer(const Duration(milliseconds: 200), _search);
                },
                onSubmitted: (_) => _step(1),
              ),
            ),
            IconButton(
              tooltip: '区分大小写',
              isSelected: _case,
              onPressed: () {
                setState(() => _case = !_case);
                _search();
              },
              icon: const Text('Aa'),
            ),
            IconButton(tooltip: '上一个', onPressed: () => _step(-1), icon: const Icon(Icons.keyboard_arrow_up)),
            IconButton(tooltip: '下一个', onPressed: () => _step(1), icon: const Icon(Icons.keyboard_arrow_down)),
            IconButton(
              tooltip: '替换',
              isSelected: _replaceOpen,
              onPressed: () => setState(() => _replaceOpen = !_replaceOpen),
              icon: const Icon(Icons.find_replace),
            ),
            IconButton(tooltip: '关闭', onPressed: widget.onClose, icon: const Icon(Icons.close)),
          ]),
          if (_replaceOpen)
            Row(children: [
              Expanded(
                child: TextField(
                  controller: _replace,
                  decoration: const InputDecoration(isDense: true, hintText: '替换为', border: InputBorder.none),
                  onSubmitted: (_) => _replaceAll(),
                ),
              ),
              TextButton(onPressed: _replaceAll, child: const Text('全部替换')),
            ]),
        ]),
      ),
    );
  }
}
