import 'package:material_ui/material_ui.dart';

class const MultiCrossFader({
  super.key,
  required final Duration duration,
  final Curve fadeCurve = Curves.linear,
  final Curve sizeCurve = Curves.linear,
  final AlignmentGeometry alignment = Alignment.topCenter,
  final AnimatedCrossFadeBuilder layoutBuilder = AnimatedCrossFade.defaultLayoutBuilder,
  final bool Function(Widget oldWidget, Widget newWidget)? shouldCross,
  required final Widget child,
}) extends StatefulWidget {
  @override
  State<MultiCrossFader> createState() => _MultiCrossFaderState();
}

class _MultiCrossFaderState extends State<MultiCrossFader> {
  late Widget _first, _second;
  CrossFadeState _fadeState = CrossFadeState.showFirst;

  @override
  void initState() {
    super.initState();
    _first = widget.child;
    _second = const SizedBox();
  }

  @override
  void didUpdateWidget(covariant MultiCrossFader oldWidget) {
    super.didUpdateWidget(oldWidget);
    final shouldCross = widget.shouldCross?.call(oldWidget, widget) ?? (oldWidget.child == _first);
    if (shouldCross) {
      _second = widget.child;
      _fadeState = CrossFadeState.showSecond;
    } else {
      _first = widget.child;
      _fadeState = CrossFadeState.showFirst;
    }
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedCrossFade(
      firstChild: _first,
      secondChild: _second,
      firstCurve: widget.fadeCurve,
      secondCurve: widget.fadeCurve,
      sizeCurve: widget.sizeCurve,
      alignment: widget.alignment,
      crossFadeState: _fadeState,
      duration: widget.duration,
      reverseDuration: widget.duration,
      layoutBuilder: widget.layoutBuilder,
    );
  }
}
