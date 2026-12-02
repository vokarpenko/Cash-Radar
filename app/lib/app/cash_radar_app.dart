import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'router.dart';
import 'app_theme.dart';
import 'theme_preference.dart';

class CashRadarRouterApp extends ConsumerWidget {
  const CashRadarRouterApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) => MaterialApp.router(
    title: 'CashRadar',
    locale: const Locale('ru'),
    supportedLocales: const [Locale('ru')],
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    debugShowCheckedModeBanner: false,
    theme: buildAppTheme(Brightness.light),
    darkTheme: buildAppTheme(Brightness.dark),
    themeMode: ref.watch(appDarkModeProvider)
        ? ThemeMode.dark
        : ThemeMode.light,
    routerConfig: ref.watch(routerProvider),
  );
}
