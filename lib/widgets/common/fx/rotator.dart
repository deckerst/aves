import 'package:aves/theme/durations.dart';
import 'package:material_ui/material_ui.dart';

class const Rotator({
  super.key,
  required final Listenable listenable,
  required final Widget child,
}) extends StatefulWidget {
  @override
  State<Rotator> createState() => _RotatorState();
}

class _RotatorState extends State<Rotator> with TickerProviderStateMixin {
  late final AnimationController _animationController;
  late final CurvedAnimation _animation;
  late final Animation<double> _turnTween;

  @override
  void initState() {
    super.initState();
    _animationController = AnimationController(
      duration: ADurations.rotatorAnimation,
      vsync: this,
    );
    _animation = CurvedAnimation(
      parent: _animationController,
      curve: Curves.easeInOutQuart,
    );
    _turnTween = Tween<double>(begin: 0, end: .5).animate(_animation);
    _registerWidget(widget);
  }

  @override
  void didUpdateWidget(covariant Rotator oldWidget) {
    super.didUpdateWidget(oldWidget);

    if (oldWidget.listenable != widget.listenable) {
      _unregisterWidget(oldWidget);
      _registerWidget(widget);
    }
  }

  @override
  void dispose() {
    _unregisterWidget(widget);
    _animation.dispose();
    _animationController.dispose();
    super.dispose();
  }

  void _registerWidget(Rotator widget) {
    widget.listenable.addListener(_triggerAnimation);
  }

  void _unregisterWidget(Rotator widget) {
    widget.listenable.removeListener(_triggerAnimation);
  }

  void _triggerAnimation() => _animationController.forward(from: 0);

  @override
  Widget build(BuildContext context) {
    return RotationTransition(
      turns: _turnTween,
      child: widget.child,
    );
  }
}
