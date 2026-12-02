import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

final themePreferencesProvider = Provider<SharedPreferences?>(
  (ref) => null,
  dependencies: const [],
);

class AppDarkMode extends Notifier<bool> {
  static const _key = 'cashradar.dark_mode';

  @override
  bool build() => ref.watch(themePreferencesProvider)?.getBool(_key) ?? false;

  Future<void> toggle() async {
    final next = !state;
    state = next;
    try {
      await ref.read(themePreferencesProvider)?.setBool(_key, next);
    } on Exception {
      // Keep the selected theme for this session if storage is unavailable.
    }
  }
}

final appDarkModeProvider = NotifierProvider<AppDarkMode, bool>(
  AppDarkMode.new,
  dependencies: [themePreferencesProvider],
);
