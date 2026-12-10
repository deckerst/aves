import 'dart:async';
import 'dart:math';

import 'package:aves/widgets/common/basic/draggable_scrollbar/notifications.dart';
import 'package:material_ui/material_ui.dart';

// wrap child so that it slides off screen from the bottom when scrolling
class const FloatingBottomBar({
  super.key,
  required final ScrollController? scrollController,
  // enabled if `scrollEvents` are provided
  required final Stream<DraggableScrollbarEvent>? scrollEvents,
  required final double childHeight,
  required final Widget child,
}) extends StatefulWidget {
  @override
  State<FloatingBottomBar> createState() => _FloatingBottomBarState();
}

class _FloatingBottomBarState extends State<FloatingBottomBar> with SingleTickerProviderStateMixin {
  final Set<StreamSubscription> _subscriptions = {};
  late AnimationController _controller;
  late CurvedAnimation _animation;
  late Animation<Offset> _offset;
  double? _lastOffset;
  bool _isDragging = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      duration: const Duration(milliseconds: 200),
      vsync: this,
    );
    _animation = CurvedAnimation(
      parent: _controller,
      curve: Curves.linear,
    );
    _offset =
        Tween<Offset>(
          begin: const Offset(0, 0),
          end: const Offset(0, 1),
        ).animate(_animation)..addListener(() {
          if (!mounted) return;
          setState(() {});
        });
    _registerWidget(widget);
  }

  @override
  void didUpdateWidget(covariant FloatingBottomBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    _unregisterWidget(oldWidget);
    _registerWidget(widget);

    if (widget.scrollEvents == null) {
      // reset position to pinned
      _controller.reverse();
    }
  }

  @override
  void dispose() {
    _unregisterWidget(widget);
    _animation.dispose();
    _controller.dispose();
    super.dispose();
  }

  void _registerWidget(FloatingBottomBar widget) {
    _lastOffset = null;
    final scrollEvents = widget.scrollEvents;
    if (scrollEvents != null) {
      widget.scrollController?.addListener(_onScrollChanged);
      _subscriptions.add(scrollEvents.listen(_onDraggableScrollBarEvent));
    }
  }

  void _unregisterWidget(FloatingBottomBar widget) {
    widget.scrollController?.removeListener(_onScrollChanged);
    _subscriptions
      ..forEach((sub) => sub.cancel())
      ..clear();
  }

  @override
  Widget build(BuildContext context) {
    return SlideTransition(
      position: _offset,
      child: widget.child,
    );
  }

  void _onScrollChanged() {
    final scrollController = widget.scrollController;
    if (scrollController == null) return;

    final offset = scrollController.offset;
    final delta = offset - (_lastOffset ?? offset);
    _lastOffset = offset;

    double? newValue;
    final childHeight = widget.childHeight;
    final after = scrollController.position.extentAfter;
    if (after < childHeight && delta > 0) {
      newValue = min(_controller.value, after / childHeight);
    } else if (!_isDragging || delta > 0) {
      newValue = _controller.value + delta / childHeight;
    }
    if (newValue != null) {
      _controller.value = newValue.clamp(0.0, 1.0);
    }
  }

  void _onDraggableScrollBarEvent(DraggableScrollbarEvent event) {
    switch (event) {
      case .dragStart:
        _isDragging = true;
      case .dragEnd:
        _isDragging = false;
    }
  }
}
