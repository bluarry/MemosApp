import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../data/memo.dart';
import '../data/notebook.dart';
import 'attachments.dart';
import 'memo_card.dart';
import 'style.dart';

enum _Filter { all, images, other }

typedef _Entry = ({Memo memo, Attachment file});

class AttachmentLibrary extends StatefulWidget {
  const AttachmentLibrary({
    super.key,
    required this.book,
    required this.search,
  });
  final Notebook book;
  final String search;

  @override
  State<AttachmentLibrary> createState() => _AttachmentLibraryState();
}

class _AttachmentLibraryState extends State<AttachmentLibrary> {
  _Filter _filter = _Filter.all;

  @override
  Widget build(BuildContext context) {
    final book = widget.book;
    final theme = Theme.of(context);
    final date = DateFormat.yMMMd(
      Localizations.localeOf(context).toLanguageTag(),
    );
    final memos =
        book.memos.where((m) => !m.deleted && m.attachments.isNotEmpty).toList()
          ..sort((a, b) => b.created.compareTo(a.created));
    final images = <_Entry>[];
    final files = <_Entry>[];
    for (final memo in memos) {
      final match =
          widget.search.isEmpty ||
          memo.content.toLowerCase().contains(widget.search);
      for (final file in memo.attachments) {
        if (!match && !file.name.toLowerCase().contains(widget.search)) {
          continue;
        }
        if (file.isImage) {
          if (_filter != _Filter.other) images.add((memo: memo, file: file));
        } else if (_filter != _Filter.images) {
          files.add((memo: memo, file: file));
        }
      }
    }
    final count = images.length + files.length;
    final content = CustomScrollView(
      key: ValueKey((_filter, widget.search)),
      physics: notebookListPhysics,
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(20, 10, 20, 16),
          sliver: SliverToBoxAdapter(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        tr(context, '附件', 'Attachments'),
                        style: theme.textTheme.headlineSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    Text('$count', style: theme.textTheme.titleMedium),
                  ],
                ),
                const SizedBox(height: 12),
                SegmentedButton<_Filter>(
                  showSelectedIcon: false,
                  segments: [
                    ButtonSegment(
                      value: _Filter.all,
                      label: Text(tr(context, '全部', 'All')),
                    ),
                    ButtonSegment(
                      value: _Filter.images,
                      label: Text(tr(context, '图片', 'Images')),
                    ),
                    ButtonSegment(
                      value: _Filter.other,
                      label: Text(tr(context, '其他', 'Other')),
                    ),
                  ],
                  selected: {_filter},
                  onSelectionChanged: (selected) =>
                      setState(() => _filter = selected.single),
                ),
              ],
            ),
          ),
        ),
        if (count == 0)
          SliverFillRemaining(
            hasScrollBody: false,
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.folder_open_rounded,
                    size: 44,
                    color: theme.colorScheme.outline,
                  ),
                  const SizedBox(height: 10),
                  Text(
                    widget.search.isEmpty
                        ? tr(context, '暂无附件', 'No attachments')
                        : tr(context, '没有匹配的附件', 'No matching files'),
                  ),
                ],
              ),
            ),
          ),
        if (images.isNotEmpty)
          SliverPadding(
            padding: EdgeInsets.fromLTRB(
              16,
              0,
              16,
              files.isEmpty ? quickActionsClearance : 16,
            ),
            sliver: SliverGrid.builder(
              gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                maxCrossAxisExtent: 220,
                crossAxisSpacing: 10,
                mainAxisSpacing: 10,
              ),
              itemCount: images.length,
              itemBuilder: (context, i) {
                final entry = images[i];
                return AttachmentThumbnail(
                  book: book,
                  file: entry.file,
                  source: (_) => MemoDetails(book: book, memo: entry.memo),
                );
              },
            ),
          ),
        if (files.isNotEmpty)
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(
              16,
              0,
              16,
              quickActionsClearance,
            ),
            sliver: SliverList.separated(
              itemCount: files.length,
              separatorBuilder: (_, _) => const SizedBox(height: 8),
              itemBuilder: (context, i) {
                final entry = files[i];
                return Card(
                  clipBehavior: Clip.antiAlias,
                  child: ListTile(
                    leading: Icon(
                      attachmentIcon(entry.file),
                      color: theme.colorScheme.primary,
                    ),
                    title: Text(
                      entry.file.name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: Text(
                      [
                        date.format(entry.memo.created.toLocal()),
                        if (entry.memo.archived) tr(context, '已归档', 'Archived'),
                      ].join(' · '),
                    ),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => viewAttachment(
                      context,
                      book,
                      entry.file,
                      source: (_) => MemoDetails(book: book, memo: entry.memo),
                    ),
                  ),
                );
              },
            ),
          ),
      ],
    );
    return book.account == null
        ? content
        : RefreshIndicator(onRefresh: book.sync, child: content);
  }
}
