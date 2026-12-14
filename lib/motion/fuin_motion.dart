import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../theme/fuin_theme.dart';

/// Fuin Motion System:
/// - Only animate GPU-composited transform and opacity (`Transform`, `FadeTransition`,
///   `ScaleTransition`, `SlideTransition`). Never animate layout `width`, `height`, `top`, `left`.
/// - Smooth ease-out entry from `0.95` scale; shorter exit than enter.
/// - Interruptible via `AnimationController` and respects system reduced-motion preference.
class FuinMotion {
  FuinMotion._();

  static const Duration enterDuration = Duration(milliseconds: 150);
  static const Duration exitDuration = Duration(milliseconds: 90);
  static const Duration sheetEnterDuration = Duration(milliseconds: 160);
  static const Duration sheetExitDuration = Duration(milliseconds: 95);
  static const double enterScale = 0.95;
  static const Curve enterCurve = Curves.easeOutCubic;
  static const Curve exitCurve = Curves.easeInCubic;

  /// Fixed uniform height for entry detail & inspect sheets so every record opens
  /// at an identical predictable height regardless of field count.
  static const double sheetHeightFactor = 0.78;
  static const double sheetMaxHeightFactor = 0.88;

  static bool isReducedMotion(BuildContext context) {
    return MediaQuery.maybeDisableAnimationsOf(context) ?? false;
  }
}

Future<T?> showFuinBottomSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  double heightFactor = FuinMotion.sheetHeightFactor,
  bool barrierDismissible = true,
}) {
  final reducedMotion = FuinMotion.isReducedMotion(context);
  return Navigator.of(context, rootNavigator: true).push<T>(
    _FuinBottomSheetRoute<T>(
      builder: builder,
      heightFactor: heightFactor,
      barrierDismissible: barrierDismissible,
      reducedMotion: reducedMotion,
    ),
  );
}

Future<T?> showFuinDialog<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool barrierDismissible = true,
}) {
  final reducedMotion = FuinMotion.isReducedMotion(context);
  return Navigator.of(context, rootNavigator: true).push<T>(
    _FuinDialogRoute<T>(
      builder: builder,
      barrierDismissible: barrierDismissible,
      reducedMotion: reducedMotion,
    ),
  );
}

class _FuinSheetDragScope extends InheritedWidget {
  const _FuinSheetDragScope({
    required this.onDragUpdate,
    required this.onDragEnd,
    required super.child,
  });

  final GestureDragUpdateCallback onDragUpdate;
  final GestureDragEndCallback onDragEnd;

  static _FuinSheetDragScope? maybeOf(BuildContext context) {
    return context.dependOnInheritedWidgetOfExactType<_FuinSheetDragScope>();
  }

  @override
  bool updateShouldNotify(_FuinSheetDragScope oldWidget) {
    return onDragUpdate != oldWidget.onDragUpdate || onDragEnd != oldWidget.onDragEnd;
  }
}

class _FuinBottomSheetRoute<T> extends PopupRoute<T> {
  _FuinBottomSheetRoute({
    required this.builder,
    required this.heightFactor,
    required this.barrierDismissible,
    required this.reducedMotion,
  });

  final WidgetBuilder builder;
  final double heightFactor;
  @override
  final bool barrierDismissible;
  final bool reducedMotion;

  @override
  Color? get barrierColor => Colors.black.withValues(alpha: 0.6);

  @override
  String? get barrierLabel => 'Dismiss';

  @override
  Duration get transitionDuration =>
      reducedMotion ? Duration.zero : FuinMotion.sheetEnterDuration;

  @override
  Duration get reverseTransitionDuration =>
      reducedMotion ? Duration.zero : FuinMotion.sheetExitDuration;

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) {
    return LayoutBuilder(
      builder: (BuildContext ctx, BoxConstraints constraints) {
        final mqHeight = MediaQuery.sizeOf(ctx).height;
        final availableHeight =
            constraints.hasBoundedHeight && constraints.maxHeight > 0
                ? constraints.maxHeight
                : mqHeight;
        final targetHeight = math.min(
          availableHeight * heightFactor,
          availableHeight * FuinMotion.sheetMaxHeightFactor,
        );

        return _FuinDraggableSheetShell(
          height: targetHeight,
          reducedMotion: reducedMotion,
          onRequestClose: () => Navigator.of(ctx).maybePop(),
          child: builder(ctx),
        );
      },
    );
  }

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (reducedMotion) {
      return child;
    }

    final curved = CurvedAnimation(
      parent: animation,
      curve: FuinMotion.enterCurve,
      reverseCurve: FuinMotion.exitCurve,
    );

    return FadeTransition(
      opacity: curved,
      child: SlideTransition(
        position: Tween<Offset>(
          begin: const Offset(0, 0.045),
          end: Offset.zero,
        ).animate(curved),
        child: ScaleTransition(
          scale: Tween<double>(
            begin: FuinMotion.enterScale,
            end: 1.0,
          ).animate(curved),
          alignment: Alignment.bottomCenter,
          child: child,
        ),
      ),
    );
  }
}

class _FuinDraggableSheetShell extends StatefulWidget {
  const _FuinDraggableSheetShell({
    required this.height,
    required this.reducedMotion,
    required this.onRequestClose,
    required this.child,
  });

  final double height;
  final bool reducedMotion;
  final VoidCallback onRequestClose;
  final Widget child;

  @override
  State<_FuinDraggableSheetShell> createState() => _FuinDraggableSheetShellState();
}

class _FuinDraggableSheetShellState extends State<_FuinDraggableSheetShell>
    with SingleTickerProviderStateMixin {
  late final AnimationController _snapController;
  double _dragOffset = 0;
  double _snapStart = 0;

  @override
  void initState() {
    super.initState();
    _snapController = AnimationController(
      vsync: this,
      duration: FuinMotion.enterDuration,
    )..addListener(() {
        final t = FuinMotion.enterCurve.transform(_snapController.value);
        setState(() {
          _dragOffset = _snapStart * (1 - t);
        });
      });
  }

  @override
  void dispose() {
    _snapController.dispose();
    super.dispose();
  }

  void _handleDragUpdate(DragUpdateDetails details) {
    if (_snapController.isAnimating) {
      _snapController.stop();
    }
    final next = _dragOffset + details.delta.dy;
    setState(() {
      _dragOffset = next < 0 ? math.max(-18.0, next * 0.2) : next;
    });
  }

  void _handleDragEnd(DragEndDetails details) {
    final velocity = details.primaryVelocity ?? 0;
    if (_dragOffset > 90 || velocity > 750) {
      widget.onRequestClose();
      return;
    }
    if (widget.reducedMotion || _dragOffset == 0) {
      setState(() => _dragOffset = 0);
      return;
    }
    _snapStart = _dragOffset;
    _snapController
      ..reset()
      ..forward();
  }

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.bottomCenter,
      child: Transform.translate(
        offset: Offset(0, _dragOffset),
        child: SizedBox(
          width: double.infinity,
          height: widget.height,
          child: _FuinSheetDragScope(
            onDragUpdate: _handleDragUpdate,
            onDragEnd: _handleDragEnd,
            child: widget.child,
          ),
        ),
      ),
    );
  }
}

/// Uniform frame for bottom sheets: draggable grabber + header, expanded scrollable body,
/// and optional pinned footer respecting safe area.
class FuinSheetFrame extends StatelessWidget {
  const FuinSheetFrame({
    super.key,
    required this.header,
    required this.body,
    this.footer,
  });

  final Widget header;
  final Widget body;
  final Widget? footer;

  @override
  Widget build(BuildContext context) {
    final colors = context.fuin;
    final dragScope = _FuinSheetDragScope.maybeOf(context);

    final topDragZone = Container(
      decoration: BoxDecoration(
        color: colors.paper,
        border: Border(bottom: BorderSide(color: colors.border)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          const SizedBox(height: 8),
          Container(
            width: 36,
            height: 4,
            decoration: BoxDecoration(
              color: colors.borderSubtle,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          header,
        ],
      ),
    );

    return Material(
      color: colors.bg,
      shape: RoundedRectangleBorder(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
        side: BorderSide(color: colors.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: <Widget>[
          if (dragScope != null)
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onVerticalDragUpdate: dragScope.onDragUpdate,
              onVerticalDragEnd: dragScope.onDragEnd,
              child: topDragZone,
            )
          else
            topDragZone,
          Expanded(child: body),
          if (footer != null)
            Container(
              width: double.infinity,
              decoration: BoxDecoration(
                color: colors.paper,
                border: Border(top: BorderSide(color: colors.border)),
              ),
              child: SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                  child: footer!,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _FuinDialogRoute<T> extends PopupRoute<T> {
  _FuinDialogRoute({
    required this.builder,
    required this.barrierDismissible,
    required this.reducedMotion,
  });

  final WidgetBuilder builder;
  @override
  final bool barrierDismissible;
  final bool reducedMotion;

  @override
  Color? get barrierColor => Colors.black.withValues(alpha: 0.72);

  @override
  String? get barrierLabel => 'Dismiss';

  @override
  Duration get transitionDuration =>
      reducedMotion ? Duration.zero : FuinMotion.enterDuration;

  @override
  Duration get reverseTransitionDuration =>
      reducedMotion ? Duration.zero : FuinMotion.exitDuration;

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) {
    return SafeArea(
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 380),
            child: builder(context),
          ),
        ),
      ),
    );
  }

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (reducedMotion) {
      return child;
    }

    final curved = CurvedAnimation(
      parent: animation,
      curve: FuinMotion.enterCurve,
      reverseCurve: FuinMotion.exitCurve,
    );

    return FadeTransition(
      opacity: curved,
      child: SlideTransition(
        position: Tween<Offset>(
          begin: const Offset(0, 0.02),
          end: Offset.zero,
        ).animate(curved),
        child: ScaleTransition(
          scale: Tween<double>(
            begin: FuinMotion.enterScale,
            end: 1.0,
          ).animate(curved),
          child: child,
        ),
      ),
    );
  }
}
