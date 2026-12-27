import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moe_memos/data/memo.dart';
import 'package:moe_memos/data/memos_api.dart';

http.Response jsonResponse(Object data) => http.Response.bytes(
  utf8.encode(jsonEncode(data)),
  200,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

void main() {
  const host = 'https://notes.example.net/notes/';
  test('detects the three REST routes through a server subdirectory', () async {
    for (final (version, route, response) in [
      (
        ApiVersion.calendar,
        '/notes/api/auth/me',
        {
          'user': {'name': 'users/alex'},
        },
      ),
      (
        ApiVersion.versioned,
        '/notes/api/v1/auth/me',
        {
          'user': {'name': 'users/alex'},
        },
      ),
      (
        ApiVersion.legacy,
        '/notes/api/v1/user/me',
        {'id': 3, 'nickname': 'Alex'},
      ),
    ]) {
      final client = MockClient((request) async {
        expect(request.headers['Authorization'], 'Bearer secret');
        if (request.url.path == route) return jsonResponse(response);
        return http.Response('', 404);
      });
      final account = await MemosApi.authenticate(
        host,
        'secret',
        client: client,
      );
      expect(account.api, version);
      expect(account.url, host);
      client.close();
    }
  });

  test('loads the complete personal feed and excludes replies', () async {
    final client = MockClient((request) async {
      expect(request.url.path, '/notes/api/memos');
      expect(request.url.queryParameters['state'], 'ARCHIVED');
      expect(request.url.queryParameters['filter'], 'creator == "users/alex"');
      return request.url.queryParameters['pageToken'] == 'next'
          ? jsonResponse({
              'memos': [
                {'name': 'memos/two', 'state': 'ARCHIVED', 'content': '归档 #工作'},
              ],
            })
          : jsonResponse({
              'memos': [
                {'name': 'memos/one'},
                {'name': 'memos/reply', 'parent': 'memos/one'},
              ],
              'nextPageToken': 'next',
            });
    });
    final api = MemosApi(
      const Account('a', host, 'users/alex', 'Alex', ApiVersion.calendar),
      'secret',
      client: client,
    );
    final memos = await api.list(archived: true);
    expect(memos.map((memo) => memo.remoteId), ['memos/one', 'memos/two']);
    expect(memos.last.tags, {'工作'});
    api.close();
  });

  test(
    'uses the versioned update mask and removes attachments explicitly',
    () async {
      final client = MockClient((request) async {
        expect(request.method, 'PATCH');
        expect(request.url.path, '/notes/api/v1/memos/note');
        expect(
          request.url.queryParameters['updateMask'],
          'content,visibility,attachments,pinned,state',
        );
        expect(jsonDecode(request.body), {
          'content': 'Updated',
          'visibility': 'PRIVATE',
          'attachments': [],
          'pinned': true,
          'state': 'ARCHIVED',
        });
        return jsonResponse({'name': 'memos/note'});
      });
      final api = MemosApi(
        const Account('a', host, 'users/alex', 'Alex', ApiVersion.versioned),
        'secret',
        client: client,
      );
      await api.update(
        Memo(
          id: 'local',
          content: 'Updated',
          created: DateTime.utc(2026),
          updated: DateTime.utc(2026),
          remoteId: 'memos/note',
          archived: true,
          pinned: true,
        ),
      );
      api.close();
    },
  );

  test(
    'keeps access token scoped to the configured Memos installation',
    () async {
      final client = MockClient((request) async {
        final owns =
            request.url.host == 'notes.example.net' &&
            request.url.path.startsWith('/notes/');
        expect(request.headers['Authorization'], owns ? 'Bearer secret' : null);
        return http.Response('file', 200);
      });
      final api = MemosApi(
        const Account('a', host, 'users/alex', 'Alex', ApiVersion.calendar),
        'secret',
        client: client,
      );
      await api.download('${host}file/attachments/image');
      await api.download('https://notes.example.net/another-app/file');
      await api.download('https://files.example.net/file');
      api.close();
    },
  );
  test(
    'paginates discovery using the server cursor and omits replies',
    () async {
      final api = MemosApi(
        const Account('a', host, 'users/alex', 'Alex', ApiVersion.calendar),
        'token',
        client: MockClient((request) async {
          expect(request.url.path, '/notes/api/memos');
          expect(
            request.url.queryParameters['filter'],
            'visibility in ["PUBLIC", "PROTECTED"]',
          );
          return request.url.queryParameters['pageToken'] == 'opaque+cursor'
              ? jsonResponse({
                  'memos': [
                    {'name': 'memos/two'},
                  ],
                })
              : jsonResponse({
                  'memos': [
                    {'name': 'memos/one'},
                    {'name': 'memos/reply', 'parent': 'memos/one'},
                  ],
                  'nextPageToken': 'opaque+cursor',
                });
        }),
      );
      addTearDown(api.close);
      final first = await api.explore();
      expect(first.memos.single.remoteId, 'memos/one');
      final second = await api.explore(first.next);
      expect(second.memos.single.remoteId, 'memos/two');
      expect(second.next, isNull);
    },
  );

  test('reads the server version and default visibility', () async {
    final api = MemosApi(
      const Account('a', host, 'users/alex', 'Alex', ApiVersion.versioned),
      'token',
      client: MockClient(
        (request) async => switch (request.url.path) {
          '/notes/api/v1/instance/profile' => jsonResponse({
            'version': '0.31.0',
          }),
          '/notes/api/v1/users/alex/settings/GENERAL' => jsonResponse({
            'generalSetting': {'memoVisibility': 'PROTECTED'},
          }),
          _ => http.Response('', 404),
        },
      ),
    );
    addTearDown(api.close);
    expect(await api.info(), (version: '0.31.0', visibility: 'PROTECTED'));
  });

  test(
    'resolves and links gateway photos through the Memos installation',
    () async {
      const photo = (name: '照片 #1.jpg', ref: 'opaque+ref/=');
      const query = {'name': '照片 #1.jpg', 'ref': 'opaque+ref/='};
      final api = MemosApi(
        const Account('a', host, 'users/alex', 'Alex', ApiVersion.calendar),
        'token',
        client: MockClient((request) async {
          expect(request.headers['Authorization'], 'Bearer token');
          expect(request.followRedirects, isFalse);
          switch ((request.method, request.url.path)) {
            case ('GET', '/notes/file/fnos/status'):
              return jsonResponse('gateway');
            case ('GET', '/notes/file/fnos/library'):
              expect(request.url.queryParameters, {'offset': '30'});
              return jsonResponse({
                'items': [query],
                'next': 60,
              });
            case ('GET', '/notes/file/fnos/preview'):
              expect(request.url.queryParameters, query);
              return http.Response.bytes([1, 2], 200);
            case ('POST', '/notes/file/fnos/resolve'):
              expect(request.url.queryParameters, query);
              return jsonResponse({
                'name': 'attachments/photo',
                'filename': photo.name,
                'type': 'image/jpeg',
              });
            case ('POST', '/notes/file/fnos/direct'):
              expect(jsonDecode(request.body), {
                'ref': photo.ref,
                'durable': true,
              });
              return jsonResponse({
                'url': 'https://nas.example/d/signed',
                'expiresAt': 0,
              });
            default:
              fail('Unexpected request ${request.url}');
          }
        }),
      );
      addTearDown(api.close);
      expect(await api.hasFnOSGateway(), isTrue);
      final page = await api.fnosPhotos(30);
      expect(page.photos, [photo]);
      expect(page.next, 60);
      expect(await api.fnosPreview(photo), [1, 2]);
      final attachment = await api.referenceFnOSPhoto(photo);
      expect(attachment.remote, {'name': 'attachments/photo'});
      expect(attachment.path, isNull);
      expect(
        Uri.decodeComponent(Uri.parse(attachment.url!).path),
        '/notes/file/attachments/photo/${photo.name}',
      );
      expect(
        await api.fnosDirectLink(photo: photo),
        Uri.parse('https://nas.example/d/signed'),
      );
    },
  );

  test('uploads bounded chunks and retries the same final write', () async {
    var finalAttempts = 0;
    final api = MemosApi(
      const Account('a', host, 'users/alex', 'Alex', ApiVersion.calendar),
      'token',
      client: MockClient((request) async {
        expect(request.url.path, '/notes/api/attachments:upload');
        final body = jsonDecode(request.body) as Json;
        if (body.containsKey('spec')) {
          expect(body['spec'], {
            'attachmentId': 'file-1',
            'attachment': {'filename': 'test.png', 'type': 'image/png'},
            'totalSize': '4',
          });
          return jsonResponse({
            'uploadId': 'session',
            'committedSize': '0',
            'maxChunkSize': 3,
          });
        }
        expect(body['uploadId'], 'session');
        if (body['writeOffset'] == '0') {
          expect(body['finishWrite'], isFalse);
          expect(base64Decode(body['data'] as String), [1, 2, 3]);
          return jsonResponse({'committedSize': '3'});
        }
        expect(body['writeOffset'], '3');
        expect(body['finishWrite'], isTrue);
        expect(base64Decode(body['data'] as String), [4]);
        if (++finalAttempts == 1) return http.Response('', 503);
        return jsonResponse({
          'committedSize': '4',
          'attachment': {
            'name': 'attachments/file-1',
            'filename': 'test.png',
            'type': 'image/png',
          },
        });
      }),
    );
    addTearDown(api.close);
    final uploaded = await api.upload(
      const Attachment(
        id: 'file-1',
        name: 'test.png',
        type: 'image/png',
        path: 'file-1',
      ),
      base64Decode('AQIDBA=='),
    );
    expect(uploaded.remote, {'name': 'attachments/file-1'});
    expect(uploaded.path, 'file-1');
    expect(finalAttempts, 2);
  });

  test(
    'keeps inline upload compatibility when the chunk route is unavailable',
    () async {
      final api = MemosApi(
        const Account('a', host, 'users/alex', 'Alex', ApiVersion.calendar),
        'token',
        client: MockClient((request) async {
          if (request.url.path == '/notes/api/attachments:upload' ||
              request.url.path == '/notes/file/fnos/status') {
            return http.Response('', 404);
          }
          expect(request.url.path, '/notes/api/attachments');
          expect(jsonDecode(request.body), {
            'filename': 'test.png',
            'type': 'image/png',
            'content': 'AQIDBA==',
          });
          return jsonResponse({'name': 'attachments/server-id'});
        }),
      );
      addTearDown(api.close);
      expect(await api.hasFnOSGateway(), isFalse);
      final uploaded = await api.upload(
        const Attachment(id: 'file-1', name: 'test.png', type: 'image/png'),
        base64Decode('AQIDBA=='),
      );
      expect(uploaded.remote, {'name': 'attachments/server-id'});
    },
  );
}
