import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:mime/mime.dart';
import 'package:uuid/uuid.dart';

import '../data/memo.dart';
import '../data/memos_api.dart';
import '../data/notebook.dart';
import 'style.dart';

typedef FnOSLink = ({String name, Uri url});
typedef _Upload = ({PickedAttachment file, Attachment attachment});

void insertFnOSLinks(TextEditingController controller, List<FnOSLink> links) {
  final selection = controller.selection;
  final text = controller.text;
  final start = selection.isValid ? selection.start : text.length;
  final end = selection.isValid ? selection.end : start;
  final images = links
      .map((link) {
        final title = link.name
            .replaceAll(RegExp(r'[\r\n]+'), ' ')
            .replaceAll(r'\', r'\\')
            .replaceAll('[', r'\[')
            .replaceAll(']', r'\]');
        return '![$title](<${link.url}>)';
      })
      .join('\n');
  final insertion =
      '${start > 0 ? '\n\n' : ''}$images${end < text.length ? '\n\n' : '\n'}';
  controller.value = TextEditingValue(
    text: text.replaceRange(start, end, insertion),
    selection: TextSelection.collapsed(offset: start + insertion.length),
  );
}

class FnOSPicker extends StatefulWidget {
  const FnOSPicker({
    super.key,
    required this.api,
    required this.onAttachments,
    required this.onLinks,
  });

  final MemosApi api;
  final ValueChanged<List<Attachment>> onAttachments;
  final ValueChanged<List<FnOSLink>> onLinks;

  @override
  State<FnOSPicker> createState() => _FnOSPickerState();
}

class _FnOSPickerState extends State<FnOSPicker> {
  final _code = TextEditingController();
  final _scroll = ScrollController();
  final _photos = <String, FnOSPhoto>{};
  final _selected = <String, FnOSPhoto>{};
  final _uploads = <_Upload>[];
  FnOSCapabilities? _capabilities;
  Object? _capabilitiesError, _pageError;
  String? _actionError;
  int? _next = 0;
  bool _loadingPage = false;
  bool _working = false;
  bool _links = false;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      if (_scroll.position.extentAfter < 240 &&
          !_working &&
          _pageError == null) {
        unawaited(_loadPage());
      }
    });
    unawaited(_loadCapabilities());
  }

  @override
  void dispose() {
    _code.dispose();
    _scroll.dispose();
    super.dispose();
  }

  String _message(Object error) {
    return switch (error) {
      MemosException(status: 503, message: final message)
          when message?.contains('not saved') == true =>
        tr(
          context,
          '请先在 Memos 的存储设置中保存飞牛网关地址。',
          'Save the fnOS gateway URL in Memos storage settings first.',
        ),
      MemosException(status: 401 || 403) => tr(
        context,
        '飞牛访问被拒绝，请检查账号配对和目录权限。',
        'Access denied. Check your fnOS pairing and folder permissions.',
      ),
      MemosException(status: 404) => tr(
        context,
        '飞牛资源不存在或已不可用。',
        'The fnOS resource is unavailable.',
      ),
      MemosException(status: 413) => tr(
        context,
        '文件超出服务器大小限制。',
        'The file exceeds the server size limit.',
      ),
      MemosException(status: 429) => tr(
        context,
        '飞牛网关繁忙，请稍后重试。',
        'The fnOS gateway is busy. Try again.',
      ),
      _ => tr(
        context,
        '飞牛操作失败，请检查连接后重试。',
        'The fnOS request failed. Check the connection and try again.',
      ),
    };
  }

  String get _storageHint => tr(
    context,
    '上传需要将 Memos 的默认附件存储设为飞牛 NAS。',
    'Set fnOS NAS as the default attachment storage in Memos to upload here.',
  );

  Future<void> _loadCapabilities() async {
    setState(() => _capabilitiesError = null);
    try {
      final capabilities = await widget.api.fnosCapabilities();
      if (!mounted) return;
      setState(() => _capabilities = capabilities);
      if (capabilities.bound && capabilities.library) unawaited(_loadPage());
    } catch (error) {
      if (mounted) setState(() => _capabilitiesError = error);
    }
  }

  Future<void> _loadPage() async {
    final offset = _next;
    if (offset == null || _loadingPage) return;
    setState(() {
      _loadingPage = true;
      _pageError = null;
    });
    try {
      final page = await widget.api.fnosPhotos(offset);
      if (!mounted) return;
      setState(() {
        for (final photo in page.photos) {
          _photos.putIfAbsent(photo.ref, () => photo);
        }
        _next = page.next;
      });
    } catch (error) {
      if (mounted) setState(() => _pageError = error);
    } finally {
      if (mounted) setState(() => _loadingPage = false);
    }
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_working) return;
    setState(() {
      _working = true;
      _actionError = null;
    });
    try {
      await action();
    } catch (error) {
      if (mounted) setState(() => _actionError = _message(error));
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _pair() => _run(() async {
    final code = _code.text.trim();
    if (code.isEmpty) return;
    try {
      await widget.api.pairFnOS(code);
    } on MemosException catch (error) {
      if (!{400, 403, 409}.contains(error.status)) rethrow;
      if (mounted) {
        setState(
          () => _actionError = tr(
            context,
            '配对码无效或已过期。',
            'The pairing code is invalid or expired.',
          ),
        );
      }
      return;
    }
    if (!mounted) return;
    _code.clear();
    await _loadCapabilities();
  });

  Future<void> _insert() => _run(() async {
    final attachments = <Attachment>[];
    final links = <FnOSLink>[];
    Object? failure;
    for (final photo in _selected.values.toList()) {
      try {
        if (_links) {
          final url = await widget.api.fnosDirectLink(photo: photo);
          links.add((name: photo.name, url: url));
        } else {
          attachments.add(await widget.api.referenceFnOSPhoto(photo));
        }
        _selected.remove(photo.ref);
      } catch (error) {
        failure = error;
      }
      if (!mounted) return;
    }
    if (attachments.isNotEmpty) widget.onAttachments(attachments);
    if (links.isNotEmpty) widget.onLinks(links);
    if (failure != null) throw failure;
    Navigator.pop(context);
  });

  Future<void> _upload() => _run(() async {
    var skipped = false;
    if (_uploads.isEmpty) {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.image,
        allowMultiple: true,
        withData: kIsWeb,
      );
      if (!mounted || result == null) return;
      for (final file in result.files) {
        if (file.size > Notebook.maxAttachmentBytes ||
            (kIsWeb ? file.bytes == null : file.path == null)) {
          skipped = true;
          continue;
        }
        _uploads.add((
          file: PickedAttachment(
            file.name,
            kIsWeb ? '' : file.path!,
            bytes: file.bytes,
          ),
          attachment: Attachment(
            id: const Uuid().v4(),
            name: file.name,
            type: lookupMimeType(file.name) ?? 'application/octet-stream',
          ),
        ));
      }
    }
    if (_uploads.any((item) => item.attachment.remote == null) &&
        await widget.api.fnosIsDefaultStorage() == false) {
      if (mounted) setState(() => _actionError = _storageHint);
      return;
    }
    if (!mounted) return;
    final links = <FnOSLink>[];
    String? failure;
    for (final item in _uploads.toList()) {
      var pending = item;
      try {
        if (item.attachment.remote == null) {
          final bytes = await item.file.read();
          if (bytes.length > Notebook.maxAttachmentBytes) {
            _uploads.remove(item);
            skipped = true;
            continue;
          }
          final attachment = await widget.api.upload(item.attachment, bytes);
          if (!mounted) return;
          pending = (file: item.file, attachment: attachment);
          _uploads[_uploads.indexOf(item)] = pending;
        }
        final url = await widget.api.fnosDirectLink(
          attachment: pending.attachment,
        );
        links.add((name: pending.attachment.name, url: url));
        _uploads.remove(pending);
      } catch (error) {
        if (!mounted) return;
        failure =
            pending.attachment.remote != null &&
                error is MemosException &&
                error.status == 404
            ? _storageHint
            : _message(error);
      }
      if (!mounted) return;
    }
    if (links.isNotEmpty) widget.onLinks(links);
    if (failure != null || skipped) {
      setState(
        () => _actionError = [
          ?failure,
          if (skipped)
            tr(
              context,
              '已跳过无法读取或超过 24 MB 的文件。',
              'Skipped unreadable files and files over 24 MB.',
            ),
        ].join('\n'),
      );
    } else if (_selected.isEmpty) {
      Navigator.pop(context);
    }
  });

  Widget _retry(String message, VoidCallback retry) => Center(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(message, textAlign: TextAlign.center),
        TextButton(onPressed: retry, child: Text(tr(context, '重试', 'Retry'))),
      ],
    ),
  );

  Widget _pairing() => ListView(
    children: [
      Text(
        tr(
          context,
          '在飞牛照片网关生成一次性配对码，然后在这里输入。',
          'Generate a one-time pairing code in the fnOS Photo Gateway and enter it here.',
        ),
      ),
      const SizedBox(height: 16),
      TextField(
        controller: _code,
        enabled: !_working,
        autocorrect: false,
        enableSuggestions: false,
        decoration: InputDecoration(
          labelText: tr(context, '配对码', 'Pairing code'),
        ),
        onSubmitted: (_) => _pair(),
      ),
      const SizedBox(height: 12),
      FilledButton(
        onPressed: _working ? null : _pair,
        child: Text(tr(context, '配对', 'Pair')),
      ),
    ],
  );

  Widget _library(FnOSCapabilities capabilities) {
    if (!capabilities.library) {
      return Center(
        child: Text(
          tr(context, '飞牛尚未启用相册索引。', 'The fnOS photo index is unavailable.'),
        ),
      );
    }
    if (_photos.isEmpty && _pageError != null) {
      return _retry(_message(_pageError!), _loadPage);
    }
    if (_photos.isEmpty && _next == null) {
      return Center(
        child: Text(tr(context, '相册里没有可选照片。', 'No photos available.')),
      );
    }
    final photos = _photos.values.toList();
    return GridView.builder(
      controller: _scroll,
      itemCount: photos.length,
      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: 150,
        crossAxisSpacing: 8,
        mainAxisSpacing: 8,
      ),
      itemBuilder: (context, index) {
        final photo = photos[index];
        final selected = _selected.containsKey(photo.ref);
        return _PhotoTile(
          key: ValueKey(photo.ref),
          api: widget.api,
          photo: photo,
          selected: selected,
          onTap: _working
              ? null
              : () => setState(() {
                  if (selected) {
                    _selected.remove(photo.ref);
                  } else {
                    _selected[photo.ref] = photo;
                  }
                }),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final capabilities = _capabilities;
    final bound = capabilities?.bound == true;
    final library = capabilities?.library == true;
    final direct = capabilities?.direct == true;
    final canUpload = direct && capabilities?.writable == true;
    return PopScope(
      canPop: !_working,
      child: Scaffold(
        appBar: AppBar(title: Text(tr(context, '飞牛相册', 'fnOS Photos'))),
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 800),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      child: _capabilitiesError != null
                          ? _retry(
                              _message(_capabilitiesError!),
                              _loadCapabilities,
                            )
                          : capabilities == null
                          ? const Center(child: CircularProgressIndicator())
                          : bound
                          ? _library(capabilities)
                          : _pairing(),
                    ),
                    if (_loadingPage || _working)
                      const LinearProgressIndicator(),
                    if (bound &&
                        library &&
                        !_loadingPage &&
                        _next != null &&
                        (_photos.isNotEmpty || _pageError == null))
                      TextButton(
                        onPressed: _working ? null : _loadPage,
                        child: Text(
                          _pageError == null
                              ? tr(context, '加载更多', 'Load more')
                              : tr(context, '重试加载', 'Retry loading'),
                        ),
                      ),
                    if (_actionError case final error?) Text(error),
                    if (bound) ...[
                      if (_links || canUpload)
                        Text(
                          tr(
                            context,
                            '任何获得长期直链的人均可查看图片。',
                            'Anyone with a direct link can view the image.',
                          ),
                        ),
                      Wrap(
                        spacing: 8,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          if (direct)
                            FilterChip(
                              label: Text(tr(context, '插入直链', 'Insert links')),
                              selected: _links,
                              onSelected: _working
                                  ? null
                                  : (value) => setState(() => _links = value),
                            ),
                          if (canUpload)
                            OutlinedButton.icon(
                              onPressed: _working ? null : _upload,
                              icon: const Icon(Icons.upload_outlined),
                              label: Text(
                                _uploads.isEmpty
                                    ? tr(
                                        context,
                                        '上传到飞牛并插入直链',
                                        'Upload to fnOS and insert links',
                                      )
                                    : tr(context, '重试上传', 'Retry upload'),
                              ),
                            ),
                          if (library)
                            FilledButton(
                              onPressed: _working || _selected.isEmpty
                                  ? null
                                  : _insert,
                              child: Text(
                                _links
                                    ? tr(
                                        context,
                                        '插入直链（${_selected.length}）',
                                        'Insert links (${_selected.length})',
                                      )
                                    : tr(
                                        context,
                                        '添加附件（${_selected.length}）',
                                        'Add attachments (${_selected.length})',
                                      ),
                              ),
                            ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PhotoTile extends StatefulWidget {
  const _PhotoTile({
    super.key,
    required this.api,
    required this.photo,
    required this.selected,
    required this.onTap,
  });

  final MemosApi api;
  final FnOSPhoto photo;
  final bool selected;
  final VoidCallback? onTap;

  @override
  State<_PhotoTile> createState() => _PhotoTileState();
}

class _PhotoTileState extends State<_PhotoTile> {
  late final _preview = widget.api.fnosPreview(widget.photo);

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Semantics(
      selected: widget.selected,
      button: true,
      child: Material(
        color: colors.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(12),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: widget.onTap,
          child: Stack(
            fit: StackFit.expand,
            children: [
              FutureBuilder(
                future: _preview,
                builder: (context, snapshot) => switch (snapshot.data) {
                  final bytes? => Image.memory(
                    bytes,
                    fit: BoxFit.cover,
                    cacheWidth: 340,
                    errorBuilder: (_, _, _) =>
                        const Icon(Icons.broken_image_outlined),
                  ),
                  null => Icon(
                    snapshot.hasError
                        ? Icons.broken_image_outlined
                        : Icons.image_outlined,
                  ),
                },
              ),
              Align(
                alignment: Alignment.bottomCenter,
                child: ColoredBox(
                  color: colors.scrim.withValues(alpha: .65),
                  child: SizedBox(
                    width: double.infinity,
                    child: Padding(
                      padding: const EdgeInsets.all(5),
                      child: Text(
                        widget.photo.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: Colors.white),
                      ),
                    ),
                  ),
                ),
              ),
              if (widget.selected)
                Align(
                  alignment: Alignment.topRight,
                  child: Padding(
                    padding: const EdgeInsets.all(6),
                    child: CircleAvatar(
                      radius: 13,
                      backgroundColor: colors.primary,
                      foregroundColor: colors.onPrimary,
                      child: const Icon(Icons.check, size: 18),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
