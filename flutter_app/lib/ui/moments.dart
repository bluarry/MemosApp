import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../data/memo.dart';
import '../data/memos_api.dart';
import '../data/notebook.dart';
import 'attachments.dart';
import 'editor.dart';
import 'fnos_picker.dart';
import 'markdown_view.dart';
import 'memo_card.dart';
import 'moment_profile.dart';
import 'style.dart';

Color momentsAccent(BuildContext context) =>
    Theme.of(context).brightness == Brightness.dark
    ? const Color(0xff85d7a1)
    : const Color(0xff067a3d);

Color momentsWell(BuildContext context) =>
    Theme.of(context).brightness == Brightness.dark
    ? Theme.of(context).colorScheme.surfaceContainer
    : const Color(0xfff7f7f7);

class MomentsBanner extends StatelessWidget {
  const MomentsBanner(this.book, {super.key, required this.onPublished});
  final Notebook book;
  final VoidCallback onPublished;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      gradient: const LinearGradient(
        colors: [Color(0xff126645), Color(0xff25524a)],
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
      ),
      borderRadius: BorderRadius.circular(16),
    ),
    child: Padding(
      padding: const EdgeInsets.all(18),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 6,
              children: [
                Text(
                  tr(context, '发现', 'Explore'),
                  style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                    color: Colors.white,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                Text(
                  tr(context, '看看大家分享的日常', 'See what everyone is sharing'),
                  style: const TextStyle(color: Color(0xffd5f1dc)),
                ),
              ],
            ),
          ),
          IconButton.filledTonal(
            tooltip: tr(context, '发动态', 'New moment'),
            icon: const Icon(Icons.edit_outlined),
            onPressed: () async {
              await editMemo(context, book);
              await book.sync();
              if (context.mounted) onPublished();
            },
          ),
        ],
      ),
    ),
  );
}

class MomentsTabs extends StatelessWidget {
  const MomentsTabs({
    super.key,
    required this.saved,
    required this.onChanged,
    this.trailing,
  });
  final bool saved;
  final ValueChanged<bool> onChanged;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 10),
    child: Row(
      children: [
        Expanded(
          child: Wrap(
            spacing: 6,
            children: [
              ChoiceChip(
                avatar: const Icon(Icons.view_agenda_outlined, size: 16),
                showCheckmark: false,
                selectedColor: Theme.of(context).colorScheme.surface,
                label: Text(tr(context, '全部', 'All')),
                selected: !saved,
                onSelected: (_) => onChanged(false),
              ),
              ChoiceChip(
                avatar: const Icon(Icons.bookmark_outline, size: 17),
                showCheckmark: false,
                selectedColor: Theme.of(context).colorScheme.surface,
                label: Text(tr(context, '我的收藏', 'My bookmarks')),
                selected: saved,
                onSelected: (_) => onChanged(true),
              ),
            ],
          ),
        ),
        ?trailing,
      ],
    ),
  );
}

class MomentComposer extends StatefulWidget {
  const MomentComposer({super.key, required this.book, this.onPublished});
  final Notebook book;
  final VoidCallback? onPublished;
  @override
  State<MomentComposer> createState() => _MomentComposerState();
}

class _MomentComposerState extends State<MomentComposer>
    with AutomaticKeepAliveClientMixin {
  final _controller = TextEditingController();
  final _photos = <Attachment>[];
  late final String _scope;
  late final _api = widget.book.api;
  late final _fnos = _api?.hasFnOSGateway();
  late String _visibility = widget.book.defaultVisibility;
  bool _saving = false, _picking = false;
  bool get _busy => _saving || _picking;
  bool get _currentAccount =>
      _scope == widget.book.scope && _api == widget.book.api;
  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _scope = widget.book.scope;
  }

  Future<void> _publish() async {
    if (_busy ||
        (_controller.text.trim().isEmpty && _photos.isEmpty) ||
        !_currentAccount) {
      return;
    }
    setState(() => _saving = true);
    try {
      await widget.book.save(
        null,
        _controller.text,
        _visibility,
        List.of(_photos),
        [],
      );
      _published();
    } catch (_) {
      if (mounted) momentsFailure(context);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _published() {
    if (!mounted || !_currentAccount) return;
    setState(_photos.clear);
    _controller.clear();
    FocusScope.of(context).unfocus();
    widget.onPublished?.call();
  }

  Future<void> _pickFnOS(MemosApi api) async {
    if (_busy || !_currentAccount) return;
    FocusScope.of(context).unfocus();
    setState(() => _picking = true);
    try {
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => FnOSPicker(
            api: api,
            onAttachments: (files) {
              if (!mounted || !_currentAccount) return;
              setState(() {
                final ids = _photos.map((file) => file.id).toSet();
                _photos.addAll(files.where((file) => ids.add(file.id)));
              });
            },
            onLinks: (links) {
              if (!mounted || !_currentAccount) return;
              insertFnOSLinks(_controller, links);
            },
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  Future<void> _expand() async {
    if (_busy || !_currentAccount) return;
    final text = _controller.text;
    final attachments = List.of(_photos);
    final visibility = _visibility;
    final sent = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => MemoEditor(
          book: widget.book,
          sharedText: text,
          sharedAttachments: attachments,
          newVisibility: visibility,
          returnSuccess: true,
        ),
      ),
    );
    if (sent == true) _published();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 5, 12, 7),
        child: Column(
          children: [
            TextField(
              controller: _controller,
              readOnly: _busy,
              minLines: 1,
              maxLines: 6,
              decoration: InputDecoration(
                border: InputBorder.none,
                filled: false,
                contentPadding: const EdgeInsets.symmetric(vertical: 9),
                hintText: tr(context, '此刻的想法…', 'What’s on your mind?'),
              ),
            ),
            if (_photos.isNotEmpty)
              Align(
                alignment: Alignment.centerLeft,
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    spacing: 8,
                    children: [
                      for (final photo in _photos)
                        InputChip(
                          avatar: const Icon(Icons.image_outlined, size: 16),
                          label: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 180),
                            child: Text(
                              photo.name,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          onPressed: _busy
                              ? null
                              : () =>
                                    viewAttachment(context, widget.book, photo),
                          onDeleted: _busy
                              ? null
                              : () => setState(() => _photos.remove(photo)),
                        ),
                    ],
                  ),
                ),
              ),
            Row(
              children: [
                IconButton.outlined(
                  tooltip: tr(context, '添加附件', 'Add attachments'),
                  onPressed: _busy ? null : _expand,
                  icon: const Icon(Icons.add, size: 18),
                ),
                if (_api case final api?)
                  FutureBuilder<bool>(
                    future: _fnos,
                    builder: (context, snapshot) => snapshot.data == true
                        ? IconButton(
                            tooltip: tr(context, '飞牛相册', 'fnOS Photos'),
                            onPressed: _busy ? null : () => _pickFnOS(api),
                            icon: const Icon(
                              Icons.photo_library_outlined,
                              size: 20,
                            ),
                          )
                        : const SizedBox.shrink(),
                  ),
                Expanded(
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: PopupMenuButton<String>(
                      enabled: !_busy,
                      initialValue: _visibility,
                      onSelected: (value) =>
                          setState(() => _visibility = value),
                      itemBuilder: (context) => [
                        for (final value in ['PRIVATE', 'PROTECTED', 'PUBLIC'])
                          PopupMenuItem(
                            value: value,
                            child: Text(visibilityLabel(context, value)),
                          ),
                      ],
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 10,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(momentVisibilityIcon(_visibility), size: 16),
                            const SizedBox(width: 4),
                            Flexible(
                              child: Text(
                                visibilityLabel(context, _visibility),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            const Icon(Icons.expand_more, size: 15),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                IconButton(
                  tooltip: tr(context, '展开编辑器', 'Expand editor'),
                  icon: const Icon(Icons.open_in_full, size: 16),
                  onPressed: _busy ? null : _expand,
                ),
                ValueListenableBuilder(
                  valueListenable: _controller,
                  builder: (context, value, _) => OutlinedButton(
                    onPressed:
                        _busy || (value.text.trim().isEmpty && _photos.isEmpty)
                        ? null
                        : _publish,
                    child: Text(tr(context, '保存', 'Save')),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

IconData momentVisibilityIcon(String value) => switch (value) {
  'PUBLIC' => Icons.public,
  'PROTECTED' => Icons.group_outlined,
  'SPACE' => Icons.workspaces_outline,
  _ => Icons.lock_outline,
};

class MomentCard extends StatefulWidget {
  const MomentCard({
    super.key,
    required this.book,
    required this.api,
    required this.memo,
    this.readOnly = true,
    this.showPin = false,
    this.onTag,
  });

  final Notebook book;
  final MemosApi api;
  final Memo memo;
  final bool readOnly, showPin;
  final ValueChanged<String>? onTag;

  @override
  State<MomentCard> createState() => _MomentCardState();
}

class _MomentCardState extends State<MomentCard> {
  int _refresh = 0;

  @override
  Widget build(BuildContext context) {
    final MomentCard(:book, :api, :memo, :readOnly, :showPin, :onTag) = widget;
    return MemoCard(
      book: book,
      memo: memo,
      readOnly: readOnly,
      showPin: showPin,
      onTag: onTag,
      onDetailsChanged: () => setState(() => _refresh++),
      leading: MomentByline(
        book: book,
        api: api,
        avatar: true,
        user: memo.creator ?? (readOnly ? null : api.account.user),
      ),
      byline: MomentByline(
        book: book,
        api: api,
        user: memo.creator ?? (readOnly ? null : api.account.user),
        fallback: memo.author ?? (readOnly ? null : api.account.label),
        suffix: momentTime(context, memo.created),
      ),
      audience: Tooltip(
        message: visibilityLabel(context, memo.visibility),
        child: Icon(
          momentVisibilityIcon(memo.visibility),
          size: 16,
          color: Theme.of(context).colorScheme.onSurfaceVariant,
        ),
      ),
      actions: memo.remoteId == null || memo.archived
          ? null
          : MomentActions(
              key: ValueKey((api, memo.remoteId)),
              book: book,
              api: api,
              memo: memo,
              refresh: _refresh,
            ),
    );
  }
}

String momentTime(BuildContext context, DateTime time) {
  final elapsed = DateTime.now().difference(time);
  if (!elapsed.isNegative && elapsed.inHours < 1) {
    if (elapsed.inMinutes == 0) return tr(context, '刚刚', 'Just now');
    return tr(
      context,
      '${elapsed.inMinutes} 分钟前',
      '${elapsed.inMinutes} min ago',
    );
  }
  if (!elapsed.isNegative && elapsed.inDays < 1) {
    return tr(context, '${elapsed.inHours} 小时前', '${elapsed.inHours}h ago');
  }
  return DateFormat.MMMd(
    Localizations.localeOf(context).toLanguageTag(),
  ).format(time.toLocal());
}

class MomentActions extends StatefulWidget {
  const MomentActions({
    super.key,
    required this.book,
    required this.api,
    required this.memo,
    this.detail = false,
    this.onChanged,
    this.refresh = 0,
  });
  final Notebook book;
  final MemosApi api;
  final Memo memo;
  final bool detail;
  final VoidCallback? onChanged;
  final int refresh;
  @override
  State<MomentActions> createState() => _MomentActionsState();
}

class _MomentActionsState extends State<MomentActions> {
  bool? _saved;
  List<MemoReaction>? _likes;
  Memo? _latest;
  bool _loading = false;
  bool _liking = false, _saving = false, _showThread = false;
  int _revision = 0;
  Memo get _serverMemo => _latest ?? widget.memo;
  List<MemoReaction> get likes =>
      _likes ??
      _serverMemo.reactions.where((reaction) => reaction.type == '👍').toList();
  bool get saved => _saved ?? _serverMemo.bookmarked;

  @override
  void initState() {
    super.initState();
    if (widget.detail) unawaited(_refreshMemo());
  }

  Future<void> _refreshMemo() async {
    if (_loading || _liking || _saving || widget.book.api != widget.api) return;
    setState(() => _loading = true);
    try {
      final latest = await widget.api.getMemo(widget.memo.remoteId!);
      if (mounted && widget.book.api == widget.api) {
        setState(() {
          _latest = latest;
          _saved = null;
          _likes = null;
        });
      }
    } catch (_) {
      // Keep cached reactions and bookmarks available while offline.
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  void didUpdateWidget(covariant MomentActions oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.detail && !identical(oldWidget.memo, widget.memo)) {
      _latest = null;
      if (!_liking) _likes = null;
      if (!_saving) _saved = null;
    }
    if (oldWidget.refresh != widget.refresh) unawaited(_refreshMemo());
  }

  Future<void> _toggleLike(MemoReaction? own) async {
    if (_liking || widget.book.api != widget.api) return;
    setState(() => _liking = true);
    try {
      final id = widget.memo.remoteId!;
      if (own == null) {
        final added = await widget.api.like(id);
        if (mounted) {
          setState(
            () => _likes = [
              ...likes.where((reaction) => reaction.creator != added.creator),
              added,
            ],
          );
        }
      } else {
        await widget.api.unlike(id, own);
        if (mounted) {
          setState(
            () => _likes = likes
                .where((reaction) => reaction.name != own.name)
                .toList(),
          );
        }
      }
      if (mounted) widget.onChanged?.call();
    } catch (_) {
      if (mounted) momentsFailure(context);
    } finally {
      if (mounted) setState(() => _liking = false);
    }
  }

  Future<void> _toggleSave() async {
    if (_saving || widget.book.api != widget.api) return;
    final value = !saved;
    setState(() => _saving = true);
    try {
      await widget.api.setBookmarked(widget.memo.remoteId!, value);
      if (mounted) {
        setState(() => _saved = value);
        widget.onChanged?.call();
      }
    } catch (_) {
      if (mounted) momentsFailure(context);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _openComments(int count) async {
    if (widget.detail || (count == 0 && !_showThread)) {
      final parent = widget.memo.pending ? widget.memo : _serverMemo;
      final posted = await _reply(widget.book, widget.api, context, parent);
      if (posted && mounted) {
        widget.onChanged?.call();
        if (!widget.detail) {
          setState(() {
            _showThread = true;
            _revision++;
          });
        }
      }
    } else {
      setState(() => _showThread = !_showThread);
    }
  }

  @override
  Widget build(BuildContext context) {
    final memo = widget.memo;
    final pending = widget.book.memos
        .where(
          (item) =>
              item.parent == memo.remoteId && item.pending && !item.deleted,
        )
        .length;
    final count = _serverMemo.commentCount + pending;
    final own = likes
        .where((reaction) => reaction.creator == widget.api.account.user)
        .firstOrNull;
    final accent = momentsAccent(context);
    final likeLabel = own == null
        ? tr(context, '点赞', 'Like')
        : tr(context, '取消点赞', 'Unlike');
    final bookmarkLabel = saved
        ? tr(context, '取消收藏', 'Remove bookmark')
        : tr(context, '收藏', 'Bookmark');
    final smallAction = TextButton.styleFrom(
      padding: const EdgeInsets.symmetric(horizontal: 5),
      minimumSize: const Size(42, 42),
      textStyle: Theme.of(context).textTheme.labelSmall,
      foregroundColor: Theme.of(context).colorScheme.onSurfaceVariant,
    );
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Divider(height: 8),
          LayoutBuilder(
            builder: (context, box) => Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Wrap(
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      TextButton.icon(
                        style: own == null
                            ? smallAction
                            : smallAction.copyWith(
                                foregroundColor: WidgetStatePropertyAll(accent),
                              ),
                        onPressed: _liking || _loading
                            ? null
                            : () => _toggleLike(own),
                        icon: Icon(
                          own == null
                              ? Icons.thumb_up_outlined
                              : Icons.thumb_up_alt,
                          size: 16,
                        ),
                        label: Text(likeLabel),
                      ),
                      TextButton.icon(
                        style: smallAction,
                        onPressed:
                            widget.detail &&
                                (_loading ||
                                    memo.pending ||
                                    _serverMemo.archived)
                            ? null
                            : () => _openComments(count),
                        icon: const Icon(Icons.chat_bubble_outline, size: 16),
                        label: Text(
                          '${tr(context, '评论', 'Comments')}${widget.detail || count == 0 ? '' : ' $count'}',
                        ),
                      ),
                      if (likes.isNotEmpty)
                        TextButton(
                          style: smallAction,
                          onPressed: () => _likers(context),
                          child: Text(
                            tr(
                              context,
                              '${likes.length} 人点赞',
                              '${likes.length} likes',
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                if (!widget.detail && (box.maxWidth < 330 || saved))
                  IconButton(
                    tooltip: bookmarkLabel,
                    color: saved ? accent : null,
                    onPressed: _saving || _loading ? null : _toggleSave,
                    icon: Icon(
                      saved ? Icons.bookmark : Icons.bookmark_outline,
                      size: 18,
                    ),
                  )
                else
                  TextButton.icon(
                    style: saved
                        ? smallAction.copyWith(
                            foregroundColor: WidgetStatePropertyAll(accent),
                          )
                        : smallAction,
                    onPressed: _saving || _loading ? null : _toggleSave,
                    icon: Icon(
                      saved ? Icons.bookmark : Icons.bookmark_outline,
                      size: 16,
                    ),
                    label: Text(bookmarkLabel),
                  ),
              ],
            ),
          ),
          if (!widget.detail && (_showThread || count > 0))
            DecoratedBox(
              decoration: BoxDecoration(
                color: momentsWell(context),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 4,
                ),
                child: _MomentReplies(
                  key: ValueKey(_revision),
                  book: widget.book,
                  api: widget.api,
                  parent: memo,
                  expanded: _showThread,
                ),
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _likers(BuildContext context) => showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(tr(context, '点赞的人', 'Liked by')),
      content: SizedBox(
        width: 320,
        child: ListView(
          shrinkWrap: true,
          children: [
            for (final reaction in likes)
              MomentByline(
                book: widget.book,
                api: widget.api,
                user: reaction.creator,
              ),
          ],
        ),
      ),
    ),
  );
}

void momentsFailure(BuildContext context) => notice(
  context,
  tr(
    context,
    '操作未完成，请检查网络或权限后重试。',
    'Could not complete this action. Check your connection or permissions and try again.',
  ),
);

Future<bool> _reply(
  Notebook book,
  MemosApi api,
  BuildContext context,
  Memo parent,
) async {
  if (book.api != api ||
      parent.remoteId == null ||
      parent.pending ||
      parent.archived) {
    return false;
  }
  return await Navigator.of(context).push<bool>(
        MaterialPageRoute(
          builder: (_) => MemoEditor(book: book, replyTo: parent),
        ),
      ) ==
      true;
}

class MomentDiscussion extends StatelessWidget {
  const MomentDiscussion({
    super.key,
    required this.book,
    required this.api,
    required this.memo,
  });

  final Notebook book;
  final MemosApi api;
  final Memo memo;

  @override
  Widget build(BuildContext context) =>
      _MomentReplies(book: book, api: api, parent: memo, detail: true);
}

class _MomentReplies extends StatefulWidget {
  const _MomentReplies({
    super.key,
    required this.book,
    required this.api,
    required this.parent,
    this.expanded = true,
    this.nested = false,
    this.detail = false,
  });
  final Notebook book;
  final MemosApi api;
  final Memo parent;
  final bool expanded, nested, detail;
  @override
  State<_MomentReplies> createState() => _MomentRepliesState();
}

class _MomentRepliesState extends State<_MomentReplies> {
  final _comments = <String, Memo>{};
  final _seen = <String>{};
  String? _next;
  bool _loading = false;
  bool? _retryReset;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load({bool reset = false}) async {
    if (_loading || widget.book.api != widget.api) return;
    final cursor = reset ? null : _next;
    setState(() {
      _loading = true;
      _retryReset = null;
    });
    try {
      final page = await widget.api.comments(widget.parent.remoteId!, cursor);
      if (!mounted || widget.book.api != widget.api) return;
      setState(() {
        if (reset) {
          _comments.clear();
          _seen.clear();
        }
        if (cursor != null) _seen.add(cursor);
        for (final memo in page.memos) {
          if (memo.remoteId != null) _comments[memo.remoteId!] = memo;
        }
        _next = _seen.contains(page.next) ? null : page.next;
      });
    } catch (_) {
      if (mounted) setState(() => _retryReset = reset);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.book,
    builder: (context, _) {
      if (widget.book.api != widget.api) return const SizedBox.shrink();
      final local = widget.book.memos.where(
        (memo) => memo.parent == widget.parent.remoteId,
      );
      final hidden = local
          .where((memo) => memo.deleted || memo.archived)
          .map((memo) => memo.remoteId)
          .toSet();
      final combined = {
        ..._comments,
        for (final memo in local.where(
          (memo) => !memo.deleted && !memo.archived,
        ))
          if (memo.pending || !_comments.containsKey(memo.remoteId))
            memo.remoteId ?? 'memos/${memo.id}': memo,
      };
      final items =
          combined.entries
              .where((entry) => !hidden.contains(entry.key))
              .map((entry) => entry.value)
              .toList()
            ..sort((a, b) => a.created.compareTo(b.created));
      final visible = widget.expanded ? items : items.take(3);
      final parent = widget.parent;
      final retryReset = _retryReset;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (widget.detail)
            Row(
              children: [
                Expanded(
                  child: Text(
                    tr(context, '评论区', 'Discussion'),
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                ),
                IconButton(
                  tooltip: tr(context, '刷新评论', 'Refresh comments'),
                  onPressed: _loading ? null : () => _load(reset: true),
                  icon: const Icon(Icons.refresh, size: 18),
                ),
              ],
            ),
          for (final comment in visible)
            _ReplyLine(
              key: ValueKey(comment.id),
              book: widget.book,
              api: widget.api,
              comment: comment,
              replyTo: widget.nested ? parent : null,
            ),
          if (_loading) const LinearProgressIndicator(minHeight: 2),
          if (retryReset != null || (_next != null && widget.expanded))
            TextButton(
              onPressed: _loading
                  ? null
                  : () => _load(reset: retryReset ?? false),
              child: Text(
                retryReset != null
                    ? tr(context, '重试加载评论', 'Retry comments')
                    : tr(context, '加载更多评论', 'Load more comments'),
              ),
            ),
          if (widget.detail &&
              !_loading &&
              retryReset == null &&
              items.isEmpty &&
              _next == null)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Text(tr(context, '还没有评论', 'No comments yet')),
            ),
          if (widget.expanded && !widget.detail && !parent.pending)
            TextButton.icon(
              onPressed: () async {
                if (await _reply(widget.book, widget.api, context, parent) &&
                    mounted) {
                  await _load(reset: true);
                }
              },
              icon: const Icon(Icons.add_comment_outlined, size: 18),
              label: Text(tr(context, '写评论', 'Write a comment')),
            ),
        ],
      );
    },
  );
}

class _ReplyLine extends StatefulWidget {
  const _ReplyLine({
    super.key,
    required this.book,
    required this.api,
    required this.comment,
    this.replyTo,
  });
  final Notebook book;
  final MemosApi api;
  final Memo comment;
  final Memo? replyTo;
  @override
  State<_ReplyLine> createState() => _ReplyLineState();
}

class _ReplyLineState extends State<_ReplyLine> {
  bool _showReplies = false;
  @override
  Widget build(BuildContext context) {
    final comment = widget.comment;
    final to = widget.replyTo;
    final queued = widget.book.memos
        .where(
          (memo) =>
              memo.parent == comment.remoteId &&
              memo.parent != null &&
              !memo.deleted,
        )
        .length;
    final replies = math.max(queued, comment.commentCount);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Divider(height: 5),
        MomentByline(
          book: widget.book,
          api: widget.api,
          user: comment.creator,
          fallback: comment.author,
          suffix: to == null
              ? null
              : '@${to.author ?? to.creator?.split('/').last ?? ''}',
        ),
        if (comment.content.isNotEmpty) MemoMarkdown(comment.content),
        if (comment.attachments.isNotEmpty)
          AttachmentStrip(widget.book, comment.attachments, thumbnail: true),
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              DateFormat.MMMd(
                Localizations.localeOf(context).toLanguageTag(),
              ).add_Hm().format(comment.created.toLocal()),
              style: Theme.of(context).textTheme.labelSmall,
            ),
            if (comment.pending) ...[
              const SizedBox(width: 8),
              Text(tr(context, '待同步', 'Waiting to sync')),
              if (comment.remoteId == null)
                TextButton(
                  onPressed: () async {
                    final remove = await showDialog<bool>(
                      context: context,
                      builder: (context) => AlertDialog(
                        title: Text(
                          tr(context, '移除待同步评论？', 'Remove queued comment?'),
                        ),
                        actions: [
                          TextButton(
                            onPressed: () => Navigator.pop(context, false),
                            child: Text(tr(context, '取消', 'Cancel')),
                          ),
                          TextButton(
                            onPressed: () => Navigator.pop(context, true),
                            child: Text(tr(context, '移除', 'Remove')),
                          ),
                        ],
                      ),
                    );
                    if (remove != true ||
                        !context.mounted ||
                        widget.book.api != widget.api) {
                      return;
                    }
                    try {
                      await widget.book.change(
                        comment.id,
                        delete: true,
                        deleteFromServer: true,
                      );
                    } catch (_) {
                      if (context.mounted) momentsFailure(context);
                    }
                  },
                  child: Text(tr(context, '移除', 'Remove')),
                ),
            ] else
              TextButton(
                onPressed: () async {
                  if (replies > 0 || _showReplies) {
                    setState(() => _showReplies = !_showReplies);
                  } else if (await _reply(
                        widget.book,
                        widget.api,
                        context,
                        comment,
                      ) &&
                      mounted) {
                    setState(() => _showReplies = true);
                  }
                },
                child: Text(
                  '${tr(context, '回复', 'Reply')}${replies == 0 ? '' : ' $replies'}',
                ),
              ),
          ],
        ),
        if (_showReplies && comment.remoteId != null)
          _MomentReplies(
            book: widget.book,
            api: widget.api,
            parent: comment,
            nested: true,
          ),
      ],
    );
  }
}
