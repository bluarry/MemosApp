import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../data/memo.dart';
import '../data/notebook.dart';
import 'style.dart';

Future<void> viewAttachment(
  BuildContext context,
  Notebook book,
  Attachment file, {
  WidgetBuilder? source,
  Uint8List? initialBytes,
}) => Navigator.of(context).push<void>(
  MaterialPageRoute(
    builder: (_) => _Viewer(
      file: file,
      load: () => book.download(file),
      source: source,
      initialBytes: initialBytes,
    ),
  ),
);

Future<void> viewPickedAttachment(
  BuildContext context,
  PickedAttachment file,
) => Navigator.of(context).push<void>(
  MaterialPageRoute(
    builder: (_) => _Viewer(
      file: Attachment(id: file.path, name: file.name, type: ''),
      load: file.read,
    ),
  ),
);

IconData attachmentIcon(Attachment file) => switch (file.mimeType
    .split('/')
    .first) {
  'audio' => Icons.audiotrack_outlined,
  'video' => Icons.movie_outlined,
  'text' => Icons.description_outlined,
  _ when file.mimeType == 'application/pdf' => Icons.picture_as_pdf_outlined,
  _ => Icons.insert_drive_file_outlined,
};

class AttachmentStrip extends StatelessWidget {
  const AttachmentStrip(
    this.book,
    this.files, {
    super.key,
    this.thumbnail = false,
  });
  final Notebook book;
  final List<Attachment> files;
  final bool thumbnail;

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 8,
    runSpacing: 8,
    children: [
      for (final file in thumbnail ? files.take(3) : files)
        if (file.isImage)
          SizedBox(
            width: thumbnail ? 72 : 124,
            height: thumbnail ? 60 : 100,
            child: AttachmentThumbnail(book: book, file: file),
          )
        else
          ActionChip(
            avatar: Icon(attachmentIcon(file), size: 16),
            label: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 158),
              child: Text(file.name, overflow: TextOverflow.ellipsis),
            ),
            onPressed: () => viewAttachment(context, book, file),
          ),
      if (thumbnail && files.length > 3)
        ActionChip(
          label: Text('+${files.length - 3}'),
          onPressed: () => showModalBottomSheet<void>(
            context: context,
            showDragHandle: true,
            builder: (context) => SafeArea(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: AttachmentStrip(book, files),
              ),
            ),
          ),
        ),
    ],
  );
}

class MomentGallery extends StatelessWidget {
  const MomentGallery(this.book, this.files, {super.key});
  final Notebook book;
  final List<Attachment> files;

  @override
  Widget build(BuildContext context) {
    final images = files.where((file) => file.isImage).toList();
    final others = files.where((file) => !file.isImage).toList();
    return LayoutBuilder(
      builder: (context, box) {
        final count = images.length;
        final columns = count == 2 ? 2 : 3;
        final tile = count == 1
            ? math.min(box.maxWidth, 294.0)
            : math.min((box.maxWidth - (columns - 1) * 5) / columns, 115.0);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 6,
          children: [
            if (images.isNotEmpty)
              Wrap(
                spacing: 5,
                runSpacing: 5,
                children: [
                  for (final file in images.take(9))
                    SizedBox.square(
                      dimension: math.max(tile, 0),
                      child: AttachmentThumbnail(
                        key: ValueKey(file.id),
                        book: book,
                        file: file,
                        radius: 6,
                      ),
                    ),
                ],
              ),
            if (others.isNotEmpty)
              AttachmentStrip(book, others, thumbnail: true),
            if (count > 9)
              TextButton(
                onPressed: () => showModalBottomSheet<void>(
                  context: context,
                  showDragHandle: true,
                  builder: (_) => SafeArea(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.all(12),
                      child: AttachmentStrip(book, images),
                    ),
                  ),
                ),
                child: Text('+${count - 9}'),
              ),
          ],
        );
      },
    );
  }
}

class AttachmentThumbnail extends StatefulWidget {
  const AttachmentThumbnail({
    super.key,
    required this.book,
    required this.file,
    this.source,
    this.radius = 12,
  });
  final Notebook book;
  final Attachment file;
  final WidgetBuilder? source;
  final double radius;

  @override
  State<AttachmentThumbnail> createState() => _AttachmentThumbnailState();
}

class _AttachmentThumbnailState extends State<AttachmentThumbnail> {
  Future<Uint8List>? _download;

  @override
  void didUpdateWidget(AttachmentThumbnail oldWidget) {
    super.didUpdateWidget(oldWidget);
    final old = oldWidget.file;
    final file = widget.file;
    if (widget.book != oldWidget.book ||
        old.id != file.id ||
        old.path != file.path ||
        old.url != file.url) {
      _download = null;
    }
  }

  Widget _tile(Widget image, [Uint8List? bytes]) => Semantics(
    label: widget.file.name,
    button: true,
    child: GestureDetector(
      onTap: () => viewAttachment(
        context,
        widget.book,
        widget.file,
        source: widget.source,
        initialBytes: bytes,
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(widget.radius),
        child: ColoredBox(
          color: Theme.of(context).colorScheme.surfaceContainerHighest,
          child: image,
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    const broken = Icon(Icons.broken_image_outlined);
    final file = widget.file;
    if (file.path case final path?
        when !kIsWeb && widget.book.file(path).existsSync()) {
      return _tile(
        Image.file(
          widget.book.file(path),
          fit: BoxFit.cover,
          cacheWidth: 480,
          errorBuilder: (_, _, _) => broken,
        ),
      );
    }
    _download ??= widget.book.download(file);
    return FutureBuilder<Uint8List>(
      key: ObjectKey(_download),
      future: _download,
      builder: (context, snapshot) {
        if (snapshot.hasError) return _tile(broken);
        final data = snapshot.data;
        if (data == null) {
          return const Center(
            child: SizedBox.square(
              dimension: 16,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          );
        }
        return _tile(
          Image.memory(
            data,
            fit: BoxFit.cover,
            cacheWidth: 480,
            errorBuilder: (_, _, _) => broken,
          ),
          data,
        );
      },
    );
  }
}

class _Viewer extends StatefulWidget {
  const _Viewer({
    required this.file,
    required this.load,
    this.source,
    this.initialBytes,
  });
  final Attachment file;
  final Future<Uint8List> Function() load;
  final WidgetBuilder? source;
  final Uint8List? initialBytes;

  @override
  State<_Viewer> createState() => _ViewerState();
}

class _ViewerState extends State<_Viewer> {
  late Future<Uint8List> _data = widget.initialBytes == null
      ? widget.load()
      : Future.value(widget.initialBytes);
  bool _busy = false;
  File? _preview;
  Attachment get file => widget.file;

  String get _name {
    final name = file.name.replaceAll(RegExp(r'[/\\\x00-\x1f]'), '_').trim();
    return {'', '.', '..'}.contains(name) ? 'attachment' : name;
  }

  Future<void> _perform(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } catch (_) {
      if (mounted) {
        notice(
          context,
          tr(context, '附件操作失败，请重试', 'Could not process this file. Try again.'),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _open(Uint8List bytes) => _perform(() async {
    if (_preview == null || !await _preview!.exists()) {
      final cache = await getTemporaryDirectory();
      final previews = await Directory(
        p.join(cache.path, 'memo-previews'),
      ).create();
      final dir = await previews.createTemp();
      _preview = await File(p.join(dir.path, _name)).writeAsBytes(bytes);
    }
    if (!mounted) return;
    final result = await OpenFilex.open(_preview!.path, type: file.mimeType);
    if (mounted && result.type != ResultType.done) {
      notice(
        context,
        tr(
          context,
          '无法打开此格式，请保存后用其他应用查看。',
          'Cannot open this format. Save it and try another app.',
        ),
      );
    }
  });

  Future<void> _share(BuildContext anchor, Uint8List bytes) =>
      _perform(() async {
        final box = anchor.findRenderObject() as RenderBox;
        await SharePlus.instance.share(
          ShareParams(
            files: [XFile.fromData(bytes, mimeType: file.mimeType)],
            fileNameOverrides: [_name],
            sharePositionOrigin: box.localToGlobal(Offset.zero) & box.size,
          ),
        );
      });

  @override
  Widget build(BuildContext context) => FutureBuilder<Uint8List>(
    future: _data,
    builder: (context, snapshot) {
      final bytes = snapshot.data;
      final actions = <Widget>[
        if (widget.source case final builder?)
          IconButton(
            tooltip: tr(context, '查看原笔记', 'View memo'),
            icon: const Icon(Icons.sticky_note_2_outlined),
            onPressed: () => Navigator.of(
              context,
            ).push<void>(MaterialPageRoute(builder: builder)),
          ),
        if (bytes != null) ...[
          Builder(
            builder: (anchor) => IconButton(
              tooltip: tr(context, '分享附件', 'Share attachment'),
              icon: const Icon(Icons.ios_share_rounded),
              onPressed: _busy ? null : () => _share(anchor, bytes),
            ),
          ),
          IconButton(
            tooltip: tr(context, '保存附件', 'Save attachment'),
            icon: const Icon(Icons.download_rounded),
            onPressed: _busy
                ? null
                : () => _perform(() async {
                    await FilePicker.platform.saveFile(
                      fileName: _name,
                      bytes: bytes,
                    );
                  }),
          ),
        ],
      ];
      return Scaffold(
        appBar: AppBar(title: Text(_name, overflow: TextOverflow.ellipsis)),
        bottomNavigationBar: actions.isEmpty
            ? null
            : BottomAppBar(
                height: 56,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Row(children: actions),
              ),
        body: SafeArea(
          child: snapshot.hasError
              ? Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        tr(
                          context,
                          '无法读取附件，请检查文件或网络。',
                          'Cannot load the file. Check your connection.',
                        ),
                      ),
                      TextButton(
                        onPressed: () => setState(() {
                          _data = widget.load();
                        }),
                        child: Text(tr(context, '重试', 'Retry')),
                      ),
                    ],
                  ),
                )
              : bytes == null
              ? const Center(child: CircularProgressIndicator())
              : _content(bytes),
        ),
      );
    },
  );

  Widget _content(Uint8List bytes) {
    if (file.isImage) {
      return InteractiveViewer(
        maxScale: 6,
        child: Center(
          child: Image.memory(
            bytes,
            fit: BoxFit.contain,
            semanticLabel: _name,
            errorBuilder: (_, _, _) => _openPrompt(bytes),
          ),
        ),
      );
    }
    if (bytes.length <= 1024 * 1024 &&
        (file.mimeType.startsWith('text/') ||
            {'application/json', 'application/xml'}.contains(file.mimeType))) {
      try {
        final text = utf8.decode(bytes);
        if (text.isNotEmpty) {
          return ListView(
            padding: const EdgeInsets.all(20),
            children: [SelectableText(text)],
          );
        }
      } on FormatException {
        // Let the system viewer handle non-UTF-8 text.
      }
    }
    return _openPrompt(bytes);
  }

  Widget _openPrompt(Uint8List bytes) => Center(
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            attachmentIcon(file),
            size: 56,
            color: Theme.of(context).colorScheme.primary,
          ),
          const SizedBox(height: 16),
          Text(
            _name,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 6),
          Text(
            bytes.length < 1024
                ? '${bytes.length} B'
                : '${(bytes.length / 1024).toStringAsFixed(1)} KB',
          ),
          const SizedBox(height: 24),
          if (!kIsWeb)
            FilledButton.icon(
              icon: const Icon(Icons.open_in_new_rounded),
              onPressed: _busy ? null : () => _open(bytes),
              label: Text(tr(context, '用系统打开', 'Open with system')),
            ),
        ],
      ),
    ),
  );
}
