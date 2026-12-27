import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

import '../data/memo.dart';
import '../data/memos_api.dart';
import '../data/notebook.dart';
import 'attachments.dart';
import 'markdown_view.dart';
import 'moments.dart';
import 'style.dart';

class MomentAvatar extends StatelessWidget {
  const MomentAvatar({
    super.key,
    required this.api,
    this.url,
    this.size = 36,
    this.square = false,
  });
  final MemosApi api;
  final String? url;
  final double size;
  final bool square;

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(square ? 7 : size / 2),
    child: SizedBox.square(
      dimension: size,
      child: _ProfileImage(
        url,
        api,
        fallback: ColoredBox(
          color: const Color(0xffdfa8db),
          child: Icon(
            Icons.person_rounded,
            color: const Color(0xff80507c),
            size: size * .83,
          ),
        ),
      ),
    ),
  );
}

class _ProfileImage extends StatelessWidget {
  const _ProfileImage(this.value, this.api, {required this.fallback});
  final String? value;
  final MemosApi api;
  final Widget fallback;

  @override
  Widget build(BuildContext context) {
    final value = this.value;
    if (value == null || value.isEmpty) return fallback;
    try {
      final uri = api.base.resolve(value);
      if (uri.data case final data?) {
        if (!{
          'image/jpeg',
          'image/png',
          'image/gif',
          'image/webp',
        }.contains(data.mimeType)) {
          return fallback;
        }
        return Image.memory(
          data.contentAsBytes(),
          fit: BoxFit.cover,
          gaplessPlayback: true,
          errorBuilder: (_, _, _) => fallback,
        );
      }
      if (uri.scheme == 'https' || uri.scheme == 'http') {
        return Image.network(
          uri.toString(),
          fit: BoxFit.cover,
          webHtmlElementStrategy: WebHtmlElementStrategy.fallback,
          gaplessPlayback: true,
          errorBuilder: (_, _, _) => fallback,
        );
      }
    } on FormatException {
      return fallback;
    }
    return fallback;
  }
}

class MomentByline extends StatelessWidget {
  const MomentByline({
    super.key,
    required this.book,
    required this.api,
    this.user,
    this.fallback,
    this.suffix,
    this.avatar = false,
  });
  final Notebook book;
  final MemosApi api;
  final String? user, fallback, suffix;
  final bool avatar;

  @override
  Widget build(BuildContext context) => FutureBuilder<MemoProfile>(
    future: user == null || user!.isEmpty ? null : api.profile(user!),
    builder: (context, snapshot) {
      final label =
          snapshot.data?.label ?? fallback ?? user?.split('/').last ?? '';
      if (avatar) return MomentAvatar(api: api, url: snapshot.data?.avatar);
      final authorColor = Theme.of(context).brightness == Brightness.dark
          ? const Color(0xffadc0e9)
          : const Color(0xff576b95);
      return InkWell(
        onTap: user == null || user!.isEmpty
            ? null
            : () {
                if (book.api == api) {
                  Navigator.of(context).push<void>(
                    MaterialPageRoute(
                      builder: (_) => _AuthorPage(book, api, user!, label),
                    ),
                  );
                }
              },
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Text.rich(
            TextSpan(
              children: [
                TextSpan(
                  text: label,
                  style: TextStyle(
                    color: authorColor,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                if (suffix != null) TextSpan(text: '  ·  $suffix'),
              ],
            ),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.labelMedium,
          ),
        ),
      );
    },
  );
}

class MomentProfileHeader extends StatefulWidget {
  const MomentProfileHeader({
    super.key,
    required this.api,
    required this.user,
    required this.fallback,
  });
  final MemosApi api;
  final String user, fallback;
  @override
  State<MomentProfileHeader> createState() => _MomentProfileHeaderState();
}

class _MomentProfileHeaderState extends State<MomentProfileHeader> {
  late final _profile = widget.api.profile(widget.user);
  late final _own = widget.user == widget.api.account.user;
  late final _initial = _own ? widget.api.cover() : null;
  String? _cover;
  bool _busy = false;

  Future<void> _setCover({required bool clear}) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      String value = '';
      if (!clear) {
        final result = await FilePicker.platform.pickFiles(
          type: FileType.image,
          withData: kIsWeb,
        );
        if (result == null || !mounted) return;
        final file = result.files.single;
        if (file.size > 12 * 1024 * 1024) {
          throw const FormatException('Cover image is too large');
        }
        final bytes = await PickedAttachment(
          file.name,
          kIsWeb ? '' : file.path ?? '',
          bytes: file.bytes,
        ).read();
        value = await _encodeCover(bytes);
      }
      if (!mounted) return;
      await widget.api.updateCover(value);
      if (mounted) setState(() => _cover = value);
    } catch (_) {
      if (mounted) momentsFailure(context);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<MemoProfile>(
    future: _profile,
    builder: (context, profile) => FutureBuilder<String>(
      future: _initial,
      builder: (context, cover) {
        final value = _cover ?? cover.data;
        final data = profile.data;
        final label = data?.label ?? widget.fallback;
        return Card(
          clipBehavior: Clip.antiAlias,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Stack(
                children: [
                  Positioned.fill(
                    bottom: 39,
                    child: _ProfileImage(
                      value,
                      widget.api,
                      fallback: const DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                            colors: [
                              Color(0xffa8b5a4),
                              Color(0xff647c6d),
                              Color(0xff394a40),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  SizedBox(
                    height: 142,
                    child: Align(
                      alignment: Alignment.bottomLeft,
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          spacing: 11,
                          children: [
                            DecoratedBox(
                              decoration: BoxDecoration(
                                color: Theme.of(context).cardTheme.color,
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Padding(
                                padding: const EdgeInsets.all(3),
                                child: MomentAvatar(
                                  api: widget.api,
                                  url: data?.avatar,
                                  size: 62,
                                  square: true,
                                ),
                              ),
                            ),
                            Expanded(
                              child: Padding(
                                padding: const EdgeInsets.only(bottom: 1),
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      label,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontSize: 18,
                                        height: 1.15,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                    Text(
                                      '@${data?.username ?? widget.user.split('/').last}',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: Theme.of(
                                        context,
                                      ).textTheme.labelSmall,
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  if (_own)
                    Positioned(
                      top: 7,
                      right: 8,
                      child: Material(
                        color: Colors.black38,
                        shape: const CircleBorder(),
                        child: PopupMenuButton<bool>(
                          enabled: !_busy,
                          tooltip: tr(context, '封面设置', 'Cover options'),
                          icon: const Icon(
                            Icons.image_outlined,
                            color: Colors.white,
                            size: 19,
                          ),
                          onSelected: (clear) => _setCover(clear: clear),
                          itemBuilder: (context) => [
                            PopupMenuItem(
                              value: false,
                              child: Text(tr(context, '更换封面', 'Change cover')),
                            ),
                            if (value?.isNotEmpty == true)
                              PopupMenuItem(
                                value: true,
                                child: Text(
                                  tr(context, '清除封面', 'Remove cover'),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
              if (data != null && data.description.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 3, 16, 9),
                  child: Text(
                    data.description,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                  ),
                )
              else
                const SizedBox(height: 8),
              if (_busy) const LinearProgressIndicator(minHeight: 2),
            ],
          ),
        );
      },
    ),
  );
}

Future<String> _encodeCover(Uint8List bytes) async {
  for (final limit in [960, 640, 420]) {
    // ImageDescriptor's intrinsic dimensions are unavailable on Flutter Web.
    final codec = await ui.instantiateImageCodecWithSize(
      await ui.ImmutableBuffer.fromUint8List(bytes),
      getTargetSize: (width, height) {
        final ratio = math.min(1.0, limit / math.max(width, height));
        return ui.TargetImageSize(
          width: math.max(1, (width * ratio).round()),
          height: math.max(1, (height * ratio).round()),
        );
      },
    );
    try {
      final frame = await codec.getNextFrame();
      try {
        final png = await frame.image.toByteData(
          format: ui.ImageByteFormat.png,
        );
        if (png != null && png.lengthInBytes <= 768 * 1024) {
          return 'data:image/png;base64,${base64Encode(png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes))}';
        }
      } finally {
        frame.image.dispose();
      }
    } finally {
      codec.dispose();
    }
  }
  throw const FormatException('Cover image is too large');
}

class _AuthorPage extends StatelessWidget {
  const _AuthorPage(this.book, this.api, this.user, this.label);
  final Notebook book;
  final MemosApi api;
  final String user, label;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: book,
    builder: (context, _) {
      if (book.api != api) return const Scaffold(body: SizedBox.shrink());
      return Scaffold(
        appBar: AppBar(title: Text(label)),
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 704),
            child: _PagedMoments<Memo>(
              load: (cursor) async {
                final page = await api.authorMemos(user, cursor);
                return (items: page.memos, next: page.next);
              },
              id: (item) => item.id,
              header: MomentProfileHeader(
                api: api,
                user: user,
                fallback: label,
              ),
              item: (context, memo) =>
                  MomentCard(book: book, api: api, memo: memo, showPin: true),
              empty: tr(context, '暂无可见动态', 'No visible moments'),
            ),
          ),
        ),
      );
    },
  );
}

class MomentBookmarks extends StatefulWidget {
  const MomentBookmarks({
    super.key,
    required this.book,
    required this.api,
    required this.header,
  });
  final Notebook book;
  final MemosApi api;
  final Widget header;
  @override
  State<MomentBookmarks> createState() => _MomentBookmarksState();
}

class _MomentBookmarksState extends State<MomentBookmarks> {
  final _search = TextEditingController();
  Timer? _debounce;
  String _query = '';
  int _revision = 0;
  String? _removing;

  @override
  void dispose() {
    _debounce?.cancel();
    _search.dispose();
    super.dispose();
  }

  Future<void> _remove(String id) async {
    if (_removing != null || widget.book.api != widget.api) return;
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr(context, '移除此收藏？', 'Remove this bookmark?')),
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
    if (!mounted || confirm != true || widget.book.api != widget.api) return;
    setState(() => _removing = id);
    try {
      await widget.api.deleteBookmark(id);
      if (mounted) setState(() => _revision++);
    } catch (_) {
      if (mounted) momentsFailure(context);
    } finally {
      if (mounted) setState(() => _removing = null);
    }
  }

  @override
  Widget build(BuildContext context) => _PagedMoments<BookmarkSnapshot>(
    queryKey: (_query, _revision),
    load: (cursor) async {
      final page = await widget.api.bookmarks(query: _query, cursor: cursor);
      return (items: page.snapshots, next: page.next);
    },
    id: (item) => item.memo.id,
    header: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        widget.header,
        TextField(
          controller: _search,
          decoration: InputDecoration(
            prefixIcon: const Icon(Icons.search),
            hintText: tr(context, '搜索我的收藏', 'Search my bookmarks'),
          ),
          onChanged: (value) {
            _debounce?.cancel();
            _debounce = Timer(const Duration(milliseconds: 300), () {
              if (mounted) setState(() => _query = value.trim());
            });
          },
        ),
      ],
    ),
    item: (context, item) {
      final memo = item.memo;
      return Card(
        child: ListTile(
          title: Text(
            memo.author ?? '',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          subtitle: Text(
            memo.content.isEmpty
                ? tr(context, '收藏的动态', 'Bookmarked moment')
                : memo.content,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
          ),
          onTap: () => showDialog<void>(
            context: context,
            builder: (_) => _BookmarkDetail(widget.book, widget.api, item),
          ),
          trailing: IconButton(
            tooltip: tr(context, '移除收藏', 'Remove bookmark'),
            onPressed: _removing != null || memo.remoteId == null
                ? null
                : () => _remove(memo.remoteId!),
            icon: const Icon(Icons.bookmark_remove_outlined),
          ),
        ),
      );
    },
    empty: tr(context, '暂无收藏', 'No bookmarks'),
  );
}

class _BookmarkDetail extends StatefulWidget {
  const _BookmarkDetail(this.book, this.api, this.item);
  final Notebook book;
  final MemosApi api;
  final BookmarkSnapshot item;
  @override
  State<_BookmarkDetail> createState() => _BookmarkDetailState();
}

class _BookmarkDetailState extends State<_BookmarkDetail> {
  late Future<Memo> _latest = widget.api.getMemo(widget.item.memo.remoteId!);

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(tr(context, '收藏的动态', 'Bookmarked moment')),
    content: SizedBox(
      width: 540,
      child: SingleChildScrollView(
        child: FutureBuilder<Memo>(
          future: _latest,
          builder: (context, snapshot) {
            final item = widget.item;
            final fetched =
                snapshot.connectionState == ConnectionState.done &&
                    widget.book.api == widget.api
                ? snapshot.data
                : null;
            final latest =
                fetched != null &&
                    (item.liveOnly ||
                        fetched.content != item.memo.content ||
                        fetched.updated.isAfter(item.memo.updated))
                ? fetched
                : null;
            final unavailable = switch (snapshot.error) {
              MemosException(status: 403 || 404) => true,
              _ => false,
            };
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 10,
              children: [
                if (!item.liveOnly)
                  _version(
                    context,
                    item.memo,
                    tr(context, '收藏时的版本', 'Saved version'),
                  ),
                if (latest != null)
                  _version(
                    context,
                    latest,
                    tr(context, '原文的最新版本', 'Latest version'),
                  ),
                if (unavailable)
                  Text(
                    tr(
                      context,
                      '原文已删除或不可见',
                      'The original is no longer available',
                    ),
                  ),
                if (snapshot.connectionState != ConnectionState.done)
                  const LinearProgressIndicator(minHeight: 2)
                else if (snapshot.hasError && !unavailable)
                  TextButton(
                    onPressed: () => setState(
                      () => _latest = widget.api.getMemo(item.memo.remoteId!),
                    ),
                    child: Text(tr(context, '重试加载原文', 'Retry original')),
                  ),
              ],
            );
          },
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(tr(context, '关闭', 'Close')),
      ),
    ],
  );

  Widget _version(BuildContext context, Memo memo, String label) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: 8,
    children: [
      Text(label, style: Theme.of(context).textTheme.titleSmall),
      if (memo.content.isNotEmpty) MemoMarkdown(memo.content),
      if (memo.attachments.isNotEmpty)
        AttachmentStrip(widget.book, memo.attachments),
    ],
  );
}

class _PagedMoments<T> extends StatefulWidget {
  const _PagedMoments({
    this.queryKey,
    required this.load,
    required this.id,
    required this.header,
    required this.item,
    required this.empty,
  });
  final Object? queryKey;
  final Future<({List<T> items, String? next})> Function(String? cursor) load;
  final String Function(T) id;
  final Widget header;
  final Widget Function(BuildContext, T) item;
  final String empty;
  @override
  State<_PagedMoments<T>> createState() => _PagedMomentsState<T>();
}

class _PagedMomentsState<T> extends State<_PagedMoments<T>> {
  final _items = <String, T>{};
  final _seen = <String>{};
  String? _next;
  int _generation = 0;
  bool _loading = false, _failed = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load(reset: true));
  }

  @override
  void didUpdateWidget(covariant _PagedMoments<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.queryKey != widget.queryKey) unawaited(_load(reset: true));
  }

  Future<void> _load({bool reset = false}) async {
    if (_loading && !reset) return;
    final current = ++_generation;
    if (reset) {
      _next = null;
      _seen.clear();
      _items.clear();
    }
    final cursor = _next;
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      final page = await widget.load(cursor);
      if (!mounted || current != _generation) return;
      setState(() {
        if (cursor != null) _seen.add(cursor);
        _next = _seen.contains(page.next) ? null : page.next;
        for (final item in page.items) {
          _items[widget.id(item)] = item;
        }
      });
    } catch (_) {
      if (mounted && current == _generation) setState(() => _failed = true);
    } finally {
      if (mounted && current == _generation) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final items = _items.values.toList();
    return RefreshIndicator(
      onRefresh: () => _load(reset: true),
      child: ListView.builder(
        physics: notebookListPhysics,
        padding: const EdgeInsets.fromLTRB(12, 10, 12, quickActionsClearance),
        itemCount: items.length + 2,
        itemBuilder: (context, index) {
          if (index == 0) {
            return Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: widget.header,
            );
          }
          if (index <= items.length) {
            return Padding(
              key: ValueKey(widget.id(items[index - 1])),
              padding: const EdgeInsets.only(bottom: 10),
              child: widget.item(context, items[index - 1]),
            );
          }
          if (_loading) return const Center(child: CircularProgressIndicator());
          if (_failed || _next != null) {
            return Center(
              child: TextButton(
                onPressed: _load,
                child: Text(
                  _failed
                      ? tr(context, '重试', 'Retry')
                      : tr(context, '加载更多', 'Load more'),
                ),
              ),
            );
          }
          return items.isEmpty
              ? Center(child: Text(widget.empty))
              : const SizedBox.shrink();
        },
      ),
    );
  }
}
