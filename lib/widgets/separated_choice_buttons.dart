import 'package:flutter/material.dart';
import '../themes/memorize_identity.dart';

class SeparatedChoiceButtons<T> extends StatelessWidget {
  const SeparatedChoiceButtons({
    super.key,
    required this.segments,
    required this.selected,
    required this.onSelectionChanged,
    this.expandedInsets,
    this.showSelectedIcon = true,
    this.emptySelectionAllowed = false,
  });
  final List<ButtonSegment<T>> segments;
  final Set<T> selected;
  final ValueChanged<Set<T>>? onSelectionChanged;
  final EdgeInsets? expandedInsets;
  final bool showSelectedIcon;
  final bool emptySelectionAllowed;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final identity = MemorizeIdentity.of(Theme.of(context));
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final stacked = width < segments.length * 72;
        final buttonWidth =
            stacked
                ? width
                : (width - (segments.length - 1) * 8) / segments.length;
        return Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final segment in segments)
              SizedBox(
                width: buttonWidth,
                child: OutlinedButton(
                  onPressed:
                      onSelectionChanged == null || !segment.enabled
                          ? null
                          : () {
                            if (selected.contains(segment.value)) {
                              if (emptySelectionAllowed) {
                                onSelectionChanged!(<T>{});
                              }
                            } else {
                              onSelectionChanged!({segment.value});
                            }
                          },
                  style: OutlinedButton.styleFrom(
                    backgroundColor:
                        selected.contains(segment.value)
                            ? identity.softInfo
                            : identity.surface,
                    foregroundColor:
                        selected.contains(segment.value)
                            ? identity.ink
                            : colors.onSurface,
                    side: BorderSide(
                      color:
                          selected.contains(segment.value)
                              ? identity.primaryAction
                              : colors.outlineVariant,
                    ),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 12,
                    ),
                    shape: const StadiumBorder(),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (showSelectedIcon && segment.icon != null) ...[
                        segment.icon!,
                        const SizedBox(width: 6),
                      ],
                      Flexible(child: segment.label ?? const SizedBox.shrink()),
                    ],
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}
