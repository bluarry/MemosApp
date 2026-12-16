import 'package:flutter/material.dart';

import 'style.dart';

class QuickActions extends StatelessWidget {
  const QuickActions({
    super.key,
    required this.expanded,
    required this.searching,
    required this.onExpandedChanged,
    required this.onNewMemo,
    required this.onSearch,
    required this.onSettings,
  });

  final bool expanded;
  final bool searching;
  final ValueChanged<bool> onExpandedChanged;
  final VoidCallback onNewMemo;
  final VoidCallback onSearch;
  final VoidCallback onSettings;

  @override
  Widget build(BuildContext context) {
    const spacing = 8.0;
    const buttonSize = 56.0;
    final closeLabel = tr(context, '收起快捷操作', 'Close quick actions');

    Widget button(IconData icon, String label, VoidCallback onPressed) =>
        SizedBox.square(
          dimension: buttonSize,
          child: FloatingActionButton(
            heroTag: null,
            tooltip: label,
            onPressed: onPressed,
            child: Icon(icon),
          ),
        );

    void select(VoidCallback action) {
      onExpandedChanged(false);
      action();
    }

    return PopScope(
      canPop: !expanded,
      onPopInvokedWithResult: (didPop, _) {
        if (expanded && !didPop) onExpandedChanged(false);
      },
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (expanded)
            ModalBarrier(
              semanticsLabel: closeLabel,
              onDismiss: () => onExpandedChanged(false),
            ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Align(
              alignment: AlignmentDirectional.bottomEnd,
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final buttons = [
                    if (expanded) ...[
                      button(
                        Icons.tune_rounded,
                        tr(context, '设置', 'Settings'),
                        () => select(onSettings),
                      ),
                      button(
                        searching
                            ? Icons.search_off_rounded
                            : Icons.search_rounded,
                        searching
                            ? tr(context, '关闭搜索', 'Close search')
                            : tr(context, '搜索', 'Search'),
                        () => select(onSearch),
                      ),
                      button(
                        Icons.note_add_outlined,
                        tr(context, '新笔记', 'New memo'),
                        () => select(onNewMemo),
                      ),
                    ],
                    button(
                      expanded ? Icons.close_rounded : Icons.add_rounded,
                      expanded
                          ? closeLabel
                          : tr(context, '快捷操作', 'Quick actions'),
                      () => onExpandedChanged(!expanded),
                    ),
                  ];
                  final fitsVertically =
                      constraints.maxHeight >=
                      buttons.length * buttonSize +
                          (buttons.length - 1) * spacing;
                  return SingleChildScrollView(
                    reverse: true,
                    child: Wrap(
                      direction: fitsVertically
                          ? Axis.vertical
                          : Axis.horizontal,
                      alignment: WrapAlignment.end,
                      spacing: spacing,
                      runSpacing: spacing,
                      children: buttons,
                    ),
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }
}
