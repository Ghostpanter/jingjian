import 'dart:async';

import 'package:flutter/material.dart';

import '../services/external_body.dart';
import '../theme/app_theme.dart';

/// Virtualized line editor for [ExternalBodyDoc]. Never puts the whole file
/// into a single [TextEditingController].
class LargeTextEditor extends StatefulWidget {
  const LargeTextEditor({
    super.key,
    required this.doc,
    this.readOnly = false,
    this.onDirty,
    this.jumpToLine,
    this.highlightLine,
  });

  final ExternalBodyDoc doc;
  final bool readOnly;
  final VoidCallback? onDirty;
  /// When set, scroll this line into view (e.g. find result).
  final ValueNotifier<int?>? jumpToLine;
  final int? highlightLine;

  @override
  State<LargeTextEditor> createState() => LargeTextEditorState();
}

class LargeTextEditorState extends State<LargeTextEditor> {
  final _list = ScrollController();
  int? _editing;
  final _editCtl = TextEditingController();
  final _editFocus = FocusNode();

  @override
  void initState() {
    super.initState();
    widget.jumpToLine?.addListener(_onJump);
  }

  @override
  void didUpdateWidget(covariant LargeTextEditor old) {
    super.didUpdateWidget(old);
    if (old.jumpToLine != widget.jumpToLine) {
      old.jumpToLine?.removeListener(_onJump);
      widget.jumpToLine?.addListener(_onJump);
    }
  }

  @override
  void dispose() {
    widget.jumpToLine?.removeListener(_onJump);
    _commitEdit();
    _list.dispose();
    _editCtl.dispose();
    _editFocus.dispose();
    super.dispose();
  }

  void _onJump() {
    final i = widget.jumpToLine?.value;
    if (i == null || !_list.hasClients) return;
    final target = (i * 22.0).clamp(0.0, _list.position.maxScrollExtent);
    _list.animateTo(target, duration: const Duration(milliseconds: 200), curve: Curves.easeOut);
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

  @override
  Widget build(BuildContext context) {
    final n = widget.doc.lineCount;
    final hi = widget.highlightLine;
    return ListView.builder(
      controller: _list,
      itemExtent: 22,
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
      itemCount: n,
      itemBuilder: (ctx, i) {
        final on = i == hi;
        if (_editing == i) {
          return TextField(
            controller: _editCtl,
            focusNode: _editFocus,
            style: TextStyle(fontSize: 13, height: 1.25, fontFamily: 'monospace', color: JingjianColors.ink),
            cursorColor: JingjianColors.accent,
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
          onTap: () => _startEdit(i),
          child: ColoredBox(
            color: on ? JingjianColors.accent.withValues(alpha: 0.15) : Colors.transparent,
            child: Text(
              text.isEmpty ? ' ' : text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 13,
                height: 1.25,
                fontFamily: 'monospace',
                color: JingjianColors.ink,
                fontWeight: on ? FontWeight.w600 : FontWeight.w400,
              ),
            ),
          ),
        );
      },
    );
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
  final void Function(int line) onJump;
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
    if (_hits.isNotEmpty) widget.onJump(_hits.first);
  }

  void _step(int d) {
    if (_hits.isEmpty) {
      _search();
      return;
    }
    _index = (_index + d) % _hits.length;
    if (_index < 0) _index = _hits.length - 1;
    setState(() {});
    widget.onJump(_hits[_index]);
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
