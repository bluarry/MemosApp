import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../data/notebook.dart';

const quickActionsClearance = 72.0;
const notebookListPhysics = ClampingScrollPhysics(
  parent: AlwaysScrollableScrollPhysics(),
);

class FnOsMobileInsets extends StatelessWidget {
  const FnOsMobileInsets({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (defaultTargetPlatform != TargetPlatform.android &&
        defaultTargetPlatform != TargetPlatform.iOS) {
      return child;
    }
    final media = MediaQuery.of(context);
    // The fnOS WebView can draw behind the status bar and report zero inset.
    // With a 56 px toolbar, this fallback centers the title near its controls.
    const statusBarFallback = 38.0;
    return MediaQuery(
      data: media.copyWith(
        padding: media.padding.copyWith(
          top: math.max(media.padding.top, statusBarFallback),
        ),
        viewPadding: media.viewPadding.copyWith(
          top: math.max(media.viewPadding.top, statusBarFallback),
        ),
      ),
      child: child,
    );
  }
}

String tr(BuildContext context, String zh, String en) =>
    Localizations.localeOf(context).languageCode == 'zh' ? zh : en;

extension NotebookTabDisplay on NotebookTab {
  String label(BuildContext context) => switch (this) {
    NotebookTab.timeline => tr(context, '时间线', 'Timeline'),
    NotebookTab.tags => tr(context, '标签', 'Tags'),
    NotebookTab.archive => tr(context, '归档', 'Archive'),
    NotebookTab.explore => tr(context, '发现', 'Explore'),
    NotebookTab.attachments => tr(context, '附件', 'Files'),
  };

  IconData get icon => switch (this) {
    NotebookTab.timeline => Icons.view_agenda_outlined,
    NotebookTab.tags => Icons.tag_outlined,
    NotebookTab.archive => Icons.archive_outlined,
    NotebookTab.explore => Icons.explore_outlined,
    NotebookTab.attachments => Icons.folder_outlined,
  };

  IconData get selectedIcon => switch (this) {
    NotebookTab.timeline => Icons.view_agenda_rounded,
    NotebookTab.tags => Icons.tag_rounded,
    NotebookTab.archive => Icons.archive_rounded,
    NotebookTab.explore => Icons.explore_rounded,
    NotebookTab.attachments => Icons.folder_rounded,
  };
}

ThemeData notebookTheme(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  final colors = ColorScheme.fromSeed(
    seedColor: const Color(0xff067a3d),
    brightness: brightness,
    surface: dark ? const Color(0xff202322) : const Color(0xffffffff),
    primary: dark ? const Color(0xff85d7a1) : const Color(0xff067a3d),
  );
  return ThemeData(
    useMaterial3: true,
    colorScheme: colors,
    scaffoldBackgroundColor: dark
        ? const Color(0xff141715)
        : const Color(0xffededed),
    appBarTheme: AppBarTheme(
      backgroundColor: colors.surface,
      scrolledUnderElevation: 0,
    ),
    cardTheme: CardThemeData(
      margin: EdgeInsets.zero,
      elevation: .6,
      shadowColor: Colors.black26,
      surfaceTintColor: Colors.transparent,
      color: colors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(color: colors.outlineVariant.withValues(alpha: .20)),
      ),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: colors.surface,
      indicatorColor: colors.secondaryContainer,
      elevation: 0,
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: colors.surface,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(9),
        borderSide: BorderSide.none,
      ),
    ),
    dividerTheme: DividerThemeData(
      color: colors.outlineVariant.withValues(alpha: .5),
    ),
  );
}

String visibilityLabel(BuildContext context, String visibility) =>
    switch (visibility) {
      'PUBLIC' => tr(context, '公开', 'Public'),
      'PROTECTED' => tr(context, '登录用户', 'Signed-in users'),
      'SPACE' => tr(context, '空间', 'Space'),
      _ => tr(context, '私密', 'Private'),
    };

void notice(BuildContext context, String message) {
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
}
