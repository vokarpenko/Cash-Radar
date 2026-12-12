import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

/// Lets wheel events over the empty margins scroll the current main page.
class MainScrollArea extends StatefulWidget {
  const MainScrollArea({super.key, required this.child});
  final Widget child;

  static ScrollController? controllerOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_ScrollScope>()?.controller;

  // With extendBody, Scaffold includes the entire floating bar and the
  // system gesture inset in the body's bottom padding.
  static double bottomSpacing(BuildContext context) {
    final bottom = MediaQuery.paddingOf(context).bottom;
    return bottom > 0 ? bottom + 20 : 16;
  }

  @override
  State<MainScrollArea> createState() => MainScrollAreaState();
}

class MainScrollAreaState extends State<MainScrollArea> {
  final _controller = ScrollController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void scrollToStart() {
    if (_controller.positions.length != 1) return;
    final position = _controller.position;
    position.animateTo(
      position.minScrollExtent,
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeOutCubic,
    );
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
