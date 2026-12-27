import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moe_memos/data/memo.dart';
import 'package:moe_memos/data/memos_api.dart';

void main() {
  MemosApi api(
    Future<http.Response> Function(http.Request) handle, {
    ApiVersion version = ApiVersion.calendar,
  }) {
    final result = MemosApi(
      Account(
        'a',
        'https://notes.example.net/notes/',
        'users/alex',
        'Alex',
        version,
      ),
      'personal-token',
      client: MockClient((request) {
        expect(request.headers['Authorization'], 'Bearer personal-token');
        return handle(request);
      }),
    );
    addTearDown(result.close);
    return result;
  }

  http.Response json(Object value) => http.Response.bytes(
    utf8.encode(jsonEncode(value)),
    200,
    headers: {'content-type': 'application/json'},
  );

  test(
    'fork discovery is chronological, and author timeline keeps pins',
    () async {
      var probes = 0;
      final client = api((request) async {
        final query = request.url.queryParameters;
        if (request.url.path.endsWith('memos:bookmarkSnapshots')) {
          probes++;
          expect(query['pageSize'], '1');
          return json({'snapshots': []});
        }
        expect(request.url.path, '/notes/api/memos');
        expect(query['state'], 'NORMAL');
        if (query['filter'] == 'parent == null') {
          expect(query['orderBy'], 'create_time desc');
          expect(query['pageToken'], 'more+rows');
        } else {
          expect(
            query['filter'],
            'creator == "users/friend" && parent == null',
          );
          expect(query['orderBy'], 'pinned desc, create_time desc');
        }
        return json({
          'memos': [
            {
              'name': 'memos/friends-note',
              'creator': 'users/friend',
              'visibility': 'PROTECTED',
              'pinned': true,
              'commentCount': 1,
              'bookmarked': true,
              'reactions': [
                {
                  'name': 'memos/friends-note/reactions/1',
                  'creator': 'users/alex',
                  'reactionType': '👍',
                },
              ],
            },
            {
              'name': 'memos/reply',
              'creator': 'users/friend',
              'parent': 'memos/friends-note',
            },
          ],
        });
      });
      expect(
        await Future.wait([client.supportsMoments(), client.supportsMoments()]),
        [true, true],
      );
      expect(probes, 1);
      expect(
        (await client.explore('more+rows', true)).memos.single.visibility,
        'PROTECTED',
      );
      final note = (await client.authorMemos('users/friend')).memos.single;
      final stored = Memo.fromJson(
        jsonDecode(jsonEncode(note.toJson())) as Json,
      );
      expect(stored.creator, 'users/friend');
      expect(stored.reactions.single.type, '👍');
      expect(stored.bookmarked, isTrue);
      expect(stored.commentCount, 1);
    },
  );

  test(
    'loads comments by parent with opaque cursors and retries a fixed draft ID',
    () async {
      const uid = '1828be8e-662f-4c89-bcbf-46f3cfd6ce36';
      final now = DateTime.utc(2026, 12, 20);
      final draft = Memo(
        id: uid,
        content: '',
        created: now,
        updated: now,
        visibility: 'SPACE',
        space: 'spaces/ours',
        parent: 'memos/comment',
        attachments: const [
          Attachment(
            id: 'photo',
            name: 'photo.jpg',
            type: 'image/jpeg',
            remote: {'name': 'attachments/photo'},
          ),
        ],
      );
      final record = {
        'name': 'memos/$uid',
        'parent': 'memos/comment',
        'creator': 'users/alex',
      };
      var posts = 0;
      final client = api((request) async {
        final path = request.url.path;
        if (path.endsWith('memos:bookmarkSnapshots')) {
          return json({'snapshots': []});
        }
        if (path.endsWith(uid)) return json(record);
        expect(path, '/notes/api/memos');
        if (request.method == 'POST') {
          posts++;
          expect(request.url.queryParameters['memoId'], uid);
          final body = jsonDecode(request.body) as Json;
          expect(body['parent'], 'memos/comment');
          expect(body['visibility'], 'SPACE');
          expect(body['space'], 'spaces/ours');
          expect(body['attachments'], [
            {'name': 'attachments/photo'},
          ]);
          return posts == 1 ? json(record) : http.Response('', 409);
        }
        expect(
          request.url.queryParameters,
          containsPair('filter', 'parent == "memos/comment"'),
        );
        expect(request.url.queryParameters, containsPair('pageSize', '3'));
        expect(
          request.url.queryParameters,
          containsPair('pageToken', 'page+two'),
        );
        return json({
          'memos': [
            record,
            {'name': 'memos/not-a-comment'},
          ],
        });
      });
      expect(
        (await client.comments(
          'memos/comment',
          'page+two',
        )).memos.single.parent,
        draft.parent,
      );
      final restored = Memo.fromJson(
        jsonDecode(jsonEncode(draft.toJson())) as Json,
      );
      expect(await client.create(restored), 'memos/$uid');
      expect(await client.create(restored), 'memos/$uid');
      expect(posts, 2);
    },
  );

  test(
    'likes use the caller reaction and never delete a different user’s like',
    () async {
      var calls = 0;
      final client = api((request) async {
        calls++;
        if (request.method == 'POST') {
          expect(request.url.path, '/notes/api/memos/note/reactions');
          expect(jsonDecode(request.body), {
            'reaction': {'reactionType': '👍'},
          });
          return json({
            'reactionType': '👍',
            'creator': 'users/alex',
            'name': 'memos/note/reactions/1',
          });
        }
        expect(request.method, 'DELETE');
        expect(request.url.path, '/notes/api/memos/note/reactions/1');
        return http.Response('', 404);
      });
      final own = await client.like('memos/note');
      await expectLater(
        client.unlike('memos/note', (
          name: 'memos/note/reactions/2',
          creator: 'users/other',
          type: '👍',
        )),
        throwsFormatException,
      );
      await client.unlike('memos/note', own);
      expect(calls, 2);
    },
  );

  test('private bookmark snapshots survive a forbidden original', () async {
    final client = api((request) async {
      final path = request.url.path;
      if (path.endsWith('memos:bookmarkSnapshots')) {
        if (request.url.queryParameters['pageSize'] == '1') {
          return json({'snapshots': []});
        }
        expect(request.url.queryParameters['query'], '旧动态');
        expect(request.url.queryParameters['pageToken'], 'a+b');
        return json({
          'snapshots': [
            {
              'name': 'memos/no-longer-visible',
              'creatorName': 'Friend / family',
              'content': '旧动态',
            },
            {'name': 'memos/live', 'content': 'old bookmark', 'liveOnly': true},
          ],
          'nextPageToken': 'c+d',
        });
      }
      if (request.method == 'PATCH') {
        expect(path, '/notes/api/memos/no-longer-visible');
        expect(request.url.queryParameters['updateMask'], 'bookmarked');
        expect(jsonDecode(request.body), {'bookmarked': true});
        return json({});
      }
      if (request.method == 'DELETE') {
        expect(path, '/notes/api/memos/no-longer-visible/bookmarkSnapshot');
        return json({});
      }
      return http.Response('', 403);
    });
    await client.setBookmarked('memos/no-longer-visible', true);
    final result = await client.bookmarks(query: '旧动态', cursor: 'a+b');
    expect(result.snapshots.first.memo.author, 'Friend / family');
    expect(result.snapshots.first.memo.content, '旧动态');
    expect(result.snapshots.last.liveOnly, isTrue);
    expect(result.next, 'c+d');
    await expectLater(
      client.getMemo('memos/no-longer-visible'),
      throwsA(isA<MemosException>().having((e) => e.status, 'status', 403)),
    );
    await client.deleteBookmark('memos/no-longer-visible');
  });

  test('loads profile and changes only the owner’s cover field', () async {
    var covers = 0;
    var profiles = 0;
    final client = api((request) async {
      if (request.url.path.endsWith('memos:bookmarkSnapshots')) {
        return json({'snapshots': []});
      }
      if (request.url.path == '/notes/api/users/friend') {
        profiles++;
        return json({
          'username': 'friend',
          'displayName': 'A friend',
          'description': 'Hello',
        });
      }
      expect(request.url.path, '/notes/api/users/alex/settings/GENERAL');
      if (request.method == 'PATCH') {
        expect(request.url.queryParameters['updateMask'], 'coverUrl');
        expect(jsonDecode(request.body), {
          'generalSetting': {
            'coverUrl': covers++ == 0 ? 'data:image/png;base64,AA==' : '',
          },
        });
      }
      return json({
        'generalSetting': {'coverUrl': 'data:image/jpeg;base64,AA=='},
      });
    });
    final values = await Future.wait([
      client.profile('users/friend'),
      client.profile('users/friend'),
    ]);
    expect(values.first.label, 'A friend');
    expect(profiles, 1);
    expect(await client.cover(), startsWith('data:image/jpeg'));
    await client.updateCover('data:image/png;base64,AA==');
    await client.updateCover('');
    expect(covers, 2);
  });

  test(
    'stock instances cannot accidentally receive fork-only writes',
    () async {
      var probes = 0;
      final client = api((request) async {
        probes++;
        expect(request.method, 'GET');
        return http.Response('', 404);
      });
      expect(await client.supportsMoments(), isFalse);
      await expectLater(
        client.setBookmarked('memos/note', true),
        throwsA(isA<MemosException>()),
      );
      final now = DateTime.utc(2026);
      await expectLater(
        client.create(
          Memo(
            id: 'retry',
            content: 'reply',
            parent: 'memos/note',
            created: now,
            updated: now,
          ),
        ),
        throwsA(isA<MemosException>()),
      );
      expect(probes, 1);
      final legacy = api(
        (_) async => throw StateError('Unexpected legacy probe'),
        version: ApiVersion.legacy,
      );
      expect(await legacy.supportsMoments(), isFalse);
    },
  );
}
