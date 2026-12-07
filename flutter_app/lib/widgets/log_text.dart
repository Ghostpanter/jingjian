import 'package:flutter/material.dart';

import '../services/external_body.dart';
import '../theme/app_theme.dart';

/// Row height of the virtualized line views.
const double kLogLineHeight = 22;
const double kLogFontSize = 13;
const double kLogHPad = 12;

/// Monospace font style shared by every no-wrap log view.
TextStyle logTextStyle({Color? color, FontWeight? weight}) => TextStyle(
      fontSize: kLogFontSize,
      height: 1.25,
      fontFamily: 'monospace',
      color: color ?? JingjianColors.ink,
      fontWeight: weight,
    );

double? _charWidthCache;

/// Width of one half-width column in [logTextStyle].
double logCharWidth() {
  final cached = _charWidthCache;
  if (cached != null) return cached;
  final tp = TextPainter(
    text: TextSpan(text: '0' * 40, style: logTextStyle()),
    textDirection: TextDirection.ltr,
  )..layout();
  final w = tp.width / 40;
  _charWidthCache = w > 1 ? w : 8;
  return _charWidthCache!;
}

/// Pixel width for content whose longest line is [cols] columns, never
/// narrower than [viewport].
double logContentWidth(int cols, double viewport, {double charWidth = 0}) {
  final cw = charWidth > 0 ? charWidth : logCharWidth();
  final c = cols > kLogMaxCols ? kLogMaxCols : cols;
  final w = c * cw + kLogHPad * 2 + 24;
  return w > viewport ? w : viewport;
}

/// Horizontal scroll offset that brings columns [col, col+len) into view,
/// or null when they already are.
double? logRevealX({
  required int col,
  required int len,
  required double offset,
  required double viewport,
  required double maxExtent,
  double? charWidth,
}) {
  final cw = charWidth ?? logCharWidth();
  final x0 = kLogHPad + col * cw;
  final x1 = x0 + (len < 1 ? 1 : len) * cw;
  if (x0 >= offset + 8 && x1 <= offset + viewport - 24) return null;
  final target = x0 - viewport * 0.3;
  return target.clamp(0.0, maxExtent < 0 ? 0.0 : maxExtent);
}

/// A find hit: line plus the matched column span.
class LogJump {
  const LogJump(this.line, {this.col = 0, this.len = 0});
  final int line;
  final int col;
  final int len;
}

/// Read-only, virtualized, no-wrap view of an in-memory text (inline logs).
/// Long lines are never truncated: drag sideways (and up/down).
class NoWrapTextView extends StatefulWidget {
  const NoWrapTextView({super.key, required this.text, this.controller});

  final String text;
  final ScrollController? controller;

  @override
  State<NoWrapTextView> createState() => _NoWrapTextViewState();
}

class _NoWrapTextViewState extends State<NoWrapTextView> {
  final _h = ScrollController();
  List<String> _lines = const [];
  int _cols = 0;
  String? _for;

  void _index() {
    if (identical(_for, widget.text)) return;
    _for = widget.text;
    _lines = widget.text.split('\n');
    var m = 0;
    for (final l in _lines) {
      // Cheap upper bound first; exact only when it could matter.
      if (l.length * 2 <= m) continue;
      final c = displayCols(l);
      if (c > m) m = c;
    }
    _cols = m;
  }

  @override
  void dispose() {
    _h.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _index();
    return Container(
      color: JingjianColors.paper,
      child: LayoutBuilder(builder: (context, c) {
        final w = logContentWidth(_cols, c.maxWidth);
        return SelectionArea(
          child: Scrollbar(
            controller: _h,
            notificationPredicate: (n) => n.depth == 0 && n.metrics.axis == Axis.horizontal,
            child: SingleChildScrollView(
              controller: _h,
              scrollDirection: Axis.horizontal,
              child: SizedBox(
                width: w,
                child: ListView.builder(
                  controller: widget.controller,
                  itemExtent: kLogLineHeight,
                  padding: const EdgeInsets.fromLTRB(kLogHPad, 8, kLogHPad, 48),
                  itemCount: _lines.length,
                  itemBuilder: (_, i) => Text(
                    _lines[i].isEmpty ? ' ' : _lines[i].replaceAll('\r', ''),
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.clip,
                    style: logTextStyle(),
                  ),
                ),
              ),
            ),
          ),
        );
      }),
    );
  }
}
