import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:intl/intl.dart';

import 'data/memo.dart';
import 'data/memos_api.dart';
import 'data/notebook.dart';
import 'ui/attachment_library.dart';
import 'ui/editor.dart';
import 'ui/explore.dart';
import 'ui/memo_card.dart';
import 'ui/moment_profile.dart';
import 'ui/moments.dart';
import 'ui/quick_actions.dart';
import 'ui/settings.dart';
import 'ui/style.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const MoeMemos());
}

class MoeMemos extends StatefulWidget {
  const MoeMemos({super.key});
  @override
  State<MoeMemos> createState() => _MoeMemosState();
}

class _MoeMemosState extends State<MoeMemos> {
  static const _fnosWeb = kIsWeb && bool.fromEnvironment('FNOS_GATEWAY');
  late Future<Notebook> _notebook = Notebook.open();

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Memos',
    debugShowCheckedModeBanner: false,
    theme: notebookTheme(Brightness.light),
    darkTheme: notebookTheme(Brightness.dark),
    supportedLocales: const [Locale('en'), Locale('zh')],
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    builder: _fnosWeb
        ? (context, child) => FnOsMobileInsets(child: child!)
        : null,
    home: FutureBuilder<Notebook>(
      future: _notebook,
      builder: (context, snapshot) {
        if (snapshot.hasData) return NotebookHome(book: snapshot.requireData);
        final errorCode = switch (snapshot.error) {
          PlatformException(:final code) => code,
          final Object error => error.runtimeType.toString(),
          null => null,
        };
        return Scaffold(
          body: Center(
            child: snapshot.hasError
                ? Column(
                    mainAxisSize: MainAxisSize.min,
                    spacing: 16,
                    children: [
                      Text(tr(context, '无法打开笔记本', 'Could not open notebook')),
                      if (errorCode != null) Text(errorCode),
                      FilledButton(
                        onPressed: () =>
                            setState(() => _notebook = Notebook.open()),
                        child: Text(tr(context, '重试', 'Try again')),
                      ),
                    ],
                  )
                : const CircularProgressIndicator(),
          ),
        );
      },
    ),
  );
}

class NotebookHome extends StatefulWidget {
  const NotebookHome({super.key, required this.book});
  final Notebook book;
  @override
  State<NotebookHome> createState() => _NotebookHomeState();
}

class _NotebookHomeState extends State<NotebookHome>
    with WidgetsBindingObserver {
  static const _shareChannel = MethodChannel('moe_memos/share');
  Notebook get book => widget.book;
  final _search = TextEditingController();
  late NotebookTab _tab;
  String? _tag;
  String? _lastScope;
  DateTime? _day;
  bool _searching = false;
  bool _quickActionsOpen = false;
  bool _receiving = false;
  bool _savedMoments = false;
  MemosApi? _momentsApi;
  Future<bool>? _momentsSupported;

  @override
  void initState() {
    super.initState();
    _lastScope = book.scope;
    _momentsApi = book.api;
    _momentsSupported = _momentsApi?.supportsMoments();
    _tab = book.navigationTabs.first;
    book.addListener(_notebookChanged);
    WidgetsBinding.instance.addObserver(this);
    _shareChannel.setMethodCallHandler((_) async {
      await _receiveShare();
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _receiveShare());
  }

  void _notebookChanged() {
    final tabs = book.navigationTabs;
    final scopeChanged = _lastScope != book.scope;
    _lastScope = book.scope;
    if (_momentsApi != book.api || scopeChanged) {
      setState(() {
        _momentsApi = book.api;
        _momentsSupported = _momentsApi?.supportsMoments();
        _savedMoments = false;
      });
    }
    if (!tabs.contains(_tab)) {
      _select(tabs.first);
    } else if (scopeChanged) {
      _select(_tab == NotebookTab.explore ? _tab : tabs.first);
    }
    if (scopeChanged && book.account != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _receiveShare());
    }
  }

  Future<void> _receiveShare() async {
    if (!mounted ||
        book.account == null ||
        _receiving ||
        ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    _receiving = true;
    try {
      final data = await _shareChannel.invokeMapMethod<String, dynamic>('take');
      if (!mounted || data == null) return;
      final files = (data['files'] as List? ?? [])
          .cast<Map>()
          .map(
            (item) => PickedAttachment(
              item['name'] as String,
              item['path'] as String,
            ),
          )
          .toList();
      final text = data['text'] as String?;
      if ((text == null || text.isEmpty) && files.isEmpty) {
        notice(
          context,
          tr(
            context,
            '无法导入分享内容。单个附件最大 24 MB。',
            'Could not import shared content. Each file must be 24 MB or smaller.',
          ),
        );
        return;
      }
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) =>
              MemoEditor(book: book, sharedText: text, sharedFiles: files),
        ),
      );
      await _shareChannel.invokeMethod<void>(
        'release',
        files.map((file) => file.path).toList(),
      );
      _receiving = false;
      if (mounted) unawaited(_receiveShare());
    } on MissingPluginException {
      // Share intake is provided by the Android host.
    } finally {
      _receiving = false;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(book.sync());
      unawaited(_receiveShare());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _shareChannel.setMethodCallHandler(null);
    book.removeListener(_notebookChanged);
    _search.dispose();
    super.dispose();
  }

  void _select(NotebookTab tab, {String? tag}) {
    _search.clear();
    setState(() {
      _tab = tab;
      _tag = tag;
      _day = null;
      _searching = false;
      _quickActionsOpen = false;
    });
  }

  void _toggleSearch() {
    setState(() {
      _searching = !_searching;
      if (!_searching) _search.clear();
    });
  }

  Future<void> _openSettings() => Navigator.of(
    context,
  ).push<void>(MaterialPageRoute(builder: (_) => NotebookSettings(book: book)));

  void _setQuickActionsOpen(bool open) {
    if (open) FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _quickActionsOpen = open);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: book,
    builder: (context, _) {
      final account = book.account;
      if (account == null) return NotebookConnectionSetup(book: book);
      final colors = Theme.of(context).colorScheme;
      final tabs = book.navigationTabs;
      final active = book.memos
          .where(
            (memo) => !memo.deleted && !memo.archived && memo.parent == null,
          )
          .toList();
      final notebookName = account.label;
      final search = _search.text.trim().toLowerCase();
      final heading = _tab.label(context);
      return Scaffold(
        appBar: AppBar(
          titleSpacing: 20,
          title: Row(
            spacing: 10,
            children: [
              DecoratedBox(
                decoration: BoxDecoration(
                  color: colors.primaryContainer,
                  borderRadius: BorderRadius.circular(13),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(8),
                  child: Icon(
                    Icons.sticky_note_2_outlined,
                    size: 21,
                    color: colors.onPrimaryContainer,
                  ),
                ),
              ),
              const Flexible(
                child: Text(
                  'Memos',
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    letterSpacing: -.65,
                  ),
                ),
              ),
            ],
          ),
        ),
        bottomNavigationBar: tabs.length > 1
            ? Material(
                color: colors.surface,
                child: Center(
                  heightFactor: 1,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 792),
                    child: NavigationBar(
                      selectedIndex: tabs.indexOf(_tab),
                      onDestinationSelected: (index) => _select(tabs[index]),
                      destinations: [
                        for (final tab in tabs)
                          NavigationDestination(
                            icon: Icon(tab.icon),
                            selectedIcon: Icon(tab.selectedIcon),
                            label: tab.label(context),
                          ),
                      ],
                    ),
                  ),
                ),
              )
            : null,
        body: SafeArea(
          top: false,
          bottom: tabs.length == 1,
          child: Stack(
            fit: StackFit.expand,
            children: [
              Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 704),
                  child: Column(
                    children: [
                      if (book.syncing)
                        const LinearProgressIndicator(minHeight: 2),
                      if (_searching)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(20, 8, 20, 4),
                          child: TextField(
                            controller: _search,
                            autofocus: true,
                            onChanged: (_) => setState(() {}),
                            decoration: InputDecoration(
                              prefixIcon: IconButton(
                                tooltip: tr(context, '关闭搜索', 'Close search'),
                                onPressed: _toggleSearch,
                                icon: const Icon(Icons.close_rounded),
                              ),
                              hintText: switch (_tab) {
                                NotebookTab.attachments => tr(
                                  context,
                                  '搜索附件名称或笔记…',
                                  'Search files or memos…',
                                ),
                                NotebookTab.explore => tr(
                                  context,
                                  '搜索发现笔记…',
                                  'Search shared memos…',
                                ),
                                _ => tr(context, '搜索笔记…', 'Search memos…'),
                              },
                              isDense: true,
                            ),
                          ),
                        ),
                      if (book.syncError != null && !book.syncing)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(20, 6, 20, 0),
                          child: Material(
                            color: colors.errorContainer,
                            borderRadius: BorderRadius.circular(16),
                            child: ListTile(
                              dense: true,
                              leading: Icon(
                                Icons.cloud_off_outlined,
                                color: colors.onErrorContainer,
                              ),
                              title: Text(
                                book.needsReconnect
                                    ? tr(
                                        context,
                                        '账号需要重新验证，未同步的修改会保留',
                                        'Verify this account again. Pending changes are kept.',
                                      )
                                    : tr(
                                        context,
                                        '暂时离线，恢复连接后自动同步',
                                        'Offline. Sync will resume automatically.',
                                      ),
                                style: TextStyle(
                                  color: colors.onErrorContainer,
                                ),
                              ),
                              trailing: book.needsReconnect
                                  ? TextButton(
                                      onPressed: () => showNotebookConnection(
                                        context,
                                        book,
                                        existing: account,
                                      ),
                                      child: Text(
                                        tr(context, '重新验证', 'Verify'),
                                      ),
                                    )
                                  : null,
                            ),
                          ),
                        ),
                      Expanded(
                        child: switch (_tab) {
                          NotebookTab.attachments => AttachmentLibrary(
                            key: ValueKey(book.scope),
                            book: book,
                            search: search,
                          ),
                          NotebookTab.explore => ExploreFeed(
                            key: ObjectKey(book.account),
                            book: book,
                            search: search,
                            openSettings: _openSettings,
                          ),
                          NotebookTab.timeline => FutureBuilder<bool>(
                            key: ObjectKey(_momentsApi),
                            future: _momentsSupported,
                            builder: (context, snapshot) => _personalFeed(
                              heading,
                              notebookName,
                              active,
                              search,
                              moments: snapshot.data == true
                                  ? _momentsApi
                                  : null,
                            ),
                          ),
                          _ => _personalFeed(
                            heading,
                            notebookName,
                            active,
                            search,
                          ),
                        },
                      ),
                    ],
                  ),
                ),
              ),
              QuickActions(
                expanded: _quickActionsOpen,
                searching: _searching,
                onExpandedChanged: _setQuickActionsOpen,
                onNewMemo: () => editMemo(context, book),
                onSearch: _toggleSearch,
                onSettings: _openSettings,
              ),
            ],
          ),
        ),
      );
    },
  );

  Widget _personalFeed(
    String heading,
    String notebookName,
    List<Memo> active,
    String search, {
    MemosApi? moments,
  }) {
    final timeline = _tab == NotebookTab.timeline;
    final archived = _tab == NotebookTab.archive;
    final notes =
        (archived || (search.isNotEmpty && book.preferences.searchArchived)
                ? book.memos.where(
                    (memo) =>
                        memo.parent == null &&
                        !memo.deleted &&
                        (!archived || memo.archived),
                  )
                : active)
            .where(
              (memo) =>
                  (_tag == null || memo.tags.contains(_tag)) &&
                  (_day == null ||
                      DateUtils.isSameDay(memo.created.toLocal(), _day)) &&
                  (search.isEmpty ||
                      memo.content.toLowerCase().contains(search) ||
                      memo.tags.any(
                        (tag) => '#${tag.toLowerCase()}'.contains(search),
                      ) ||
                      memo.attachments.any(
                        (file) => file.name.toLowerCase().contains(search),
                      )),
            )
            .toList()
          ..sort(
            (a, b) => a.pinned != b.pinned
                ? (a.pinned ? -1 : 1)
                : b.created.compareTo(a.created),
          );
    final groups = <String, int>{};
    for (final memo in active) {
      for (final tag in memo.tags) {
        groups.update(tag, (count) => count + 1, ifAbsent: () => 1);
      }
    }
    final showTags = _tab == NotebookTab.tags && _tag == null && search.isEmpty;
    final theme = Theme.of(context);
    final locale = Localizations.localeOf(context).toLanguageTag();
    final tags = groups.keys.toList()
      ..sort((a, b) => groups[b]!.compareTo(groups[a]!));
    final message = search.isNotEmpty
        ? tr(context, '没有匹配的笔记', 'No matching memos')
        : archived
        ? tr(context, '归档为空', 'No archived memos')
        : _day != null
        ? tr(context, '这一天没有笔记', 'No memos on this day')
        : showTags
        ? tr(context, '笔记中还没有标签', 'No tags yet')
        : tr(context, '还没有笔记', 'Your notebook is empty');
    final profile = moments == null
        ? null
        : Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              MomentProfileHeader(
                key: ObjectKey(moments),
                api: moments,
                user: moments.account.user,
                fallback: notebookName,
              ),
              MomentsTabs(
                saved: _savedMoments,
                onChanged: (value) => setState(() => _savedMoments = value),
                trailing: _savedMoments
                    ? null
                    : IconButton(
                        tooltip: tr(context, '按日期筛选', 'Filter by date'),
                        icon: const Icon(
                          Icons.calendar_today_outlined,
                          size: 18,
                        ),
                        onPressed: () async {
                          final now = DateTime.now();
                          final first = active.fold<DateTime>(
                            now,
                            (date, memo) =>
                                memo.created.toLocal().isBefore(date)
                                ? memo.created.toLocal()
                                : date,
                          );
                          final last = active.fold<DateTime>(
                            now,
                            (date, memo) => memo.created.toLocal().isAfter(date)
                                ? memo.created.toLocal()
                                : date,
                          );
                          final selected = _day;
                          final day = await showDatePicker(
                            context: context,
                            firstDate: first,
                            lastDate: last,
                            initialDate:
                                selected != null &&
                                    !DateUtils.dateOnly(
                                      selected,
                                    ).isBefore(DateUtils.dateOnly(first)) &&
                                    !DateUtils.dateOnly(
                                      selected,
                                    ).isAfter(DateUtils.dateOnly(last))
                                ? selected
                                : now,
                          );
                          if (day != null && mounted && book.api == moments) {
                            setState(() => _day = day);
                          }
                        },
                      ),
              ),
            ],
          );
    if (moments != null && _savedMoments) {
      return MomentBookmarks(
        key: ObjectKey(moments),
        book: book,
        api: moments,
        header: profile!,
      );
    }
    void selectTag(String tag) {
      if (archived) {
        setState(() => _tag = tag);
      } else {
        _select(
          book.navigationTabs.contains(NotebookTab.tags)
              ? NotebookTab.tags
              : _tab,
          tag: tag,
        );
      }
    }

    final content = CustomScrollView(
      key: PageStorageKey('${_tab.name}-${book.scope}'),
      physics: notebookListPhysics,
      slivers: [
        SliverPadding(
          padding: EdgeInsets.fromLTRB(
            moments == null ? 20 : 12,
            10,
            moments == null ? 20 : 12,
            0,
          ),
          sliver: SliverToBoxAdapter(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (profile != null) ...[
                  profile,
                  if (!_searching)
                    MomentComposer(key: ObjectKey(moments), book: book),
                ] else if (timeline && !_searching) ...[
                  _ActivityPanel(
                    name: notebookName,
                    memos: active,
                    selected: _day,
                    onDay: (day) => setState(
                      () => _day = DateUtils.isSameDay(_day, day) ? null : day,
                    ),
                  ),
                  const SizedBox(height: 23),
                ],
                if (profile == null)
                  Text(
                    heading,
                    style: theme.textTheme.headlineSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                      letterSpacing: -.6,
                    ),
                  ),
                if (_tag != null || _day != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: InputChip(
                      label: Text(
                        _tag == null
                            ? DateFormat.MMMd(locale).format(_day!)
                            : '#$_tag',
                      ),
                      onDeleted: () => setState(() {
                        _tag = null;
                        _day = null;
                      }),
                    ),
                  ),
                const SizedBox(height: 12),
              ],
            ),
          ),
        ),
        if (showTags && tags.isNotEmpty)
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
            sliver: SliverToBoxAdapter(
              child: Wrap(
                spacing: 8,
                runSpacing: 5,
                children: [
                  for (final tag in tags)
                    ActionChip(
                      avatar: const Icon(Icons.tag_rounded, size: 17),
                      label: Text('$tag  ·  ${groups[tag]}'),
                      onPressed: () => _select(NotebookTab.tags, tag: tag),
                    ),
                ],
              ),
            ),
          )
        else if (notes.isEmpty || showTags)
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            sliver: SliverToBoxAdapter(
              child: _Empty(
                icon: archived
                    ? Icons.archive_outlined
                    : showTags
                    ? Icons.tag_rounded
                    : Icons.sticky_note_2_outlined,
                title: message,
                description: showTags
                    ? tr(
                        context,
                        '在笔记里输入 #标签 即可分类。',
                        'Use #tags in a memo to organize it.',
                      )
                    : timeline && search.isEmpty && _day == null
                    ? tr(
                        context,
                        '写下第一个想法，开始你的时间线。',
                        'Write your first thought to start your timeline.',
                      )
                    : null,
              ),
            ),
          )
        else
          SliverPadding(
            padding: EdgeInsets.fromLTRB(
              moments == null ? 20 : 12,
              0,
              moments == null ? 20 : 12,
              20,
            ),
            sliver: SliverList.separated(
              itemCount: notes.length,
              itemBuilder: (context, index) => moments != null
                  ? MomentCard(
                      key: ValueKey(notes[index].id),
                      book: book,
                      api: moments,
                      memo: notes[index],
                      readOnly: false,
                      showPin: true,
                      onTag: selectTag,
                    )
                  : MemoCard(
                      key: ValueKey(notes[index].id),
                      memo: notes[index],
                      book: book,
                      onTag: selectTag,
                    ),
              separatorBuilder: (_, _) => const SizedBox(height: 10),
            ),
          ),
        const SliverToBoxAdapter(
          child: SizedBox(height: quickActionsClearance),
        ),
      ],
    );
    return RefreshIndicator(
      onRefresh: () async {
        if (timeline && moments == null && _momentsApi != null) {
          setState(() => _momentsSupported = _momentsApi?.supportsMoments());
        }
        await book.sync();
      },
      child: content,
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty({required this.icon, required this.title, this.description});
  final IconData icon;
  final String title;
  final String? description;
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 33, horizontal: 20),
        child: Center(
          child: Column(
            spacing: 9,
            children: [
              Icon(icon, size: 35, color: theme.colorScheme.primary),
              Text(
                title,
                textAlign: TextAlign.center,
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              if (description != null)
                Text(
                  description!,
                  textAlign: TextAlign.center,
                  style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ActivityPanel extends StatelessWidget {
  const _ActivityPanel({
    required this.name,
    required this.memos,
    required this.selected,
    required this.onDay,
  });
  final String name;
  final List<Memo> memos;
  final DateTime? selected;
  final ValueChanged<DateTime> onDay;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final panel = dark ? const Color(0xff284638) : const Color(0xff224635);
    const ink = Color(0xfff1f5e8);
    const fade = Color(0xffbdd3c2);
    const accent = Color(0xffd6e8a8);
    final now = DateTime.now();
    final days = List.generate(
      28,
      (index) => DateTime(now.year, now.month, now.day - 27 + index),
    );
    final counts = <DateTime, int>{};
    for (final memo in memos) {
      counts.update(
        DateUtils.dateOnly(memo.created.toLocal()),
        (value) => value + 1,
        ifAbsent: () => 1,
      );
    }
    final locale = Localizations.localeOf(context).toLanguageTag();
    final thisMonth = memos
        .where((memo) => DateUtils.isSameMonth(memo.created.toLocal(), now))
        .length;
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 17, 20, 16),
      decoration: BoxDecoration(
        color: panel,
        borderRadius: BorderRadius.circular(27),
        gradient: LinearGradient(
          colors: [panel, Color.lerp(panel, Colors.black, .18)!],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            spacing: 8,
            children: [
              const Icon(Icons.book_outlined, size: 17, color: accent),
              Expanded(
                child: Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelLarge?.copyWith(color: fade),
                ),
              ),
              Text(
                DateFormat.MMMd(locale).format(now),
                style: theme.textTheme.labelMedium?.copyWith(color: fade),
              ),
            ],
          ),
          const SizedBox(height: 13),
          Row(
            children: [
              Expanded(
                child: Text(
                  tr(context, '写作记录', 'Writing activity'),
                  style: theme.textTheme.headlineSmall?.copyWith(
                    color: ink,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -.55,
                  ),
                ),
              ),
              Text(
                tr(context, '本月 $thisMonth 条', '$thisMonth this month'),
                style: theme.textTheme.labelMedium?.copyWith(color: accent),
              ),
            ],
          ),
          const SizedBox(height: 13),
          for (var row = 0; row < 2; row++)
            Padding(
              padding: EdgeInsets.only(bottom: row == 0 ? 4 : 0),
              child: Row(
                spacing: 4,
                children: [
                  for (final day in days.skip(row * 14).take(14))
                    Expanded(
                      child: Tooltip(
                        message:
                            '${DateFormat.MMMd(locale).format(day)} · ${counts[day] ?? 0}',
                        child: InkWell(
                          onTap: () => onDay(day),
                          borderRadius: BorderRadius.circular(5),
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 140),
                            height: 21,
                            decoration: BoxDecoration(
                              color: switch (counts[day] ?? 0) {
                                0 => const Color(0xff476456),
                                1 => const Color(0xff779b76),
                                2 => const Color(0xffa4c38c),
                                _ => accent,
                              },
                              borderRadius: BorderRadius.circular(4),
                              border: DateUtils.isSameDay(day, selected)
                                  ? Border.all(color: Colors.white, width: 2)
                                  : null,
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                tr(context, '近 28 天', 'Last 28 days'),
                style: theme.textTheme.labelSmall?.copyWith(color: fade),
              ),
              Text(
                tr(context, '今天', 'Today'),
                style: theme.textTheme.labelSmall?.copyWith(color: fade),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
