import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

/// Where to scroll so that chapter [index] of a fixed-extent TOC is visible
/// (roughly 30% from the top). Pure arithmetic, so it works for chapters that
/// are not built yet (lazy list with e.g. 1026 rows). Returns null when the
/// row is already fully on screen.
double? tocRevealTarget({
  required double anchorOffset, // scroll offset at which the book tile's top sits at the viewport top
  required double anchorHeight,
  required int index,
  required double itemExtent,
  required double viewport,
  required double pixels,
  required double maxExtent,
}) {
  final top = anchorOffset + anchorHeight + index * itemExtent;
  final bottom = top + itemExtent;
  if (top >= pixels && bottom <= pixels + viewport) return null;
  return (top - viewport * 0.3).clamp(0.0, maxExtent < 0 ? 0.0 : maxExtent);
}

/// CustomScrollView that keeps the current TOC row visible. [anchorKey] must
/// sit on the expanded book's tile (a box sliver child just above the TOC
/// sliver). Reveals on first build (drawer open / app start) and whenever
/// [token] changes (chapter change, expand/collapse).
class TocRevealScroll extends StatefulWidget {
  const TocRevealScroll({
    super.key,
    required this.slivers,
    this.anchorKey,
    this.index,
    this.itemExtent = 36,
    this.token,
  });

  final List<Widget> slivers;
  final GlobalKey? anchorKey;
  final int? index;
  final double itemExtent;
  final Object? token;

  @override
  State<TocRevealScroll> createState() => _TocRevealScrollState();
}

class _TocRevealScrollState extends State<TocRevealScroll> {
  final _controller = ScrollController();
  bool _first = true;

  @override
  void initState() {
    super.initState();
    _schedule();
  }

  @override
  void didUpdateWidget(covariant TocRevealScroll old) {
    super.didUpdateWidget(old);
    if (old.token != widget.token) _schedule();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _schedule({int attempt = 0}) {
    if (widget.anchorKey == null || widget.index == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) => _reveal(attempt));
  }

  void _reveal(int attempt) {
    if (!mounted || !_controller.hasClients) {
      if (mounted && attempt < 4) _schedule(attempt: attempt + 1);
      return;
    }
    final key = widget.anchorKey;
    final index = widget.index;
    if (key == null || index == null) return;
    final pos = _controller.position;
    final ro = key.currentContext?.findRenderObject();
    if (ro is! RenderBox || !ro.attached) {
      // Book tile not built yet (far down a long notes tree): jump near the
      // end where the shelf lives, then retry.
      if (attempt < 4) {
        _controller.jumpTo(pos.maxScrollExtent);
        _schedule(attempt: attempt + 1);
      }
      return;
    }
    final viewport = RenderAbstractViewport.maybeOf(ro);
    if (viewport == null) return;
    final anchorOffset = viewport.getOffsetToReveal(ro, 0.0).offset;
    final target = tocRevealTarget(
      anchorOffset: anchorOffset,
      anchorHeight: ro.size.height,
      index: index,
      itemExtent: widget.itemExtent,
      viewport: pos.viewportDimension,
      pixels: pos.pixels,
      maxExtent: pos.maxScrollExtent,
    );
    if (target == null) {
      _first = false;
      return;
    }
    if (_first) {
      _controller.jumpTo(target);
    } else {
      _controller.animateTo(target, duration: const Duration(milliseconds: 220), curve: Curves.easeOut);
    }
    _first = false;
    // Max extent may grow once the TOC sliver lays out; settle once more.
    if (attempt < 2) _schedule(attempt: attempt + 1);
  }

  @override
  Widget build(BuildContext context) => CustomScrollView(controller: _controller, slivers: widget.slivers);
}
