import 'package:flutter/cupertino.dart' show CupertinoIcons, IconData;

const desktopBreakpoint = 768.0;

enum AppTab {
  dashboard('/dashboard', 'Обзор', CupertinoIcons.square_grid_2x2),
  accounts('/accounts', 'Счета', CupertinoIcons.creditcard),
  transactions('/transactions', 'Операции', CupertinoIcons.doc_text),
  analytics('/analytics', 'Аналитика', CupertinoIcons.chart_pie),
  imports('/imports', 'Импорт', CupertinoIcons.tray_arrow_up);

  const AppTab(this.path, this.label, this.icon);
  final String path;
  final String label;
  final IconData icon;
}
