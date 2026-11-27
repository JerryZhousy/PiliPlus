import 'package:PiliPlus/common/widgets/gesture/horizontal_drag_gesture_recognizer.dart';
import 'package:PiliPlus/utils/platform_utils.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:flutter/foundation.dart' show clampDouble;
import 'package:material_ui/material_ui.dart';

Widget tabBarView({
  required List<Widget> children,
  TabController? controller,
  HitTestBehavior hitTestBehavior = .opaque,
}) => TabBarView(
  controller: controller,
  physics: tabBarScrollPhysics,
  hitTestBehavior: hitTestBehavior,
  horizontalDragGestureRecognizer: CustomHorizontalDragGestureRecognizer.new,
  children: children,
);

SpringDescription kSpringDescription = _customSpringDescription();

SpringDescription _customSpringDescription() {
  final List<double> springDescription = Pref.springDescription;
  return SpringDescription(
    mass: springDescription[0],
    stiffness: springDescription[1],
    damping: springDescription[2],
  );
}

const tabBarScrollPhysics = _TabBarViewScrollPhysics();

class _TabBarViewScrollPhysics extends ClampingScrollPhysics {
  const _TabBarViewScrollPhysics({super.parent});

  @override
  _TabBarViewScrollPhysics applyTo(ScrollPhysics? ancestor) {
    return _TabBarViewScrollPhysics(parent: buildParent(ancestor));
  }

  @override
  SpringDescription get spring => kSpringDescription;
}

mixin ReloadMixin {
  late bool reload = false;
}

class ReloadScrollPhysics extends AlwaysScrollableScrollPhysics {
  const ReloadScrollPhysics({super.parent, required this.controller});

  final ReloadMixin controller;

  @override
  ReloadScrollPhysics applyTo(ScrollPhysics? ancestor) {
    return ReloadScrollPhysics(
      parent: buildParent(ancestor),
      controller: controller,
    );
  }

  @override
  double adjustPositionForNewDimensions({
    required ScrollMetrics oldPosition,
    required ScrollMetrics newPosition,
    required bool isScrolling,
    required double velocity,
  }) {
    if (controller.reload) {
      controller.reload = false;
      return 0;
    }
    return super.adjustPositionForNewDimensions(
      oldPosition: oldPosition,
      newPosition: newPosition,
      isScrolling: isScrolling,
      velocity: velocity,
    );
  }
}

final platformClampingPhysics = PlatformUtils.isDarwin
    ? const BouncingScrollPhysicsExt()
    : const ClampingScrollPhysics();

final platformAlwaysClampingPhysics = PlatformUtils.isDarwin
    ? const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysicsExt())
    : const AlwaysScrollableScrollPhysics(parent: ClampingScrollPhysics());

class BouncingScrollPhysicsExt extends BouncingScrollPhysics
    with ClampingBoundaryMixin {
  const BouncingScrollPhysicsExt({super.parent});

  @override
  BouncingScrollPhysicsExt applyTo(ScrollPhysics? ancestor) {
    return BouncingScrollPhysicsExt(parent: buildParent(ancestor));
  }
}

/// [ClampingScrollPhysics.applyBoundaryConditions]
mixin ClampingBoundaryMixin on ScrollPhysics {
  @override
  double applyBoundaryConditions(ScrollMetrics position, double value) {
    if (value < position.pixels &&
        position.pixels <= position.minScrollExtent) {
      // Underscroll.
      return value - position.pixels;
    }
    if (position.maxScrollExtent <= position.pixels &&
        position.pixels < value) {
      // Overscroll.
      return value - position.pixels;
    }
    if (value < position.minScrollExtent &&
        position.minScrollExtent < position.pixels) {
      // Hit top edge.
      return value - position.minScrollExtent;
    }
    if (position.pixels < position.maxScrollExtent &&
        position.maxScrollExtent < value) {
      // Hit bottom edge.
      return value - position.maxScrollExtent;
    }
    return 0.0;
  }
}

class ScrollDimensionAnchor {
  double? _savedPixels;
  double? _savedWidth;
  double? _savedHeight;
  double? _lastWidth;

  void seedWidth(double? width) {
    if (width != null && _lastWidth == null) {
      _lastWidth = width;
    }
  }

  void clear() {
    _savedPixels = null;
    _savedWidth = null;
    _savedHeight = null;
  }
}

/// Preserves scroll offset across temporary viewport contractions (such as an
/// offstage feed laying out in landscape while a video is fullscreen) and
/// restores it when the viewport width returns.
mixin DimensionPreservingScrollPhysicsMixin on ScrollPhysics {
  ScrollDimensionAnchor? get dimensionAnchor;
  ValueGetter<double?>? get viewportWidthGetter;

  @override
  double adjustPositionForNewDimensions({
    required ScrollMetrics oldPosition,
    required ScrollMetrics newPosition,
    required bool isScrolling,
    required double velocity,
  }) {
    final double adjusted = super.adjustPositionForNewDimensions(
      oldPosition: oldPosition,
      newPosition: newPosition,
      isScrolling: isScrolling,
      velocity: velocity,
    );
    final anchor = dimensionAnchor;
    if (anchor == null || newPosition.axis != Axis.vertical) {
      return adjusted;
    }

    final double? currWidth = viewportWidthGetter?.call();
    final double currHeight = newPosition.viewportDimension;
    final double? prevWidth = anchor._lastWidth;
    final double prevHeight = oldPosition.viewportDimension;
    if (currWidth != null) {
      anchor._lastWidth = currWidth;
    }

    if (isScrolling || velocity != 0.0) {
      anchor.clear();
      return adjusted;
    }

    final double? savedPixels = anchor._savedPixels;
    if (savedPixels != null) {
      final double? savedWidth = anchor._savedWidth;
      final double? savedHeight = anchor._savedHeight;
      final bool dimensionRestored = savedWidth != null
          ? (currWidth == null || currWidth <= savedWidth * 1.15)
          : (savedHeight == null || currHeight >= savedHeight * 0.85);
      final bool canRestore =
          dimensionRestored &&
          (newPosition.maxScrollExtent >= savedPixels ||
              newPosition.maxScrollExtent > oldPosition.maxScrollExtent);
      if (canRestore) {
        final double target = clampDouble(
          savedPixels,
          newPosition.minScrollExtent,
          newPosition.maxScrollExtent,
        );
        if (savedPixels <= newPosition.maxScrollExtent) {
          anchor.clear();
        }
        return target;
      }
      return adjusted;
    }

    final bool widthChanged =
        currWidth != null && prevWidth != null && currWidth != prevWidth;
    final bool heightChanged = currHeight != prevHeight;
    if ((widthChanged || heightChanged) &&
        adjusted < oldPosition.pixels &&
        newPosition.maxScrollExtent < oldPosition.maxScrollExtent) {
      anchor
        .._savedPixels = oldPosition.pixels
        .._savedWidth = prevWidth
        .._savedHeight = prevHeight;
    }
    return adjusted;
  }
}

class DimensionPreservingRangeScrollPhysics
    extends RangeMaintainingScrollPhysics
    with DimensionPreservingScrollPhysicsMixin {
  const DimensionPreservingRangeScrollPhysics({
    super.parent,
    this.dimensionAnchor,
    this.viewportWidthGetter,
  });

  @override
  final ScrollDimensionAnchor? dimensionAnchor;

  @override
  final ValueGetter<double?>? viewportWidthGetter;

  @override
  DimensionPreservingRangeScrollPhysics applyTo(ScrollPhysics? ancestor) {
    return DimensionPreservingRangeScrollPhysics(
      parent: buildParent(ancestor),
      dimensionAnchor: dimensionAnchor,
      viewportWidthGetter: viewportWidthGetter,
    );
  }
}

class DimensionPreservingScrollPhysics extends ScrollPhysics
    with DimensionPreservingScrollPhysicsMixin {
  const DimensionPreservingScrollPhysics({
    super.parent,
    this.dimensionAnchor,
    this.viewportWidthGetter,
  });

  @override
  final ScrollDimensionAnchor? dimensionAnchor;

  @override
  final ValueGetter<double?>? viewportWidthGetter;

  @override
  DimensionPreservingScrollPhysics applyTo(ScrollPhysics? ancestor) {
    return DimensionPreservingScrollPhysics(
      parent: buildParent(ancestor),
      dimensionAnchor: dimensionAnchor,
      viewportWidthGetter: viewportWidthGetter,
    );
  }
}
