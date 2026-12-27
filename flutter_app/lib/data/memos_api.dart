import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

import 'memo.dart';

class MemosException implements Exception {
  const MemosException(this.status, [this.message]);
  final int status;
  final String? message;
}

class ClientCertificate {
  const ClientCertificate(this.name, this.bytes, this.password);
  final String name, password;
  final List<int> bytes;

  factory ClientCertificate.fromJson(Json json) => ClientCertificate(
    json['name'] as String,
    base64Decode(json['data'] as String),
    json['password'] as String,
  );

  Json toJson() => {
    'name': name,
    'data': base64Encode(bytes),
    'password': password,
  };

  SecurityContext securityContext() {
    final context = SecurityContext(withTrustedRoots: true);
    if (!Platform.isIOS) {
      context.useCertificateChainBytes(bytes, password: password);
    }
    context.usePrivateKeyBytes(bytes, password: password);
    return context;
  }
}

typedef MemoPage = ({List<Memo> memos, String? next});
typedef BookmarkSnapshot = ({Memo memo, bool liveOnly});
typedef BookmarkPage = ({List<BookmarkSnapshot> snapshots, String? next});
typedef MemoProfile = ({
  String name,
  String username,
  String label,
  String? avatar,
  String description,
});
typedef ServerInfo = ({String? version, String? visibility});
typedef FnOSCapabilities = ({
  bool bound,
  bool library,
  bool writable,
  bool direct,
});
typedef FnOSPhoto = ({String name, String ref});
typedef FnOSPage = ({List<FnOSPhoto> photos, int? next});

class MemosApi {
  MemosApi(
    this.account,
    this.token, {
    http.Client? client,
    SecurityContext? tls,
  }) : _client =
           client ??
           (tls == null ? http.Client() : IOClient(HttpClient(context: tls))),
       _externalClient = tls == null ? null : http.Client();

  final Account account;
  final String token;
  final http.Client _client;
  final http.Client? _externalClient;
  bool get legacy => account.api == ApiVersion.legacy;
  bool get calendar => account.api == ApiVersion.calendar;
  Future<bool>? _moments;
  final _profiles = <String, Future<MemoProfile>>{};
  String get _prefix => account.api == ApiVersion.calendar ? 'api/' : 'api/v1/';
  String get _memos => legacy ? 'memo' : 'memos';
  Uri get base => Uri.parse(account.url);

  static Uri serverUri(String text) {
    final uri = Uri.tryParse(text.trim());
    if (uri == null ||
        !{'https', 'http'}.contains(uri.scheme) ||
        uri.host.isEmpty ||
        uri.hasQuery ||
        uri.hasFragment ||
        uri.userInfo.isNotEmpty) {
      throw const FormatException();
    }
    return uri.replace(path: '${uri.path.replaceFirst(RegExp(r'/+$'), '')}/');
  }

  static Future<Account> authenticate(
    String url,
    String token, {
    http.Client? client,
    SecurityContext? tls,
  }) async {
    final base = serverUri(url).toString();
    // Authenticate against the gateway appropriate for the server generation.
    for (final version in ApiVersion.values.reversed) {
      final api = MemosApi(
        Account('', base, '', '', version),
        token,
        client: client,
        tls: tls,
      );
      try {
        final response = await api._request(
          'GET',
          api.legacy ? 'user/me' : 'auth/me',
        );
        final json = api.legacy
            ? response as Json
            : (response as Json)['user'] as Json?;
        final user = json?[api.legacy ? 'id' : 'name']?.toString();
        if (user == null || user.isEmpty) throw const MemosException(401);
        final label =
            (json?['displayName'] ??
                    json?['nickname'] ??
                    json?['username'] ??
                    user)
                .toString();
        return Account(
          jsonEncode([base, user]),
          base,
          user,
          label.isEmpty ? user : label,
          version,
        );
      } on MemosException catch (error) {
        if (!{404, 405, 410}.contains(error.status)) rethrow;
      } on FormatException {
        // Some servers respond with their HTML frontend on an unknown path.
      } finally {
        if (client == null) api.close();
      }
    }
    throw const MemosException(404);
  }

  void close() {
    _client.close();
    _externalClient?.close();
  }

  Future<http.Response> _send(
    http.BaseRequest request, {
    bool authorize = true,
  }) async {
    request.followRedirects = false;
    if (authorize) request.headers['Authorization'] = 'Bearer $token';
    final client = authorize ? _client : _externalClient ?? _client;
    final response = await client
        .send(request)
        .then(http.Response.fromStream)
        .timeout(const Duration(seconds: 25));
    if (response.statusCode < 200 || response.statusCode >= 300) {
      String? message;
      if (response.headers['content-type']?.startsWith('application/json') ==
          true) {
        try {
          final body = jsonDecode(utf8.decode(response.bodyBytes));
          if (body is Json && body['message'] is String) {
            message = body['message'] as String;
          }
        } on FormatException {
          // A proxy may return a different error envelope.
        }
      }
      throw MemosException(response.statusCode, message);
    }
    return response;
  }

  Future<dynamic> _request(
    String method,
    String route, {
    Json? body,
    Map<String, String>? query,
    bool fnos = false,
  }) async {
    final request = http.Request(
      method,
      base
          .resolve('${fnos ? 'file/fnos/' : _prefix}$route')
          .replace(queryParameters: query),
    );
    request.headers['Accept'] = 'application/json';
    if (body != null) {
      request.headers['Content-Type'] = 'application/json; charset=utf-8';
      request.body = jsonEncode(body);
    }
    final response = await _send(request);
    return response.bodyBytes.isEmpty
        ? null
        : jsonDecode(utf8.decode(response.bodyBytes));
  }

  String _memoPath(String id) =>
      '$_memos/${Uri.encodeComponent(id.split('/').last)}';

  String _userPath(String name) =>
      'users/${Uri.encodeComponent(name.split('/').last)}';

  String? _next(Json json, String? cursor) {
    final next = json['nextPageToken'] as String?;
    return next == null || next.isEmpty || next == cursor ? null : next;
  }

  MemoReaction _reaction(Json json) => (
    name: json['name'] as String? ?? '',
    creator: json['creator'] as String? ?? '',
    type: json['reactionType'] as String? ?? '',
  );

  DateTime _date(dynamic value) {
    if (value is num) {
      return DateTime.fromMillisecondsSinceEpoch(
        value.toInt() * 1000,
        isUtc: true,
      );
    }
    return DateTime.tryParse(value?.toString() ?? '') ?? DateTime.utc(1970);
  }

  Attachment _attachment(Json json, {Attachment? local}) {
    final remoteId = json[legacy ? 'id' : 'name'].toString();
    final name = json['filename'] as String? ?? local?.name ?? 'Attachment';
    final key = json['uid'] ?? json['name'];
    final route = legacy
        ? [
            'o',
            'r',
            if (key != null && key != '')
              key.toString()
            else ...[
              remoteId,
              (json['publicId'] ?? name).toString(),
            ],
          ]
        : ['file', ...remoteId.split('/'), name];
    return Attachment(
      id: local?.id ?? remoteId,
      name: name,
      type:
          json['type'] as String? ?? local?.type ?? 'application/octet-stream',
      path: local?.path,
      url: (json['externalLink'] as String?)?.isNotEmpty == true
          ? base.resolve(json['externalLink'] as String).toString()
          : base.resolve(route.map(Uri.encodeComponent).join('/')).toString(),
      remote: legacy ? {'id': json['id']} : {'name': remoteId},
    );
  }

  Memo _memo(Json json) {
    final id = json[legacy ? 'id' : 'name'].toString();
    return Memo(
      id: 'remote:$id',
      remoteId: id,
      content: json['content'] as String? ?? '',
      created: _date(json[legacy ? 'createdTs' : 'createTime']),
      updated: _date(json[legacy ? 'updatedTs' : 'updateTime']),
      pinned: json['pinned'] == true,
      archived: json[legacy ? 'rowStatus' : 'state'] == 'ARCHIVED',
      visibility: json['visibility'] as String? ?? 'PRIVATE',
      attachments:
          (json[legacy ? 'resourceList' : 'attachments'] as List? ?? [])
              .cast<Json>()
              .map(_attachment)
              .toList(),
      serverTags: (json['tags'] as List? ?? []).cast<String>(),
      author:
          json['creatorName']?.toString() ??
          json['creator']?.toString().split('/').last,
      location: json['location'] as Json?,
      creator: json['creator']?.toString(),
      parent: switch (json['parent']) {
        final String parent when parent.isNotEmpty => parent,
        _ => null,
      },
      space: json['space'] as String?,
      reactions: calendar
          ? (json['reactions'] as List? ?? [])
                .cast<Json>()
                .map(_reaction)
                .toList()
          : const [],
      commentCount: json['commentCount'] as int? ?? 0,
      bookmarked: json['bookmarked'] == true,
    );
  }

  Future<List<Memo>> list({
    bool archived = false,
    bool includeComments = false,
  }) async {
    if (legacy) {
      final response = await _request(
        'GET',
        _memos,
        query: {
          'creatorId': account.user,
          'rowStatus': archived ? 'ARCHIVED' : 'NORMAL',
        },
      );
      return (response as List).cast<Json>().map(_memo).toList();
    }
    final memos = <Memo>[];
    final seen = <String>{};
    var cursor = '';
    do {
      final response =
          await _request(
                'GET',
                _memos,
                query: {
                  'pageSize': '100',
                  'state': archived ? 'ARCHIVED' : 'NORMAL',
                  'filter': 'creator == ${jsonEncode(account.user)}',
                  if (cursor.isNotEmpty) 'pageToken': cursor,
                },
              )
              as Json;
      final rows = (response['memos'] as List? ?? []).cast<Json>();
      memos.addAll(
        rows
            .where(
              (row) =>
                  (calendar && includeComments) ||
                  (row['parent'] as String? ?? '').isEmpty,
            )
            .map(_memo),
      );
      cursor = response['nextPageToken'] as String? ?? '';
      if (cursor.isNotEmpty && !seen.add(cursor)) throw const FormatException();
    } while (cursor.isNotEmpty);
    return memos;
  }

  Future<MemoPage> explore([String? cursor, bool moments = false]) async {
    const size = 20;
    if (legacy) {
      final offset = int.parse(cursor ?? '0');
      final rows =
          (await _request(
                    'GET',
                    'memo/all',
                    query: {'limit': '$size', 'offset': '$offset'},
                  )
                  as List)
              .cast<Json>();
      return (
        memos: rows
            .where((row) => ['PUBLIC', 'PROTECTED'].contains(row['visibility']))
            .map(_memo)
            .toList(),
        next: rows.length < size ? null : '${offset + rows.length}',
      );
    }
    final response =
        await _request(
              'GET',
              _memos,
              query: {
                'pageSize': '$size',
                'filter': moments
                    ? 'parent == null'
                    : 'visibility in ["PUBLIC", "PROTECTED"]',
                if (moments) 'state': 'NORMAL',
                if (moments) 'orderBy': 'create_time desc',
                'pageToken': ?cursor,
              },
            )
            as Json;
    final next = response['nextPageToken'] as String?;
    final rows = (response['memos'] as List? ?? []).cast<Json>();
    return (
      memos: rows
          .where((row) => (row['parent'] as String? ?? '').isEmpty)
          .map(_memo)
          .toList(),
      next: next == null || next.isEmpty || next == cursor ? null : next,
    );
  }

  Future<MemoPage> _socialMemos(
    String filter,
    String order,
    int size,
    String? cursor,
  ) async {
    final response =
        await _request(
              'GET',
              _memos,
              query: {
                'state': 'NORMAL',
                'filter': filter,
                'orderBy': order,
                'pageSize': '$size',
                'pageToken': ?cursor,
              },
            )
            as Json;
    return (
      memos: (response['memos'] as List? ?? [])
          .cast<Json>()
          .map(_memo)
          .toList(),
      next: _next(response, cursor),
    );
  }

  Future<MemoPage> comments(String parent, [String? cursor]) async {
    final page = await _socialMemos(
      'parent == ${jsonEncode(parent)}',
      'create_time asc',
      3,
      cursor,
    );
    return (
      memos: page.memos.where((memo) => memo.parent == parent).toList(),
      next: page.next,
    );
  }

  Future<MemoPage> authorMemos(String user, [String? cursor]) async {
    final page = await _socialMemos(
      'creator == ${jsonEncode(user)} && parent == null',
      'pinned desc, create_time desc',
      20,
      cursor,
    );
    return (
      memos: page.memos
          .where((memo) => memo.parent == null && memo.creator == user)
          .toList(),
      next: page.next,
    );
  }

  Future<Memo> getMemo(String id) async =>
      _memo(await _request('GET', _memoPath(id)) as Json);

  Future<MemoReaction> like(String id) async => _reaction(
    await _request(
          'POST',
          '${_memoPath(id)}/reactions',
          body: {
            'reaction': {'reactionType': '👍'},
          },
        )
        as Json,
  );

  Future<void> unlike(String id, MemoReaction reaction) async {
    final name = reaction.name.split('/');
    if (reaction.creator != account.user ||
        reaction.type != '👍' ||
        name.length != 4 ||
        name[0] != 'memos' ||
        name[1] != id.split('/').last ||
        name[2] != 'reactions' ||
        name[3].isEmpty) {
      throw const FormatException('Invalid like');
    }
    try {
      await _request(
        'DELETE',
        '${_memoPath(id)}/reactions/${Uri.encodeComponent(name.last)}',
      );
    } on MemosException catch (error) {
      if (error.status != 404) rethrow;
    }
  }

  Future<void> setBookmarked(String id, bool value) async {
    if (!await supportsMoments()) throw const MemosException(501);
    await _request(
      'PATCH',
      _memoPath(id),
      query: {'updateMask': 'bookmarked'},
      body: {'bookmarked': value},
    );
  }

  Future<BookmarkPage> bookmarks({
    String query = '',
    String? cursor,
    int size = 20,
  }) async {
    final result = await _request(
      'GET',
      'memos:bookmarkSnapshots',
      query: {
        'pageSize': '$size',
        'pageToken': ?cursor,
        if (query.isNotEmpty) 'query': query,
      },
    );
    if (result is! Json || result['snapshots'] is! List) {
      throw const FormatException('Invalid bookmark response');
    }
    return (
      snapshots: [
        for (final row in (result['snapshots'] as List).cast<Json>())
          (memo: _memo(row), liveOnly: row['liveOnly'] == true),
      ],
      next: _next(result, cursor),
    );
  }

  Future<bool> supportsMoments() =>
      calendar ? _moments ??= _probeMoments() : Future.value(false);

  Future<bool> _probeMoments() async {
    try {
      await bookmarks(size: 1);
      return true;
    } on MemosException catch (error) {
      if ({404, 405, 410, 501}.contains(error.status)) return false;
    } on FormatException {
      // A reverse proxy may return a frontend page for unknown REST routes.
      return false;
    } catch (_) {
      // Recheck after a transient failure.
    }
    _moments = null;
    return false;
  }

  Future<void> deleteBookmark(String id) async {
    await _request('DELETE', '${_memoPath(id)}/bookmarkSnapshot');
  }

  Future<MemoProfile> profile(String user) {
    if (_profiles.length >= 200 && !_profiles.containsKey(user)) {
      _profiles.clear();
    }
    return _profiles[user] ??= _loadProfile(user).catchError((
      Object error,
      StackTrace stack,
    ) {
      _profiles.remove(user);
      Error.throwWithStackTrace(error, stack);
    });
  }

  Future<MemoProfile> _loadProfile(String user) async {
    final json = await _request('GET', _userPath(user)) as Json;
    final username = json['username'] as String? ?? user.split('/').last;
    final displayName = json['displayName'] as String?;
    final avatar = json['avatarUrl'] as String?;
    return (
      name: user,
      username: username,
      label: displayName == null || displayName.isEmpty
          ? username
          : displayName,
      avatar: avatar == null || avatar.isEmpty ? null : avatar,
      description: json['description'] as String? ?? '',
    );
  }

  String get _general => '${_userPath(account.user)}/settings/GENERAL';

  Future<String> cover() async {
    final json = await _request('GET', _general) as Json;
    return (json['generalSetting'] as Json?)?['coverUrl'] as String? ?? '';
  }

  Future<void> updateCover(String url) async {
    if (!await supportsMoments()) throw const MemosException(501);
    await _request(
      'PATCH',
      _general,
      query: {'updateMask': 'coverUrl'},
      body: {
        'generalSetting': {'coverUrl': url},
      },
    );
  }

  Future<ServerInfo> info() async {
    Future<Json?> read(String route) async {
      try {
        return await _request('GET', route) as Json?;
      } on Exception {
        return null;
      }
    }

    final results = await Future.wait([
      read(legacy ? 'status' : 'instance/profile'),
      read(legacy ? 'user/me' : '${account.user}/settings/GENERAL'),
    ]);
    final profile = legacy ? (results[0]?['profile']) : results[0];
    final user = results[1];
    String? visibility;
    if (legacy && user?['userSettingList'] is List) {
      for (final setting in user!['userSettingList'] as List) {
        if (setting is Json && setting['key'] == 'memo-visibility') {
          visibility = setting['value']?.toString().replaceAll('"', '');
        }
      }
    }
    final general = user?['generalSetting'];
    if (general is Json) visibility = general['memoVisibility'] as String?;
    return (
      version: profile is Json ? profile['version'] as String? : null,
      visibility: visibility,
    );
  }

  Future<bool> hasFnOSGateway() async {
    if (legacy) return false;
    try {
      final response = await _send(
        http.Request('GET', base.resolve('file/fnos/status'))
          ..headers['Accept'] = 'application/json',
      );
      return response.headers['content-type']?.startsWith('application/json') ==
              true &&
          jsonDecode(utf8.decode(response.bodyBytes)) == 'gateway';
    } on MemosException catch (error) {
      if ({404, 405, 410}.contains(error.status)) return false;
      rethrow;
    }
  }

  Future<FnOSCapabilities> fnosCapabilities() async {
    final json = await _request('GET', 'capabilities', fnos: true) as Json;
    return (
      bound: json['bound'] == true,
      library: json['library'] != false,
      writable: json['writable'] == true,
      direct: json['direct'] == true && json['durableDirect'] != false,
    );
  }

  Future<void> pairFnOS(String code) async {
    await _request('POST', 'bindings', fnos: true, body: {'code': code});
  }

  Future<FnOSPage> fnosPhotos(int offset) async {
    final json =
        await _request(
              'GET',
              'library',
              fnos: true,
              query: {'offset': '$offset'},
            )
            as Json;
    final next = json['next'] as int? ?? 0;
    return (
      photos: (json['items'] as List? ?? []).cast<Json>().map((photo) {
        return (name: photo['name'] as String, ref: photo['ref'] as String);
      }).toList(),
      next: next > offset ? next : null,
    );
  }

  Map<String, String> _fnosPhotoQuery(FnOSPhoto photo) => {
    'name': photo.name,
    'ref': photo.ref,
  };

  Future<Uint8List> fnosPreview(FnOSPhoto photo) async {
    final url = base
        .resolve('file/fnos/preview')
        .replace(queryParameters: _fnosPhotoQuery(photo));
    for (var attempt = 0; ; attempt++) {
      try {
        final response = await _send(http.Request('GET', url));
        return response.bodyBytes;
      } on MemosException catch (error) {
        if (attempt >= 2 || !{429, 503}.contains(error.status)) rethrow;
        await Future<void>.delayed(Duration(milliseconds: 300 * (attempt + 1)));
      }
    }
  }

  Future<Attachment> referenceFnOSPhoto(FnOSPhoto photo) async {
    final json =
        await _request(
              'POST',
              'resolve',
              fnos: true,
              query: _fnosPhotoQuery(photo),
            )
            as Json;
    return _attachment(json);
  }

  Future<Uri> fnosDirectLink({FnOSPhoto? photo, Attachment? attachment}) async {
    final json =
        await _request(
              'POST',
              'direct',
              fnos: true,
              body: {
                'durable': true,
                if (photo != null) 'ref': photo.ref,
                if (attachment != null)
                  'attachment': attachment.remote!['name'],
              },
            )
            as Json;
    final url = Uri.parse(json['url'] as String);
    if (!{'http', 'https'}.contains(url.scheme) ||
        url.host.isEmpty ||
        url.userInfo.isNotEmpty ||
        int.tryParse('${json['expiresAt']}') != 0) {
      throw const FormatException('Invalid durable fnOS link');
    }
    return url;
  }

  // Only instance admins can read the setting. Other users rely on the
  // gateway's direct endpoint to confirm the uploaded object is on fnOS.
  Future<bool?> fnosIsDefaultStorage() async {
    try {
      final json = await _request('GET', 'instance/settings/STORAGE') as Json;
      final storage = json['storageSetting'] as Json?;
      final id = storage?['defaultStorageId'];
      final stores = storage?['storages'] as List?;
      if (id == null || stores == null) return null;
      return stores.cast<Json>().any(
        (item) => item['id'] == id && {'FNOS', 4}.contains(item['type']),
      );
    } on MemosException catch (error) {
      if ({403, 404, 405, 501}.contains(error.status)) return null;
      rethrow;
    }
  }

  Future<Attachment> upload(Attachment attachment, Uint8List bytes) async {
    final dynamic result;
    if (legacy) {
      final request = http.MultipartRequest(
        'POST',
        base.resolve('${_prefix}resource/blob'),
      );
      request.files.add(
        http.MultipartFile.fromBytes('file', bytes, filename: attachment.name),
      );
      final response = await _send(request);
      result = jsonDecode(utf8.decode(response.bodyBytes));
    } else {
      if (account.api == ApiVersion.calendar) {
        final uploaded = await _uploadChunks(attachment, bytes);
        if (uploaded != null) return uploaded;
      }
      result = await _request(
        'POST',
        'attachments',
        body: {
          'filename': attachment.name,
          'type': attachment.type,
          'content': base64Encode(bytes),
        },
      );
    }
    return _attachment(result as Json, local: attachment);
  }

  Future<Attachment?> _uploadChunks(
    Attachment attachment,
    Uint8List bytes,
  ) async {
    final uid = attachment.id;
    final hasUid = RegExp(
      r'^[a-zA-Z0-9](?:[a-zA-Z0-9-]{0,34}[a-zA-Z0-9])?$',
    ).hasMatch(uid);
    Future<Json> send(Json body) async =>
        await _request('POST', 'attachments:upload', body: body) as Json;
    Future<Attachment> existing() async => _attachment(
      await _request('GET', 'attachments/${Uri.encodeComponent(uid)}') as Json,
      local: attachment,
    );

    final Json initial;
    try {
      initial = await send({
        'spec': {
          'attachment': {'filename': attachment.name, 'type': attachment.type},
          'totalSize': '${bytes.length}',
          if (hasUid) 'attachmentId': uid,
        },
      });
    } on MemosException catch (error) {
      if ({404, 405, 501}.contains(error.status)) return null;
      if (hasUid && error.status == 409) return existing();
      rethrow;
    } on FormatException {
      // Some older deployments serve their SPA on an unknown API route.
      return null;
    }
    final id = initial['uploadId'] as String?;
    final max = initial['maxChunkSize'] as int? ?? 0;
    var offset = int.tryParse('${initial['committedSize']}') ?? -1;
    if (id == null ||
        id.isEmpty ||
        max <= 0 ||
        offset < 0 ||
        offset > bytes.length ||
        (!hasUid && offset != 0)) {
      throw const FormatException('Invalid attachment upload session');
    }
    final chunkSize = max.clamp(1, 2 * 1024 * 1024);
    while (true) {
      final end = (offset + chunkSize).clamp(0, bytes.length);
      final last = end == bytes.length;
      final chunk = {
        'uploadId': id,
        'writeOffset': '$offset',
        'data': base64Encode(Uint8List.sublistView(bytes, offset, end)),
        'finishWrite': last,
      };
      late final Json result;
      for (var attempt = 0; ; attempt++) {
        try {
          result = await send(chunk);
          break;
        } on MemosException catch (error) {
          if (hasUid && last && {409, 500}.contains(error.status)) {
            // A previous session may have saved the attachment before its
            // response was lost. The server can report a duplicate as 500.
            try {
              return await existing();
            } on MemosException catch (lookup) {
              if (lookup.status != 404) rethrow;
            }
          }
          if (attempt >= 2 || error.status != 503) rethrow;
        } on TimeoutException {
          if (attempt >= 2) rethrow;
        } on http.ClientException {
          if (attempt >= 2) rethrow;
        }
      }
      if (int.tryParse('${result['committedSize']}') != end) {
        throw const FormatException('Unexpected attachment upload offset');
      }
      if (last) {
        return _attachment(result['attachment'] as Json, local: attachment);
      }
      offset = end;
    }
  }

  Json _content(Memo memo, Set<MemoField> fields) => {
    if (fields.contains(MemoField.content)) 'content': memo.content,
    if (fields.contains(MemoField.visibility)) 'visibility': memo.visibility,
    if (fields.contains(MemoField.attachments))
      if (legacy)
        'resourceIdList': memo.attachments
            .map((file) => file.remote!['id'])
            .toList()
      else
        'attachments': memo.attachments.map((file) => file.remote!).toList(),
  };

  Future<String> create(Memo memo) async {
    final parent = memo.parent;
    if (parent != null && !await supportsMoments()) {
      throw const MemosException(501);
    }
    Json json;
    try {
      json =
          await _request(
                'POST',
                _memos,
                query: parent == null ? null : {'memoId': memo.id},
                body: {
                  ..._content(memo, MemoField.values.toSet()),
                  'parent': ?parent,
                  if (parent != null && memo.visibility == 'SPACE')
                    'space': memo.space,
                  if (legacy)
                    'createdTs': memo.created.millisecondsSinceEpoch ~/ 1000
                  else
                    'createTime': memo.created.toUtc().toIso8601String(),
                  if (!legacy && memo.location != null)
                    'location': memo.location,
                },
              )
              as Json;
    } on MemosException catch (error) {
      // The create may have committed before a connection failure. A stable
      // client UID makes replay safe; verify ownership and parent on conflict.
      if (parent == null || error.status != 409) rethrow;
      final existing = await getMemo(memo.id);
      if (existing.parent != parent || existing.creator != account.user) {
        rethrow;
      }
      return existing.remoteId!;
    }
    if (parent != null && json['parent'] != parent) {
      throw const FormatException('Server did not return the comment parent');
    }
    final id = json[legacy ? 'id' : 'name']?.toString();
    if (id == null || id.isEmpty) throw const FormatException();
    return id;
  }

  Future<void> update(Memo memo, {Set<MemoField>? fields}) async {
    final id = memo.remoteId!;
    final changed =
        fields ??
        (memo.changes.isEmpty ? MemoField.values.toSet() : memo.changes);
    final body = _content(memo, changed);
    if (changed.contains(MemoField.state)) {
      body[legacy ? 'rowStatus' : 'state'] = memo.archived
          ? 'ARCHIVED'
          : 'NORMAL';
    }
    if (legacy) {
      if (body.isNotEmpty) {
        await _request(
          'PATCH',
          _memoPath(id),
          body: {...body, 'id': int.parse(id)},
        );
      }
      if (changed.contains(MemoField.pinned)) {
        await _request(
          'POST',
          '${_memoPath(id)}/organizer',
          body: {'pinned': memo.pinned},
        );
      }
      return;
    }
    if (changed.contains(MemoField.pinned)) body['pinned'] = memo.pinned;
    if (body.isEmpty) return;
    final mask = MemoField.values
        .where(changed.contains)
        .map((field) => field.name)
        .join(',');
    await _request(
      'PATCH',
      _memoPath(id),
      body: body,
      query: {'updateMask': mask},
    );
  }

  Future<void> delete(String id) async {
    try {
      await _request('DELETE', _memoPath(id));
    } on MemosException catch (error) {
      if (error.status != 404) rethrow;
    }
  }

  Future<Uint8List> download(String url) async {
    final uri = Uri.parse(url);
    if (!{'http', 'https'}.contains(uri.scheme)) throw const FormatException();
    final response = await _send(
      http.Request('GET', uri),
      authorize: owns(uri),
    );
    return response.bodyBytes;
  }

  bool owns(Uri uri) =>
      uri.origin == base.origin && uri.path.startsWith(base.path);
}
