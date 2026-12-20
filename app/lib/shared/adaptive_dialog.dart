import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Controller shared by the sheet and its primary scrollable content.
class ActionSheetScroll extends InheritedWidget {
  const ActionSheetScroll({
    required this.controller,
    required super.child,
    super.key,
  });
  final ScrollController controller;

  static ScrollController? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<ActionSheetScroll>()
      ?.controller;

  @override
  bool updateShouldNotify(ActionSheetScroll oldWidget) =>
      controller != oldWidget.controller;
}

/// Shows action forms as an expandable full-width sheet on narrow screens.
Future<T?> showAdaptiveAction<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool singleStop = false,
  double initialSize = .68,
}) {
  assert(initialSize > .32 && initialSize < .96);
  if (MediaQuery.sizeOf(context).width >= 560) {
    return showDialog<T>(context: context, builder: builder);
  }
  return showModalBottomSheet<T>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    enableDrag: false,
    backgroundColor: Colors.transparent,
    builder: (_) => _ExpandableActionSheet(
      builder: builder,
      singleStop: singleStop,
      initialSize: initialSize,
    ),
  );
}

/// The same presentation as [showAdaptiveAction] for URL-addressable tools.
class AdaptiveActionPage extends Page<void> {
  const AdaptiveActionPage({
    required super.key,
    required this.child,
    this.singleStop = false,
  });
  final bool singleStop;
  final Widget child;

  @override
  Route<void> createRoute(BuildContext context) {
    if (MediaQuery.sizeOf(context).width >= 560) {
      return DialogRoute<void>(
        context: context,
        settings: this,
        builder: (_) => child,
      );
    }
    return ModalBottomSheetRoute<void>(
      settings: this,
      isScrollControlled: true,
      enableDrag: false,
      backgroundColor: Colors.transparent,
      barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
      builder: (_) =>
          _ExpandableActionSheet(builder: (_) => child, singleStop: singleStop),
    );
  }
}

/// Keeps the actions visible on tall dialogs and makes the whole form
/// scrollable when the keyboard or a short window leaves little room.
class AdaptiveFormDialog extends StatelessWidget {
  const AdaptiveFormDialog({
    required this.title,
    required this.width,
    required this.body,
    required this.actions,
    this.pinActionsToBottom = false,
    super.key,
  });

  final Widget title, body;
  final double width;
  final List<Widget> actions;
  final bool pinActionsToBottom;

  @override
  Widget build(BuildContext context) {
    final controller = ActionSheetScroll.maybeOf(context);
    final media = MediaQuery.of(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final available = constraints.maxHeight - media.viewInsets.vertical;
        final largeText = media.textScaler.scale(16) > 24;
        final compact = available < (largeText ? 420 : 240);
        final physics = controller == null
            ? null
            : const AlwaysScrollableScrollPhysics();
        if (pinActionsToBottom && controller != null && !compact) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 8, 16, 12),
                child: DefaultTextStyle.merge(
                  style: Theme.of(context).textTheme.titleLarge,
                  child: title,
                ),
              ),
              Expanded(
                child: SingleChildScrollView(
                  controller: controller,
                  physics: physics,
                  padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
                  child: body,
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 8, 24, 20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: actions,
                ),
              ),
            ],
          );
        }
        if (!compact) {
          return AlertDialog(
            title: title,
            content: SizedBox(
              width: width,
              child: SingleChildScrollView(
                controller: controller,
                physics: physics,
                padding: const EdgeInsets.only(top: 8),
                child: body,
              ),
            ),
            actions: actions,
          );
        }
        return Dialog(
          insetPadding: controller == null
              ? const EdgeInsets.symmetric(horizontal: 16, vertical: 8)
              : EdgeInsets.zero,
          child: SizedBox(
            width: width,
            child: SingleChildScrollView(
              controller: controller,
              physics: physics,
              padding: const EdgeInsets.fromLTRB(24, 16, 24, 16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  DefaultTextStyle.merge(
                    style: Theme.of(context).textTheme.titleLarge,
                    child: title,
                  ),
                  const SizedBox(height: 16),
                  body,
                  const SizedBox(height: 12),
                  OverflowBar(
                    alignment: MainAxisAlignment.end,
                    overflowAlignment: OverflowBarAlignment.end,
                    spacing: 8,
                    children: actions,
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _ExpandableActionSheet extends StatefulWidget {
  const _ExpandableActionSheet({
    required this.builder,
    required this.singleStop,
    this.initialSize = .68,
  });
  final bool singleStop;
  final double initialSize;
  final WidgetBuilder builder;

  @override
  State<_ExpandableActionSheet> createState() => _ExpandableActionSheetState();
}

class _ExpandableActionSheetState extends State<_ExpandableActionSheet> {
  final _sheet = DraggableScrollableController();
  double _headerDrag = 0;

  @override
  void dispose() {
    _sheet.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final theme = Theme.of(context);
    return AnimatedPadding(
      duration: const Duration(milliseconds: 150),
      padding: EdgeInsets.only(bottom: media.viewInsets.bottom),
      child: MediaQuery.removeViewInsets(
        context: context,
        removeBottom: true,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final height = math.max(1.0, constraints.maxHeight);
            final compact = height < 360;
            // A single stop lets a drag at the top of the list dismiss the
            // sheet directly, without landing on an intermediate snap size.
            final single = widget.singleStop;
            final max = compact ? 1.0 : .96;
            final initial = widget.initialSize;
            final min = compact
                ? 1.0
                : single
                ? max - 144 / height
                : .32;
            return DraggableScrollableSheet(
              controller: _sheet,
              minChildSize: min,
              initialChildSize: compact || single ? max : initial,
              maxChildSize: max,
              expand: false,
              snap: !compact,
              snapSizes: compact || single ? null : [initial],
              builder: (context, scrollController) {
                Widget draggable(Widget child) => GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onVerticalDragStart: (_) => _headerDrag = 0,
                  onVerticalDragUpdate: (details) {
                    _headerDrag += details.delta.dy;
                    if (!compact && _sheet.isAttached) {
                      _sheet.jumpTo(
                        (_sheet.size - details.delta.dy / height).clamp(
                          min,
                          max,
                        ),
                      );
                    }
                  },
                  onVerticalDragEnd: (details) {
                    if (ModalRoute.of(context)?.isCurrent != true) return;
                    final velocity = details.velocity.pixelsPerSecond.dy;
                    if (single && (_headerDrag >= 72 || velocity > 600)) {
                      Navigator.of(context).maybePop();
                      return;
                    }
                    if (compact || !_sheet.isAttached) return;
                    if (!single && _sheet.size <= min + .03 && velocity > 0) {
                      Navigator.of(context).maybePop();
                      return;
                    }
                    final target = single || _sheet.size > (initial + max) / 2
                        ? max
                        : initial;
                    _sheet.animateTo(
                      target,
                      duration: const Duration(milliseconds: 200),
                      curve: Curves.easeOut,
                    );
                  },
                  child: child,
                );
                final handle = SizedBox(
                  key: const ValueKey('action-sheet-handle'),
                  height: 32,
                  width: double.infinity,
                  child: Center(
                    child: Container(
                      width: 36,
                      height: 4,
                      decoration: BoxDecoration(
                        color: theme.colorScheme.onSurfaceVariant.withValues(
                          alpha: .5,
                        ),
                        borderRadius: BorderRadius.circular(4),
                      ),
                    ),
                  ),
                );
                final content = Material(
                  color: theme.colorScheme.surface,
                  clipBehavior: Clip.antiAlias,
                  borderRadius: const BorderRadius.vertical(
                    top: Radius.circular(24),
                  ),
                  child: SafeArea(
                    top: false,
                    child: Column(
                      children: [
                        if (!compact) single ? handle : draggable(handle),
                        Expanded(
                          key: const ValueKey('action-sheet-content'),
                          child: ActionSheetScroll(
                            controller: scrollController,
                            child: Theme(
                              data: theme.copyWith(
                                dialogTheme: theme.dialogTheme.copyWith(
                                  insetPadding: EdgeInsets.zero,
                                  alignment: Alignment.topCenter,
                                  constraints: BoxConstraints.tightFor(
                                    width: media.size.width,
                                  ),
                                  elevation: 0,
                                  shape: const RoundedRectangleBorder(),
                                ),
                              ),
                              child: Builder(builder: widget.builder),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                );
                return single ? draggable(content) : content;
              },
            );
          },
        ),
      ),
    );
  }
}
