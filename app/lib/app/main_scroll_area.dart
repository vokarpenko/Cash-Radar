import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

/// Lets wheel events over the empty margins scroll the current main page.
class MainScrollArea extends StatefulWidget {
  const MainScrollArea({super.key, required this.child});
  final Widget child;

  static ScrollController? controllerOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_ScrollScope>()?.controller;

  @override
  State<MainScrollArea> createState() => _MainScrollAreaState();
}

class _MainScrollAreaState extends State<MainScrollArea> {
  final _controller = ScrollController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _onPointerSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent ||
        event.scrollDelta.dy == 0 ||
        _controller.positions.length != 1) {
      return;
    }
    final position = _controller.position;
    if (!position.hasContentDimensions ||
        (event.scrollDelta.dy < 0 &&
            position.pixels <= position.minScrollExtent) ||
        (event.scrollDelta.dy > 0 &&
            position.pixels >= position.maxScrollExtent)) {
      return;
    }
    GestureBinding.instance.pointerSignalResolver.register(event, (event) {
      if (mounted && _controller.positions.length == 1) {
        _controller.position.pointerScroll(
          (event as PointerScrollEvent).scrollDelta.dy,
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) => _ScrollScope(
    controller: _controller,
    child: Listener(
      behavior: HitTestBehavior.opaque,
      onPointerSignal: _onPointerSignal,
      child: widget.child,
    ),
  );
}

class _ScrollScope extends InheritedWidget {
  const _ScrollScope({required this.controller, required super.child});
  final ScrollController controller;

  @override
  bool updateShouldNotify(_ScrollScope oldWidget) =>
      controller != oldWidget.controller;
}
