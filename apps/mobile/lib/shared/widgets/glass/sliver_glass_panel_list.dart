import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:mooze_mobile/shared/widgets/glass/liquid_glass.dart';

/// The items of one panel in a [SliverGlassPanelList]: the index of its
/// first item and of its last item.
typedef GlassPanelSpan = ({int first, int last});

/// A lazy list of items, some of them grouped on glass panels.
///
/// It looks like a column of items and [GlassPanel]s, but builds only the
/// items on screen. A panel is not one widget: the list paints each panel
/// behind its items. [panelOf] returns the panel of an item, or null for an
/// item outside the panels, such as a header.
///
/// The list runs from top to bottom.
class SliverGlassPanelList extends StatelessWidget {
  const SliverGlassPanelList({
    super.key,
    required this.itemCount,
    required this.itemBuilder,
    required this.panelOf,
    this.panelPadding = 4,
  });

  final int itemCount;
  final IndexedWidgetBuilder itemBuilder;
  final GlassPanelSpan? Function(int index) panelOf;

  /// Space inside a panel above its first item and below its last item.
  final double panelPadding;

  @override
  Widget build(BuildContext context) {
    final surface = GlassPanelSurface.of(context);
    return _SliverPanelList(
      delegate: SliverChildBuilderDelegate(
        (context, index) {
          final item = itemBuilder(context, index);
          final panel = panelOf(index);
          if (panel == null) return item;
          return _PanelItem(
            first: index == panel.first,
            last: index == panel.last,
            padding: panelPadding,
            radius: surface.borderRadius,
            child: item,
          );
        },
        childCount: itemCount,
        // Headers and rows are not the entries of one collection.
        addSemanticIndexes: false,
      ),
      panelOf: panelOf,
      surface: surface,
    );
  }
}

/// An item on a panel, with the ink surface and the glass tone of the
/// panel. At an end of the panel it takes the padding of the panel and is
/// clipped to its round corners, as the panel clips its content.
class _PanelItem extends StatelessWidget {
  const _PanelItem({
    required this.first,
    required this.last,
    required this.padding,
    required this.radius,
    required this.child,
  });

  final bool first;
  final bool last;
  final double padding;
  final BorderRadius radius;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    Widget item = Material(
      type: MaterialType.transparency,
      child: GlassPanelSurface.content(
        Padding(
          padding: EdgeInsets.only(
            top: first ? padding : 0,
            bottom: last ? padding : 0,
          ),
          child: child,
        ),
      ),
    );
    if (first || last) {
      item = ClipRRect(
        borderRadius: BorderRadius.only(
          topLeft: first ? radius.topLeft : Radius.zero,
          topRight: first ? radius.topRight : Radius.zero,
          bottomLeft: last ? radius.bottomLeft : Radius.zero,
          bottomRight: last ? radius.bottomRight : Radius.zero,
        ),
        child: item,
      );
    }
    return item;
  }
}

class _SliverPanelList extends SliverList {
  const _SliverPanelList({
    required super.delegate,
    required this.panelOf,
    required this.surface,
  });

  final GlassPanelSpan? Function(int index) panelOf;
  final GlassPanelSurface surface;

  @override
  RenderSliverList createRenderObject(BuildContext context) {
    final element = context as SliverMultiBoxAdaptorElement;
    return _RenderSliverPanelList(
      childManager: element,
      panelOf: panelOf,
      surface: surface,
    );
  }

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderSliverPanelList renderObject,
  ) {
    renderObject
      ..panelOf = panelOf
      ..surface = surface;
  }
}

/// A [RenderSliverList] that paints a glass panel behind each run of items
/// of one panel, in the order a column of panels paints: the shadow and the
/// glass before the items, the rim after them.
class _RenderSliverPanelList extends RenderSliverList {
  _RenderSliverPanelList({
    required super.childManager,
    required GlassPanelSpan? Function(int index) panelOf,
    required GlassPanelSurface surface,
  }) : _panelOf = panelOf,
       _surface = surface;

  GlassPanelSpan? Function(int index) _panelOf;
  set panelOf(GlassPanelSpan? Function(int index) value) {
    if (identical(value, _panelOf)) return;
    _panelOf = value;
    markNeedsPaint();
  }

  GlassPanelSurface _surface;
  set surface(GlassPanelSurface value) {
    if (identical(value, _surface)) return;
    _surface = value;
    markNeedsPaint();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    assert(
      applyGrowthDirectionToAxisDirection(
            constraints.axisDirection,
            constraints.growthDirection,
          ) ==
          AxisDirection.down,
      'SliverGlassPanelList runs from top to bottom only.',
    );
    // The panel whose items are painting, and its rect.
    ({GlassPanelSpan span, Rect rect})? open;
    for (var child = firstChild; child != null; child = childAfter(child)) {
      final index = indexOf(child);
      if (open == null) {
        final span = _panelOf(index);
        if (span != null) {
          open = (span: span, rect: _panelRect(child, span, offset));
          _surface.paintUnder(context.canvas, open.rect);
        }
      }
      // As RenderSliverMultiBoxAdaptor: only the items on screen paint.
      final top = childMainAxisPosition(child);
      if (top < constraints.remainingPaintExtent &&
          top + child.size.height > 0) {
        context.paintChild(
          child,
          offset + Offset(childCrossAxisPosition(child), top),
        );
      }
      if (open != null &&
          (index >= open.span.last || childAfter(child) == null)) {
        _surface.paintOver(context.canvas, open.rect);
        open = null;
      }
    }
  }

  /// Returns the rect, in paint coordinates, of the panel [span] whose first
  /// built item is [first].
  ///
  /// Items of the panel that are not built are off screen. Each counts with
  /// the mean extent of the built items: the rows of a panel are about the
  /// same height, so a tall panel keeps its size, and its soft gradients
  /// their place, while it scrolls.
  Rect _panelRect(RenderBox first, GlassPanelSpan span, Offset offset) {
    final firstIndex = indexOf(first);
    final top = childScrollOffset(first)!;
    var bottom = top;
    var lastIndex = firstIndex;
    for (
      RenderBox? child = first;
      child != null && indexOf(child) <= span.last;
      child = childAfter(child)
    ) {
      bottom = childScrollOffset(child)! + child.size.height;
      lastIndex = indexOf(child);
    }
    // The built items are a contiguous run of indices.
    final mean = (bottom - top) / (lastIndex - firstIndex + 1);
    final start = top - (firstIndex - span.first) * mean;
    final end = bottom + (span.last - lastIndex) * mean;
    return Rect.fromLTRB(
      offset.dx,
      offset.dy + start - constraints.scrollOffset,
      offset.dx + constraints.crossAxisExtent,
      offset.dy + end - constraints.scrollOffset,
    );
  }
}
