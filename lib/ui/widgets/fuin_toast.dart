import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../motion/fuin_motion.dart';
import '../../theme/fuin_theme.dart';

class FuinToastHost extends StatefulWidget {
  const FuinToastHost({super.key, required this.child});

  final Widget child;

  static FuinToastHostState? maybeOf(BuildContext context) {
    return context.findAncestorStateOfType<FuinToastHostState>();
  }

  static void show(BuildContext context, String message) {
    maybeOf(context)?.show(message);
  }

  @override
  State<FuinToastHost> createState() => FuinToastHostState();
}

class FuinToastHostState extends State<FuinToastHost>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  Timer? _hideTimer;
  String? _message;
  bool _isHiding = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: FuinMotion.enterDuration,
      reverseDuration: FuinMotion.exitDuration,
    )..addStatusListener((AnimationStatus status) {
        if (status == AnimationStatus.dismissed && _isHiding && mounted) {
          _isHiding = false;
          setState(() => _message = null);
        }
      });
  }

  @override
  void dispose() {
    _hideTimer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  void show(String message) {
    _hideTimer?.cancel();
    _isHiding = false;
    final reduced = mounted && FuinMotion.isReducedMotion(context);
    setState(() => _message = message);

    if (reduced) {
      _controller.value = 1.0;
    } else {
      _controller.forward(from: 0.0);
    }

    _hideTimer = Timer(const Duration(seconds: 3), () {
      if (!mounted) return;
      if (FuinMotion.isReducedMotion(context)) {
        _isHiding = false;
        _controller.value = 0.0;
        setState(() => _message = null);
      } else {
        _isHiding = true;
        _controller.reverse();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.fuin;
    final anim = CurvedAnimation(
      parent: _controller,
      curve: FuinMotion.enterCurve,
      reverseCurve: FuinMotion.exitCurve,
    );

    return Stack(
      children: <Widget>[
        widget.child,
        if (_message != null)
          Positioned(
            left: 20,
            right: 20,
            bottom: 84,
            child: IgnorePointer(
              child: SafeArea(
                top: false,
                child: Center(
                  child: FadeTransition(
                    opacity: anim,
                    child: SlideTransition(
                      position: Tween<Offset>(
                        begin: const Offset(0, 0.25),
                        end: Offset.zero,
                      ).animate(anim),
                      child: ScaleTransition(
                        scale: Tween<double>(
                          begin: FuinMotion.enterScale,
                          end: 1.0,
                        ).animate(anim),
                        child: Container(
                          constraints: const BoxConstraints(maxWidth: 360),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 18,
                            vertical: 11,
                          ),
                          decoration: BoxDecoration(
                            color: colors.card,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: colors.border),
                          ),
                          child: Text(
                            _message!,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w500,
                              color: colors.text,
                              decoration: TextDecoration.none,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}
