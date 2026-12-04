import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

bool get isNativeMobile =>
    !kIsWeb &&
    (defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS);

/// Wait for every refresh, including failures shown by the affected providers.
Future<void> waitForRefresh(Iterable<Future<dynamic>> requests) async {
  await Future.wait(
    requests.map((request) async {
      try {
        await request;
      } catch (_) {
        // Provider error states retain their own retry controls.
      }
    }),
  );
}

class MobileRefresh extends StatelessWidget {
  const MobileRefresh({
    required this.onRefresh,
    required this.child,
    super.key,
  });
  final Future<void> Function() onRefresh;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!isNativeMobile) return child;
    final behavior = ScrollConfiguration.of(context);
    return RefreshIndicator(
      onRefresh: onRefresh,
      child: ScrollConfiguration(
        behavior: behavior.copyWith(
          physics: AlwaysScrollableScrollPhysics(
            parent: behavior.getScrollPhysics(context),
          ),
        ),
        child: child,
      ),
    );
  }
}
