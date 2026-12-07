import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// Plain-text reader used while TTS is active: highlights the current sentence
/// and exposes a [ScrollController] so the editor can keep it on screen.
class TtsFollowPreview extends StatefulWidget {
  const TtsFollowPreview({
    super.key,
    required this.sentences,
    required this.currentIndex,
    required this.controller,
    this.reader = false,
  });

  final List<String> sentences;
  final int currentIndex;
  final ScrollController controller;
  final bool reader;

  @override
  State<TtsFollowPreview> createState() => _TtsFollowPreviewState();
}

class _TtsFollowPreviewState extends State<TtsFollowPreview> {
  final _keys = <int, GlobalKey>{};

  GlobalKey _keyFor(int i) => _keys.putIfAbsent(i, GlobalKey.new);

  @override
  void didUpdateWidget(covariant TtsFollowPreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.currentIndex != widget.currentIndex) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _ensureVisible());
    }
  }

  void _ensureVisible() {
    final i = widget.currentIndex;
    if (i < 0 || i >= widget.sentences.length) return;
    final ctx = _keyFor(i).currentContext;
    if (ctx == null) return;
    Scrollable.ensureVisible(
      ctx,
      alignment: 0.28,
      duration: const Duration(milliseconds: 280),
      curve: Curves.easeOut,
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = ThemeController.instance;
    final base = theme.fontSize * (widget.reader ? 1.08 : 1);
    final height = widget.reader ? 1.95 : 1.7;
    final pad = EdgeInsets.fromLTRB(widget.reader ? 22 : 16, widget.reader ? 20 : 12, widget.reader ? 22 : 16, 48);
    if (widget.sentences.isEmpty) {
      return Container(color: JingjianColors.paper);
    }
    return Container(
      color: JingjianColors.paper,
      child: ListView.builder(
        controller: widget.controller,
        padding: pad,
        itemCount: widget.sentences.length,
        itemBuilder: (context, i) {
          final on = i == widget.currentIndex;
          return Container(
            key: _keyFor(i),
            margin: const EdgeInsets.only(bottom: 10),
            padding: on ? const EdgeInsets.symmetric(horizontal: 8, vertical: 6) : EdgeInsets.zero,
            decoration: on
                ? BoxDecoration(
                    color: JingjianColors.accent.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(8),
                    border: Border(left: BorderSide(color: JingjianColors.accent, width: 3)),
                  )
                : null,
            child: SelectableText(
              widget.sentences[i],
              style: TextStyle(
                fontSize: base,
                height: height,
                color: JingjianColors.ink,
                fontFamily: theme.fontFamily,
                fontWeight: on ? FontWeight.w600 : FontWeight.w400,
              ),
            ),
          );
        },
      ),
    );
  }
}
