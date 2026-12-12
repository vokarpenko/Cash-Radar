import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

final tabStorageProvider = Provider(
  (ref) => PageStorageBucket(),
  dependencies: const [],
);

/// Each route has its own PageStorage by default. Share one across the main
/// tabs for the lifetime of the signed-in session.
class TabStorage extends ConsumerWidget {
  const TabStorage({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bucket = ref.watch(tabStorageProvider);
    return PageStorage(key: ObjectKey(bucket), bucket: bucket, child: child);
  }
}

/// Keeps one set of controls per tab, independently of its scroll position.
T tabControls<T extends Object>(BuildContext context, T Function() create) {
  final storage = PageStorage.of(context);
  final saved = storage.readState(context, identifier: T);
  if (saved is T) return saved;
  final controls = create();
  storage.writeState(context, controls, identifier: T);
  return controls;
}
