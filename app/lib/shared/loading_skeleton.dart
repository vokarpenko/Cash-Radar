import 'package:flutter/material.dart';

class SkeletonLine extends StatelessWidget {
  const SkeletonLine({
    super.key,
    this.width = double.infinity,
    this.height = 12,
  });

  final double width;
  final double height;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      label: 'Загрузка',
      child: Container(
        width: width,
        height: height,
        decoration: BoxDecoration(
          color: Color.alphaBlend(
            scheme.onSurface.withValues(alpha: .10),
            scheme.surface,
          ),
          borderRadius: BorderRadius.circular(height / 2),
        ),
      ),
    );
  }
}

class SkeletonField extends StatelessWidget {
  const SkeletonField({super.key});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      label: 'Загрузка поля',
      child: ExcludeSemantics(
        child: Container(
          height: 56,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration: BoxDecoration(
            border: Border.all(color: scheme.outlineVariant),
            borderRadius: BorderRadius.circular(14),
          ),
          child: const Row(
            children: [
              Expanded(
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: SkeletonLine(width: 140, height: 14),
                ),
              ),
              SizedBox(width: 16),
              SkeletonLine(width: 18, height: 10),
            ],
          ),
        ),
      ),
    );
  }
}

class SkeletonList extends StatelessWidget {
  const SkeletonList({super.key, this.count = 3, this.card = true});

  final int count;
  final bool card;

  @override
  Widget build(BuildContext context) => Semantics(
    label: 'Загрузка данных',
    child: ExcludeSemantics(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var index = 0; index < count; index++)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: DecoratedBox(
                decoration: card
                    ? BoxDecoration(
                        color: Theme.of(context).colorScheme.surface,
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(
                          color: Theme.of(context).colorScheme.outlineVariant,
                        ),
                      )
                    : const BoxDecoration(),
                child: const Padding(
                  padding: EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SkeletonLine(width: 180, height: 15),
                      SizedBox(height: 10),
                      SkeletonLine(width: 110),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    ),
  );
}
