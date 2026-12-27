import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:mime/mime.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';
import 'package:sqflite_common_ffi_web/sqflite_ffi_web.dart';
import 'package:uuid/uuid.dart';

import 'memo.dart';
import 'memos_api.dart';

class PickedAttachment {
  const PickedAttachment(this.name, this.path, {this.bytes});
  final String name, path;
  final Uint8List? bytes;

  Future<Uint8List> read() async {
    final data = bytes;
    if (data != null) return data;
    if (await File(path).length() > Notebook.maxAttachmentBytes) {
      throw const FormatException('attachment-size');
    }
    return File(path).readAsBytes();
  }
}

enum NotebookTab {
  timeline,
  tags,
  archive,
  explore,
  attachments;

  static List<NotebookTab> fromStorage(String? saved) {
    final byName = values.asNameMap();
    final tabs = <NotebookTab>{
      for (final name in saved?.split(',') ?? const <String>[]) ?byName[name],
    };
    return tabs.isEmpty ? values : List.unmodifiable(tabs);
  }
}

class NotebookPreferences {
  const NotebookPreferences({
    this.autosave = false,
    this.searchArchived = false,
    this.syncDeletions = true,
    this.visibility,
  });
  final bool autosave, searchArchived, syncDeletions;
  final String? visibility;
}

class Notebook extends ChangeNotifier {
  Notebook._(this._db, this._directory);

  static const _legacyLocal = 'local';
  static const _fnos = kIsWeb && bool.fromEnvironment('FNOS_GATEWAY');
  static const _navigationTabsKey = 'navigationTabs';
  static const _secrets = FlutterSecureStorage(
    aOptions: AndroidOptions(encryptedSharedPreferences: true),
  );
  final _nasTokens = <String, String>{};
  static const _configHeaders = {'X-Moe-Memos-Config': '1'};
  static const _uuid = Uuid();
  static const maxAttachmentBytes = 24 * 1024 * 1024;
  final Database _db;
  final Directory? _directory;
  Directory get directory => _directory!;
  String _scope = _legacyLocal;
  String get scope => _scope;
  List<NotebookTab> _navigationTabs = NotebookTab.values;
  List<NotebookTab> get navigationTabs => _navigationTabs;
  List<Memo> memos = [];
  List<Account> accounts = [];
  Account? get account =>
      accounts.where((item) => item.id == _scope).firstOrNull;
  bool get needsReconnect =>
      account != null &&
      (_api == null ||
          switch (syncError) {
            MemosException(status: 401 || 403) => true,
            _ => false,
          });
  int legacyMemoCount = 0;
  MemosApi? _api;
  MemosApi? get api => _api;
  MemosApi? _syncApi;
  Future<void> _queue = Future.value();
  Future<void>? _sync;
  bool get syncing => _sync != null;
  Object? syncError;
  DateTime? lastSync;
  ServerInfo? serverInfo;
  String? certificateName;
  NotebookPreferences preferences = const NotebookPreferences();
  String get defaultVisibility {
    final value = preferences.visibility ?? serverInfo?.visibility;
    return const {'PRIVATE', 'PROTECTED', 'PUBLIC'}.contains(value)
        ? value!
        : 'PRIVATE';
  }

  int get pending => memos.where((memo) => memo.pending).length;
  Timer? _retry;
  Timer? _deferredSync;
  bool _disposed = false;

  static Future<Directory> _supportDirectory() async {
    try {
      return await getApplicationSupportDirectory();
    } catch (_) {
      if (!Platform.isIOS) rethrow;
      // Use the same Foundation directory if the Dart native asset fails to load.
      const storage = MethodChannel('moe_memos/storage');
      final path = await storage.invokeMethod<String>(
        'applicationSupportDirectory',
      );
      if (path == null || !p.isAbsolute(path)) rethrow;
      return Directory(path);
    }
  }

  static Future<Notebook> open() async {
    Directory? directory;
    final DatabaseFactory factory;
    final String dbPath;
    if (kIsWeb) {
      factory = databaseFactoryFfiWeb;
      var user = 'local';
      if (_fnos) {
        final response = await http
            .get(Uri.base.resolve('session.json'))
            .timeout(const Duration(seconds: 12));
        if (response.statusCode != 200) {
          throw const FormatException('fnos-session');
        }
        final id = (jsonDecode(response.body) as Json)['user'] as String;
        if (!RegExp(r'^[0-9]{1,32}$').hasMatch(id)) {
          throw const FormatException('fnos-session');
        }
        user = id;
      }
      dbPath = 'moe-memos-$user.db';
    } else {
      factory = databaseFactory;
      final support = await _supportDirectory();
      directory = await Directory(
        p.join(support.path, 'attachments'),
      ).create(recursive: true);
      dbPath = p.join(support.path, 'notebook.db');
    }
    final db = await factory.openDatabase(
      dbPath,
      options: OpenDatabaseOptions(
        version: 1,
        onCreate: (db, _) async {
          await db.execute(
            'CREATE TABLE memos (scope TEXT NOT NULL, id TEXT NOT NULL, data TEXT NOT NULL, PRIMARY KEY(scope, id))',
          );
          await db.execute(
            'CREATE TABLE accounts (id TEXT PRIMARY KEY, data TEXT NOT NULL)',
          );
          await db.execute(
            'CREATE TABLE settings (key TEXT PRIMARY KEY, value TEXT NOT NULL)',
          );
          if (kIsWeb) {
            await db.execute(
              'CREATE TABLE files (id TEXT PRIMARY KEY, bytes BLOB NOT NULL)',
            );
          }
        },
      ),
    );
    final notebook = Notebook._(db, directory);
    final settings = await db.query(
      'settings',
      where: 'key IN (?, ?)',
      whereArgs: ['scope', _navigationTabsKey],
    );
    final saved = {for (final row in settings) row['key']: row['value']};
    notebook._navigationTabs = NotebookTab.fromStorage(
      saved[_navigationTabsKey] as String?,
    );
    if (_fnos) await notebook._loadNasConnections();
    await notebook._loadAccounts();
    await notebook._countLegacyMemos();
    final wanted = saved['scope'];
    await notebook._activate(
      notebook.accounts.any((a) => a.id == wanted)
          ? wanted as String
          : notebook.accounts.firstOrNull?.id ?? _legacyLocal,
    );
    notebook._retry = Timer.periodic(const Duration(seconds: 45), (_) {
      unawaited(notebook.sync());
    });
    unawaited(notebook.sync());
    return notebook;
  }

  static Uri get _configUri => Uri.base.resolve('connections.json');

  Future<void> _loadNasConnections() async {
    final response = await http
        .get(_configUri, headers: _configHeaders)
        .timeout(const Duration(seconds: 12));
    if (response.statusCode != 200) {
      throw const FormatException('fnos-connections');
    }
    final connections = jsonDecode(utf8.decode(response.bodyBytes)) as Json;
    await _db.transaction((tx) async {
      for (final value in connections.values.cast<Json>()) {
        final account = Account.fromJson(value['account'] as Json);
        await tx.insert('accounts', {
          'id': account.id,
          'data': jsonEncode(account.toJson()),
        }, conflictAlgorithm: ConflictAlgorithm.replace);
        _nasTokens[account.id] = value['token'] as String;
      }
    });
  }

  Future<void> _saveNasConnection(
    String id, {
    Account? account,
    String? token,
  }) async {
    final response = await http
        .post(
          _configUri,
          headers: {..._configHeaders, 'Content-Type': 'application/json'},
          body: jsonEncode({
            'id': id,
            if (account != null)
              'connection': {'account': account.toJson(), 'token': token},
          }),
        )
        .timeout(const Duration(seconds: 12));
    if (response.statusCode != 204) {
      throw const FormatException('fnos-connections');
    }
    if (token == null) {
      _nasTokens.remove(id);
    } else {
      _nasTokens[id] = token;
    }
  }

  Future<String?> _readSecret(String key) async =>
      _fnos ? _nasTokens[key] : await _secrets.read(key: key);

  Future<T> _serial<T>(Future<T> Function() action) {
    final result = _queue.then((_) => action());
    _queue = result.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return result;
  }

  Future<void> _loadAccounts() async {
    accounts = (await _db.query('accounts', orderBy: 'rowid'))
        .map(
          (row) => Account.fromJson(jsonDecode(row['data'] as String) as Json),
        )
        .toList();
  }

  Future<List<Memo>> _readMemos(String scope) async {
    final rows = await _db.query(
      'memos',
      columns: ['data'],
      where: 'scope = ?',
      whereArgs: [scope],
    );
    return rows
        .map((row) => Memo.fromJson(jsonDecode(row['data'] as String) as Json))
        .toList();
  }

  Future<void> _countLegacyMemos() async {
    legacyMemoCount =
        Sqflite.firstIntValue(
          await _db.rawQuery('SELECT COUNT(*) FROM memos WHERE scope = ?', [
            _legacyLocal,
          ]),
        ) ??
        0;
  }

  Future<void> _reload() async {
    memos = _scope == _legacyLocal ? [] : await _readMemos(_scope);
    notifyListeners();
  }

  Future<void> _activate(String scope) async {
    final account = accounts.where((item) => item.id == scope).firstOrNull;
    final token = account == null ? null : await _readSecret(account.id);
    final certificate = account == null
        ? null
        : await _readCertificate(account.id);
    final rows = await _db.query(
      'settings',
      where: 'key = ?',
      whereArgs: ['preferences:$scope'],
    );
    final saved = rows.isEmpty
        ? <String, dynamic>{}
        : jsonDecode(rows.single['value'] as String) as Json;
    final api = account != null && token != null
        ? MemosApi(account, token, tls: certificate?.securityContext())
        : null;
    await _db.insert('settings', {
      'key': 'scope',
      'value': scope,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
    if (_api != _syncApi) _api?.close();
    _scope = scope;
    _api = api;
    _deferredSync?.cancel();
    preferences = NotebookPreferences(
      autosave: saved['autosave'] == true,
      searchArchived: saved['searchArchived'] == true,
      syncDeletions: saved['syncDeletions'] != false,
      visibility: saved['visibility'] as String?,
    );
    certificateName = certificate?.name;
    serverInfo = null;
    syncError = account != null && token == null
        ? const MemosException(401)
        : null;
    lastSync = null;
    await _reload();
    if (api != null) unawaited(_readServerInfo(api));
  }

  Future<ClientCertificate?> _readCertificate(String id) async {
    final raw = await _readSecret('certificate:$id');
    return raw == null
        ? null
        : ClientCertificate.fromJson(jsonDecode(raw) as Json);
  }

  Future<void> _readServerInfo(MemosApi api) async {
    try {
      final info = await api.info();
      if (api != _api || _disposed) return;
      serverInfo = info;
      notifyListeners();
    } catch (_) {
      // Optional server metadata does not affect notebook access.
    }
  }

  Future<void> setPreferences({
    bool? autosave,
    bool? searchArchived,
    bool? syncDeletions,
    String? visibility,
  }) => _serial(() async {
    final value = NotebookPreferences(
      autosave: autosave ?? preferences.autosave,
      searchArchived: searchArchived ?? preferences.searchArchived,
      syncDeletions: syncDeletions ?? preferences.syncDeletions,
      visibility: visibility == 'SERVER'
          ? null
          : visibility ?? preferences.visibility,
    );
    await _db.insert('settings', {
      'key': 'preferences:$_scope',
      'value': jsonEncode({
        'autosave': value.autosave,
        'searchArchived': value.searchArchived,
        'syncDeletions': value.syncDeletions,
        'visibility': value.visibility,
      }),
    }, conflictAlgorithm: ConflictAlgorithm.replace);
    preferences = value;
    notifyListeners();
  });

  Future<void> setNavigationTabs(Iterable<NotebookTab> tabs) =>
      _serial(() async {
        final selection = <NotebookTab>{...tabs};
        if (selection.isEmpty) {
          throw ArgumentError('At least one tab must remain visible');
        }
        await _db.insert('settings', {
          'key': _navigationTabsKey,
          'value': selection.map((tab) => tab.name).join(','),
        }, conflictAlgorithm: ConflictAlgorithm.replace);
        _navigationTabs = List.unmodifiable(selection);
        notifyListeners();
      });

  Future<void> switchTo(String scope) async {
    await _serial(() async {
      if (accounts.any((account) => account.id == scope)) {
        await _activate(scope);
      }
    });
    unawaited(sync());
  }

  Future<void> connect(
    String url,
    String token, {
    String? label,
    ClientCertificate? certificate,
    Account? existing,
    bool removeCertificate = false,
  }) async {
    final accessToken = token.isEmpty && existing != null
        ? await _readSecret(existing.id) ?? ''
        : token;
    if (accessToken.isEmpty) throw const MemosException(401);
    final identity = removeCertificate
        ? null
        : certificate ??
              (existing == null ? null : await _readCertificate(existing.id));
    if (identity != null && MemosApi.serverUri(url).scheme != 'https') {
      throw const FormatException('certificate-https');
    }
    final verified = await MemosApi.authenticate(
      url,
      accessToken,
      tls: identity?.securityContext(),
    );
    if (existing != null &&
        (verified.url != existing.url || verified.user != existing.user)) {
      throw const FormatException('account-changed');
    }
    final account = Account(
      verified.id,
      verified.url,
      verified.user,
      label == null || label.trim().isEmpty ? verified.label : label.trim(),
      verified.api,
    );
    await _serial(() async {
      if (_fnos) {
        await _saveNasConnection(
          account.id,
          account: account,
          token: accessToken,
        );
      } else {
        await _secrets.write(key: account.id, value: accessToken);
      }
      if (identity != null) {
        await _secrets.write(
          key: 'certificate:${account.id}',
          value: jsonEncode(identity.toJson()),
        );
      } else if (removeCertificate) {
        await _secrets.delete(key: 'certificate:${account.id}');
      }
      await _db.insert('accounts', {
        'id': account.id,
        'data': jsonEncode(account.toJson()),
      }, conflictAlgorithm: ConflictAlgorithm.replace);
      await _loadAccounts();
      await _activate(account.id);
    });
    unawaited(sync());
  }

  Future<void> disconnect() async {
    await _serial(() async {
      final account = this.account;
      if (account == null) return;
      if (_fnos) {
        await _saveNasConnection(account.id);
      } else {
        await _secrets.delete(key: account.id);
        await _secrets.delete(key: 'certificate:${account.id}');
      }
      await _db.delete('accounts', where: 'id = ?', whereArgs: [account.id]);
      await _loadAccounts();
      await _activate(accounts.firstOrNull?.id ?? _legacyLocal);
    });
    unawaited(sync());
  }

  Future<void> _write(DatabaseExecutor db, Memo memo, {String? scope}) async {
    await db.insert('memos', {
      'scope': scope ?? _scope,
      'id': memo.id,
      'data': jsonEncode(memo.toJson()),
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<void> _remove(DatabaseExecutor db, String id, {String? scope}) async {
    await db.delete(
      'memos',
      where: 'scope = ? AND id = ?',
      whereArgs: [scope ?? _scope, id],
    );
  }

  File file(String path) => File(p.join(directory.path, path));

  Future<void> writeFile(String id, Uint8List bytes) async {
    if (!kIsWeb) {
      await file(id).writeAsBytes(bytes, flush: true);
      return;
    }
    await _db.insert('files', {'id': id, 'bytes': bytes});
  }

  Future<void> deleteFile(String id) async {
    if (!kIsWeb) {
      final local = file(id);
      if (await local.exists()) await local.delete();
      return;
    }
    await _db.delete('files', where: 'id = ?', whereArgs: [id]);
  }

  Future<Memo> save(
    Memo? original,
    String content,
    String visibility,
    List<Attachment> retained,
    List<PickedAttachment> added, {
    bool syncNow = true,
    Memo? replyTo,
  }) async {
    final scope = _scope;
    if (replyTo != null &&
        (original != null ||
            replyTo.remoteId == null ||
            replyTo.archived ||
            replyTo.pending ||
            replyTo.deleted ||
            _api?.calendar != true)) {
      throw StateError('Comment parent is not available');
    }
    final saved = await _serial(() async {
      if (scope != _scope || account == null) {
        throw StateError('Notebook changed');
      }
      final imported = <Attachment>[];
      late final Memo memo;
      try {
        for (final item in added) {
          final bytes = await item.read();
          if (bytes.length > maxAttachmentBytes) {
            throw const FormatException('attachment-size');
          }
          final id = _uuid.v4();
          await writeFile(id, bytes);
          imported.add(
            Attachment(
              id: id,
              name: item.name,
              type: lookupMimeType(item.name) ?? 'application/octet-stream',
              path: id,
            ),
          );
        }
        final now = DateTime.now().toUtc();
        final current = original == null
            ? null
            : memos.where((memo) => memo.id == original.id).firstOrNull;
        if (original != null && (current == null || current.deleted)) {
          throw StateError('Memo removed');
        }
        final originalIds = {
          for (final item in original?.attachments ?? const <Attachment>[])
            item.id,
        };
        final removed = originalIds.difference(
          retained.map((item) => item.id).toSet(),
        );
        final files =
            current?.attachments.where((item) => !removed.contains(item.id)) ??
            const <Attachment>[];
        final knownIds = {...originalIds, ...files.map((item) => item.id)};
        final references = retained
            .where((item) => knownIds.add(item.id))
            .toList();
        final changes = {
          ...?current?.changes,
          if (original == null || content != original.content)
            MemoField.content,
          if (original == null || visibility != original.visibility)
            MemoField.visibility,
          if (removed.isNotEmpty ||
              imported.isNotEmpty ||
              references.isNotEmpty)
            MemoField.attachments,
        };
        memo =
            (current ??
                    original ??
                    Memo(
                      id: _uuid.v4(),
                      content: '',
                      created: now,
                      updated: now,
                      parent: replyTo?.remoteId,
                      space: visibility == 'SPACE' ? replyTo?.space : null,
                      creator: account?.user,
                      author: account?.label,
                    ))
                .copyWith(
                  content: content != original?.content ? content : null,
                  visibility: visibility != original?.visibility
                      ? visibility
                      : null,
                  updated: now,
                  attachments: [...files, ...references, ...imported],
                  pending: changes.isNotEmpty,
                  changes: changes,
                );
        await _write(_db, memo);
      } catch (_) {
        for (final item in imported) {
          await deleteFile(item.path!);
        }
        rethrow;
      }
      await _reload();
      return memo;
    });
    _deferredSync?.cancel();
    if (syncNow) {
      unawaited(sync());
    } else if (_api != null && _scope == scope) {
      _deferredSync = Timer(
        const Duration(seconds: 4),
        () => unawaited(sync()),
      );
    }
    return saved;
  }

  Future<void> change(
    String id, {
    bool? pinned,
    bool? archived,
    bool delete = false,
    bool? deleteFromServer,
    String? content,
  }) async {
    final scope = _scope;
    await _serial(() async {
      if (scope != _scope || account == null) return;
      final memo = memos
          .where((item) => item.id == id && !item.deleted)
          .firstOrNull;
      if (memo == null) return;
      if (delete) {
        await _write(
          _db,
          memo.markDeleted(
            onServer: deleteFromServer ?? preferences.syncDeletions,
            at: DateTime.now().toUtc(),
          ),
        );
      } else {
        await _write(
          _db,
          memo.copyWith(
            pinned: pinned,
            archived: archived,
            content: content,
            updated: DateTime.now().toUtc(),
            pending: true,
            changes: {
              ...memo.changes,
              if (pinned != null) MemoField.pinned,
              if (archived != null) MemoField.state,
              if (content != null) MemoField.content,
            },
          ),
        );
      }
      await _reload();
    });
    unawaited(sync());
  }

  Future<void> sync() {
    final api = _api;
    if (api == null || _disposed) return Future.value();
    if (_sync != null) return _sync!;
    _syncApi = api;
    _sync = _syncAccount(api).whenComplete(() {
      _sync = null;
      _syncApi = null;
      if (api != _api) api.close();
      if (_disposed) return;
      notifyListeners();
      if (api != _api || (syncError == null && pending > 0)) unawaited(sync());
    });
    notifyListeners();
    return _sync!;
  }

  Future<void> _record(
    String scope,
    Memo sent, {
    required bool complete,
  }) => _serial(() async {
    final rows = await _db.query(
      'memos',
      columns: ['data'],
      where: 'scope = ? AND id = ?',
      whereArgs: [scope, sent.id],
    );
    if (rows.isEmpty) return;
    final current = Memo.fromJson(
      jsonDecode(rows.single['data'] as String) as Json,
    );
    if (!current.deleted && current.updated.isAtSameMomentAs(sent.updated)) {
      await _write(
        _db,
        sent.copyWith(pending: !complete, changes: complete ? {} : null),
        scope: scope,
      );
    } else {
      // Preserve edits made during the request and carry over acknowledged server IDs.
      final uploads = {
        for (final file in sent.attachments)
          if (file.remote != null) file.id: file,
      };
      await _write(
        _db,
        current.copyWith(
          remoteId: sent.remoteId,
          attachments: current.attachments
              .map((file) => uploads[file.id] ?? file)
              .toList(),
        ),
        scope: scope,
      );
    }
    if (_scope == scope) await _reload();
  });

  Future<void> _syncAccount(MemosApi api) async {
    final scope = api.account.id;
    final pendingIds = memos
        .where((memo) => memo.pending)
        .map((memo) => memo.id)
        .toList();
    try {
      pushLoop:
      for (final id in pendingIds) {
        if (api != _api) return;
        final current = memos
            .where((memo) => memo.id == id && memo.pending)
            .firstOrNull;
        if (current == null) continue;
        var memo = current;
        if (memo.deleted) {
          if (memo.remoteId != null) await api.delete(memo.remoteId!);
          await _serial(() async {
            await _remove(_db, id, scope: scope);
            if (_scope == scope) await _reload();
          });
          continue;
        }
        final files = [...memo.attachments];
        for (var i = 0; i < files.length; i++) {
          if (files[i].remote != null) continue;
          files[i] = await api.upload(files[i], await download(files[i]));
          memo = memo.copyWith(attachments: [...files]);
          await _record(scope, memo, complete: false);
          if (api != _api) return;
          if (_isDeleted(id)) continue pushLoop;
        }
        if (api != _api) return;
        if (memo.remoteId == null) {
          final remoteId = await api.create(memo);
          memo = memo.copyWith(remoteId: remoteId);
          await _record(scope, memo, complete: false);
          if (api != _api) return;
          if (_isDeleted(id)) continue;
          await api.update(
            memo,
            fields: {
              if (memo.archived) MemoField.state,
              if (memo.pinned) MemoField.pinned,
            },
          );
        } else {
          await api.update(memo);
        }
        await _record(scope, memo, complete: true);
      }
      if (api != _api) return;
      final active = await api.list(includeComments: api.calendar);
      final archived = await api.list(
        archived: true,
        includeComments: api.calendar,
      );
      final received = {
        for (final memo in [...archived, ...active]) memo.remoteId!: memo,
      };
      await _serial(() async {
        if (api != _api) return;
        final oldByRemote = {
          for (final memo in memos)
            if (memo.remoteId != null) memo.remoteId!: memo,
        };
        await _db.transaction((tx) async {
          for (final entry in received.entries) {
            final old = oldByRemote[entry.key];
            if (old?.keepOnPull == true) continue;
            final files = entry.value.attachments.map((incoming) {
              final cached = old?.attachments
                  .where(
                    (a) =>
                        a.remote?.toString() == incoming.remote?.toString() &&
                        a.path != null,
                  )
                  .firstOrNull;
              return cached ?? incoming;
            }).toList();
            await _write(
              tx,
              entry.value.copyWith(id: old?.id, attachments: files),
            );
          }
          for (final old in oldByRemote.values.where(
            (memo) => !memo.keepOnPull && !received.containsKey(memo.remoteId),
          )) {
            await _remove(tx, old.id);
          }
        });
        lastSync = DateTime.now();
        syncError = null;
        await _reload();
      });
    } catch (error) {
      if (api == _api) syncError = error;
    }
  }

  bool _isDeleted(String id) =>
      memos.any((memo) => memo.id == id && memo.deleted);

  Future<MemoPage> explore([String? cursor, bool moments = false]) async {
    final api = _api;
    if (api == null) throw const MemosException(401);
    final page = await api.explore(cursor, moments);
    if (api != _api) return (memos: const <Memo>[], next: null);
    final deletedIds = {
      for (final memo in memos)
        if (memo.deleted && memo.remoteId != null) memo.remoteId!,
    };
    return (
      memos: page.memos
          .where((memo) => !deletedIds.contains(memo.remoteId))
          .toList(),
      next: page.next,
    );
  }

  Future<Uint8List> download(Attachment attachment) async {
    final api = _api;
    if (attachment.path case final path?) {
      if (kIsWeb) {
        final rows = await _db.query(
          'files',
          where: 'id = ?',
          whereArgs: [path],
        );
        if (rows.isNotEmpty) return rows.single['bytes'] as Uint8List;
      } else {
        final local = file(path);
        if (attachment.url == null || await local.exists()) {
          return local.readAsBytes();
        }
      }
    }
    if (api == null || api != _api || attachment.url == null) {
      throw const FormatException();
    }
    return api.download(attachment.url!);
  }

  Future<int> _import(DatabaseExecutor tx, Iterable<Memo> restored) async {
    final existing = memos.map((memo) => memo.id).toSet();
    final fresh = restored.where((memo) => existing.add(memo.id)).toList();
    for (final memo in fresh) {
      await _write(tx, memo.copyWith(pending: true));
    }
    return fresh.length;
  }

  Future<int> restore(List<Memo> restored, {required String scope}) async {
    final count = await _serial(() async {
      if (account == null || scope != _scope) {
        throw StateError('Notebook changed');
      }
      final count = await _db.transaction((tx) => _import(tx, restored));
      await _reload();
      return count;
    });
    unawaited(sync());
    return count;
  }

  Future<void> migrateLegacyMemos(String scope) async {
    await _serial(() async {
      if (account == null || scope != _scope) {
        throw StateError('Notebook changed');
      }
      final legacy = (await _readMemos(
        _legacyLocal,
      )).where((memo) => !memo.deleted);
      await _db.transaction((tx) async {
        await _import(
          tx,
          legacy.map(
            (memo) => memo.copyWith(id: _uuid.v4(), visibility: 'PRIVATE'),
          ),
        );
        await tx.delete('memos', where: 'scope = ?', whereArgs: [_legacyLocal]);
      });
      legacyMemoCount = 0;
      await _reload();
    });
    unawaited(sync());
  }

  @override
  void dispose() {
    _disposed = true;
    _retry?.cancel();
    _deferredSync?.cancel();
    unawaited(
      (_sync ?? Future<void>.value()).then((_) => _queue).then((_) async {
        _api?.close();
        await _db.close();
      }),
    );
    super.dispose();
  }
}
