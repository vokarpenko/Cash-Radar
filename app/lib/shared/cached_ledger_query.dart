import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

class CachedLedgerQuery<T> extends AsyncNotifier<T> {
  CachedLedgerQuery(this._watchLoader);

  static const _freshFor = Duration(minutes: 2);
  static const _keepWhileIdle = Duration(minutes: 10);

  final Future<T> Function() Function(Ref) _watchLoader;

  @override
  Future<T> build() async {
    final queryRef = ref;
    final load = _watchLoader(queryRef);
    Timer? freshnessTimer;
    Timer? idleTimer;
    var disposed = false;
    var stale = false;
    var refreshing = false;
    queryRef.onDispose(() {
      disposed = true;
      freshnessTimer?.cancel();
      idleTimer?.cancel();
    });

    final initial = await load();
    if (disposed) return initial;

    final keepAlive = queryRef.keepAlive();

    void markFresh() {
      stale = false;
      freshnessTimer?.cancel();
      freshnessTimer = Timer(_freshFor, () => stale = true);
    }

    void startIdleTimer() {
      idleTimer = Timer(_keepWhileIdle, keepAlive.close);
    }

    void onListen() {
      if (queryRef.isPaused) return;
      idleTimer?.cancel();
      if (!stale || refreshing) return;
      refreshing = true;
      // Listeners can be added while Flutter is building the next screen.
      unawaited(
        Future<void>.microtask(() async {
          try {
            if (disposed || queryRef.isPaused) return;
            final result = await AsyncValue.guard(load);
            // Keep the last successful value after a failed background refresh.
            if (!disposed && result is AsyncData<T>) {
              markFresh();
              state = result;
            }
          } finally {
            refreshing = false;
          }
        }),
      );
    }

    markFresh();
    queryRef.onAddListener(onListen);
    queryRef.onResume(onListen);
    queryRef.onCancel(startIdleTimer);
    if (queryRef.isPaused) startIdleTimer();
    return initial;
  }
}
