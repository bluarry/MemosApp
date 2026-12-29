// Material widgets are shared with flutter_markdown_plus.
// ignore_for_file: deprecated_member_use
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moe_memos/data/memo.dart';
import 'package:moe_memos/data/memos_api.dart';
import 'package:moe_memos/data/notebook.dart';
import 'package:moe_memos/main.dart';
import 'package:moe_memos/ui/attachments.dart';
import 'package:moe_memos/ui/markdown_view.dart';
import 'package:moe_memos/ui/memo_card.dart';
import 'package:moe_memos/ui/moment_profile.dart';
import 'package:moe_memos/ui/moments.dart';
import 'package:moe_memos/ui/settings.dart';
import 'package:moe_memos/ui/style.dart';

class _LocalNotebook extends ChangeNotifier implements Notebook {
  _LocalNotebook({this.configured = true, this.api});
  final bool configured;
  @override
  final MemosApi? api;
  @override
  List<Memo> memos = [];
  @override
  List<Account> get accounts => [?account];
  @override
  List<NotebookTab> navigationTabs = NotebookTab.values;
  @override
  Future<void> setNavigationTabs(Iterable<NotebookTab> tabs) async {
    navigationTabs = List.unmodifiable(tabs);
    notifyListeners();
  }

  @override
  String get scope => account?.id ?? 'unconfigured';
  @override
  Account? get account => configured
      ? const Account(
          'example',
          'https://notes.example.net/',
          'users/1',
          'Memos',
          ApiVersion.calendar,
        )
      : null;
  @override
  int get legacyMemoCount => 0;
  @override
  bool get needsReconnect => false;
  @override
  ServerInfo? get serverInfo => null;
  @override
  String? get certificateName => null;
  @override
  DateTime? get lastSync => null;
  @override
  int get pending => memos.where((memo) => memo.pending).length;
  @override
  Object? get syncError => null;
  @override
  bool get syncing => false;
  @override
  String get defaultVisibility => 'PRIVATE';
  @override
  NotebookPreferences preferences = const NotebookPreferences();
  int syncCalls = 0;
  @override
  Future<void> sync() async {
    syncCalls++;
  }

  @override
  Future<Memo> save(
    Memo? original,
    String content,
    String visibility,
    List<Attachment> retained,
    List<PickedAttachment> added, {
    bool syncNow = true,
    Memo? replyTo,
  }) async {
    final now = DateTime.now();
    final memo =
        original?.copyWith(content: content, attachments: retained) ??
        Memo(
          id: 'new',
          content: content,
          created: now,
          updated: now,
          attachments: retained,
          parent: replyTo?.remoteId,
          pending: replyTo != null,
        );
    memos.removeWhere((item) => item.id == memo.id);
    memos.add(memo);
    notifyListeners();
    return memo;
  }

  @override
  Future<void> change(
    String id, {
    bool? pinned,
    bool? archived,
    bool delete = false,
    bool? deleteFromServer,
    String? content,
  }) async {
    memos = memos
        .map(
          (memo) => memo.id == id
              ? delete
                    ? memo.markDeleted(
                        onServer: deleteFromServer ?? preferences.syncDeletions,
                        at: DateTime.now(),
                      )
                    : memo.copyWith(
                        pinned: pinned,
                        archived: archived,
                        content: content,
                      )
              : memo,
        )
        .toList();
    notifyListeners();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FileNotebook extends _LocalNotebook {
  _FileNotebook({super.api});

  bool fail = false;
  int imageLoads = 0;

  @override
  Future<Uint8List> download(Attachment attachment) async {
    if (fail) throw const FileSystemException();
    if (attachment.isImage) {
      imageLoads++;
      return base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
      );
    }
    return utf8.encode('Contents of ${attachment.name}');
  }
}

class _ConnectionNotebook extends _LocalNotebook {
  _ConnectionNotebook() : super(configured: false);
  int attempts = 0;
  Object? failure;

  @override
  Future<void> connect(
    String url,
    String token, {
    String? label,
    ClientCertificate? certificate,
    Account? existing,
    bool removeCertificate = false,
  }) async {
    attempts++;
    if (failure case final error?) throw error;
  }
}

Future<_ConnectionNotebook> _openConnection(WidgetTester tester) async {
  final book = _ConnectionNotebook();
  await tester.pumpWidget(MaterialApp(home: NotebookSettings(book: book)));
  await tester.tap(find.text('Connect a Memos server'));
  await tester.pumpAndSettle();
  await tester.enterText(
    find.widgetWithText(TextField, 'Access token'),
    'test',
  );
  return book;
}

class _ServerNotebook extends _LocalNotebook {
  @override
  Account? get account => const Account(
    'server',
    'https://notes.example.net/',
    'users/1',
    'Memos',
    ApiVersion.calendar,
  );
  @override
  String get scope => account!.id;
  @override
  List<Account> get accounts => [account!];
  @override
  ServerInfo? get serverInfo => null;
  @override
  String? get certificateName => null;
  @override
  DateTime? get lastSync => null;
  @override
  int get pending => memos.where((memo) => memo.pending).length;

  @override
  Future<void> setPreferences({
    bool? autosave,
    bool? searchArchived,
    bool? syncDeletions,
    String? visibility,
  }) async {
    preferences = NotebookPreferences(
      autosave: autosave ?? preferences.autosave,
      searchArchived: searchArchived ?? preferences.searchArchived,
      syncDeletions: syncDeletions ?? preferences.syncDeletions,
      visibility: visibility == 'SERVER'
          ? null
          : visibility ?? preferences.visibility,
    );
    notifyListeners();
  }

  @override
  Future<MemoPage> explore([String? cursor, bool moments = false]) async {
    final now = DateTime.now();
    final text = cursor == null ? 'Shared memo one' : 'Shared memo two';
    return (
      memos: [Memo(id: text, content: text, created: now, updated: now)],
      next: cursor == null ? 'page-two' : null,
    );
  }
}

Future<void> _openQuickActions(WidgetTester tester) async {
  await tester.tap(find.byTooltip('Quick actions'));
  await tester.pumpAndSettle();
}

Future<void> _chooseQuickAction(WidgetTester tester, String label) async {
  await _openQuickActions(tester);
  await tester.tap(find.byTooltip(label));
  await tester.pumpAndSettle();
}

void main() {
  const unreachable = SocketException(
    'Connection failed',
    osError: OSError('No route to host', 65),
  );
  final urlField = find.widgetWithText(TextField, 'Server URL');
  final hint = find.textContaining('If iOS requests Local Network');
  final settings = find.text('Open Settings');

  testWidgets(
    'phone layout keeps actions below the header and above the keyboard',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 600);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetViewInsets);
      final book = _LocalNotebook();
      final header = find.byType(AppBar);
      final save = find.widgetWithText(FilledButton, 'Save');
      await tester.pumpWidget(MaterialApp(home: NotebookHome(book: book)));

      expect(find.byType(FloatingActionButton), findsOneWidget);
      expect(
        tester.getTopLeft(find.byTooltip('Quick actions')).dy,
        greaterThan(tester.getBottomLeft(header).dy),
      );
      await _openQuickActions(tester);
      expect(find.byType(FloatingActionButton), findsNWidgets(4));
      expect(find.byTooltip('Sync now'), findsNothing);
      final toggle = find.byTooltip('Close quick actions');
      for (final action in ['Settings', 'Search', 'New memo']) {
        final item = find.byTooltip(action);
        expect(item.hitTestable(), findsOneWidget);
        expect(tester.getSize(item), tester.getSize(toggle));
        expect(
          tester.getTopLeft(item).dy,
          greaterThan(tester.getBottomLeft(header).dy),
        );
        expect(
          tester.getBottomLeft(item).dy,
          lessThan(tester.getTopLeft(toggle).dy),
        );
      }
      await tester.tap(find.byTooltip('Search'));
      await tester.pumpAndSettle();
      expect(
        tester.getTopLeft(find.byType(TextField)).dy,
        greaterThanOrEqualTo(tester.getBottomLeft(header).dy),
      );
      await tester.tap(find.byTooltip('Close search'));
      await tester.pumpAndSettle();
      await _chooseQuickAction(tester, 'New memo');

      tester.view.viewInsets = const FakeViewPadding(bottom: 280);
      await tester.enterText(find.byType(TextField), 'Keyboard test');
      await tester.pumpAndSettle();
      expect(
        tester.getTopLeft(save).dy,
        greaterThan(tester.getBottomLeft(header).dy),
      );
      expect(tester.getBottomLeft(save).dy, lessThanOrEqualTo(320));
      await tester.tap(save);
      tester.view.resetViewInsets();
      await tester.pumpAndSettle();
      expect(book.memos.single.content, 'Keyboard test');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('quick action buttons fit above navigation in landscape', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(568, 320);
    tester.view.padding = const FakeViewPadding(
      left: 32,
      right: 24,
      bottom: 12,
    );
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetPadding);
    await tester.pumpWidget(
      MaterialApp(
        builder: (_, child) => FnOsMobileInsets(child: child!),
        home: NotebookHome(book: _LocalNotebook()),
      ),
    );
    final toggle = find.byTooltip('Quick actions');
    final closedPosition = tester.getCenter(toggle);
    await _openQuickActions(tester);

    final actionLabels = [
      'Settings',
      'Search',
      'New memo',
      'Close quick actions',
    ];
    for (final label in actionLabels) {
      final action = find.byTooltip(label);
      expect(action.hitTestable(), findsOneWidget);
      final rect = tester.getRect(action);
      expect(rect.left, greaterThan(32));
      expect(rect.right, lessThan(568 - 24));
      expect(
        rect.top,
        greaterThan(tester.getBottomLeft(find.byType(AppBar)).dy),
      );
      expect(
        rect.bottom,
        lessThan(tester.getTopLeft(find.byType(NavigationBar)).dy),
      );
      expect(rect.center.dy, closedPosition.dy);
    }
    expect(
      tester.getCenter(find.byTooltip('Close quick actions')),
      closedPosition,
    );
    await tester.tapAt(const Offset(48, 108));
    await tester.pumpAndSettle();
    expect(find.byType(FloatingActionButton), findsOneWidget);
    await _openQuickActions(tester);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(toggle, findsOneWidget);
    expect(find.byType(FloatingActionButton), findsOneWidget);
  });

  testWidgets(
    'fnOS mobile header uses the reported top inset or its fallback',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPadding);
      addTearDown(tester.view.resetViewPadding);
      await tester.pumpWidget(
        MaterialApp(
          builder: (_, child) => FnOsMobileInsets(child: child!),
          home: NotebookHome(book: _LocalNotebook()),
        ),
      );
      final title = find.descendant(
        of: find.byType(AppBar),
        matching: find.text('Memos'),
      );
      expect(tester.getCenter(title).dy, 66);
      tester.view.padding = const FakeViewPadding(top: 52);
      tester.view.viewPadding = const FakeViewPadding(top: 52);
      await tester.pumpAndSettle();
      expect(tester.getCenter(title).dy, 80);
    },
    variant: TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.iOS,
    }),
  );

  testWidgets(
    'pulling down from the top syncs when released',
    (tester) async {
      final book = _ServerNotebook();
      await tester.pumpWidget(MaterialApp(home: NotebookHome(book: book)));

      final tabs = ['Timeline', 'Tags', 'Archive', 'Files', 'Explore'];
      for (final tab in tabs) {
        await tester.tap(find.widgetWithText(NavigationDestination, tab));
        await tester.pumpAndSettle();
        final scrollable = find.byType(Scrollable).first;
        final before = book.syncCalls;
        await tester.drag(scrollable, const Offset(0, 35));
        await tester.pumpAndSettle();
        expect(book.syncCalls, before);
        final gesture = await tester.startGesture(tester.getCenter(scrollable));
        await gesture.moveBy(const Offset(0, 280));
        await tester.pump();
        expect(book.syncCalls, before);
        await gesture.up();
        await tester.pumpAndSettle();
        expect(book.syncCalls, before + 1);
      }
    },
    variant: TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.iOS,
    }),
  );

  testWidgets(
    'iOS keeps HTTP consent and offers Settings only after a LAN failure',
    (tester) async {
      final book = await _openConnection(tester);
      await tester.enterText(urlField, 'http://192.168.1.20:5230/');
      await tester.pumpAndSettle();
      expect(hint, findsOneWidget);
      expect(settings, findsNothing);
      expect(book.attempts, 0);
      await tester.tap(find.text('Connect'));
      await tester.pumpAndSettle();
      expect(find.text('Confirm that HTTP is allowed'), findsOneWidget);
      expect(book.attempts, 0);
      await tester.tap(find.byType(Checkbox));
      book.failure = unreachable;
      await tester.pumpAndSettle();
      await tester.tap(find.text('Connect'));
      await tester.pumpAndSettle();
      expect(book.attempts, 1);
      expect(settings, findsOneWidget);
      expect(find.textContaining('Check your Wi-Fi'), findsOneWidget);
      expect(find.byType(AlertDialog), findsOneWidget);

      const launcher = MethodChannel('plugins.flutter.io/url_launcher');
      final messenger = tester.binding.defaultBinaryMessenger;
      MethodCall? invocation;
      messenger.setMockMethodCallHandler(launcher, (call) async {
        invocation = call;
        return false;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(launcher, null));
      await tester.tap(settings);
      await tester.pumpAndSettle();
      expect(invocation?.arguments['url'], 'app-settings:');
      expect(invocation?.arguments['useSafariVC'], isFalse);
      expect(find.textContaining('Privacy & Security'), findsOneWidget);
      expect(book.attempts, 1);

      book.failure = null;
      await tester.tap(find.text('Connect'));
      await tester.pumpAndSettle();
      expect(book.attempts, 2);
      expect(find.byType(AlertDialog), findsNothing);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  testWidgets(
    'iOS distinguishes LAN hosts and clears stale permission guidance',
    (tester) async {
      final book = await _openConnection(tester)
        ..failure = unreachable;
      for (final host in [
        '10.0.0.1',
        '172.31.0.1',
        '[fd00::1]',
        'notes.local',
      ]) {
        await tester.enterText(urlField, 'https://$host');
        await tester.pumpAndSettle();
        expect(hint, findsOneWidget, reason: host);
      }
      await tester.tap(find.text('Connect'));
      await tester.pumpAndSettle();
      expect(settings, findsOneWidget);
      for (final host in ['172.32.0.1', '127.0.0.1', 'notes.example.org']) {
        await tester.enterText(urlField, 'https://$host');
        await tester.pumpAndSettle();
        expect(hint, findsNothing, reason: host);
        expect(settings, findsNothing);
      }
      await tester.tap(find.text('Connect'));
      await tester.pumpAndSettle();
      expect(settings, findsNothing);
      expect(book.attempts, 2);

      await tester.enterText(urlField, 'https://notes.local');
      for (final (error, text) in [
        (const MemosException(401), 'The access token is invalid'),
        (TimeoutException('timeout'), 'Connection timed out'),
        (const SocketException('Failed host lookup'), 'Could not resolve'),
        (
          const SocketException('refused', osError: OSError('', 61)),
          'Connection refused',
        ),
      ]) {
        book.failure = error;
        await tester.pumpAndSettle();
        await tester.tap(find.text('Connect'));
        await tester.pumpAndSettle();
        expect(find.textContaining(text), findsOneWidget);
        expect(settings, findsNothing);
      }
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  testWidgets('Android never shows the iOS settings action', (tester) async {
    final book = await _openConnection(tester);
    book.failure = unreachable;
    await tester.enterText(urlField, 'https://192.168.1.20');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Connect'));
    await tester.pumpAndSettle();
    expect(hint, findsNothing);
    expect(settings, findsNothing);
    expect(book.attempts, 1);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  test('saved bottom menu preserves order and tolerates stale data', () {
    expect(NotebookTab.fromStorage('archive,timeline,archive,unknown,tags'), [
      NotebookTab.archive,
      NotebookTab.timeline,
      NotebookTab.tags,
    ]);
    expect(NotebookTab.fromStorage('tags,explore'), [
      NotebookTab.tags,
      NotebookTab.explore,
    ]);
    expect(NotebookTab.fromStorage(null), NotebookTab.values);
    expect(NotebookTab.fromStorage('unknown,'), NotebookTab.values);
  });

  testWidgets('bottom menu reorders, restores hidden pages and cancels edits', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(360, 640));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final book = _LocalNotebook()
      ..navigationTabs = NotebookTab.fromStorage(
        'timeline,tags,archive,explore',
      );
    await tester.pumpWidget(MaterialApp(home: NotebookHome(book: book)));
    await _chooseQuickAction(tester, 'Settings');

    Future<void> openMenu() async {
      await tester.scrollUntilVisible(find.text('Bottom menu'), 150);
      await tester.tap(find.text('Bottom menu'));
      await tester.pumpAndSettle();
    }

    Finder option(String label) => find.widgetWithText(CheckboxListTile, label);
    Future<void> move(NotebookTab tab, String past) async {
      final handle = find.descendant(
        of: find.byKey(ValueKey(tab)),
        matching: find.byIcon(Icons.drag_handle_rounded),
      );
      final delta =
          tester.getCenter(option(past)).dy - tester.getCenter(handle).dy;
      await tester.timedDrag(
        handle,
        Offset(0, delta + delta.sign * 24),
        const Duration(milliseconds: 500),
      );
      await tester.pumpAndSettle();
    }

    await openMenu();
    expect(tester.widget<CheckboxListTile>(option('Files')).value, isFalse);
    await tester.tap(find.byIcon(Icons.drag_handle_rounded).first);
    await tester.pumpAndSettle();
    expect(tester.widget<CheckboxListTile>(option('Timeline')).value, isTrue);
    await move(NotebookTab.archive, 'Timeline');
    await tester.tap(option('Tags'));
    await tester.pumpAndSettle();
    expect(find.text('Hidden'), findsOneWidget);
    await tester.tap(option('Tags'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(book.navigationTabs, [
      NotebookTab.archive,
      NotebookTab.timeline,
      NotebookTab.explore,
      NotebookTab.tags,
    ]);
    expect(find.text('Archive · Timeline · Explore · Tags'), findsOneWidget);
    await openMenu();
    await move(NotebookTab.archive, 'Explore');
    expect(
      tester.getCenter(option('Archive')).dy,
      greaterThan(tester.getCenter(option('Explore')).dy),
    );
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();
    final bar = tester.widget<NavigationBar>(find.byType(NavigationBar));
    expect(bar.destinations.cast<NavigationDestination>().map((d) => d.label), [
      'Archive',
      'Timeline',
      'Explore',
      'Tags',
    ]);
    expect(bar.selectedIndex, 1);
    await tester.pumpWidget(
      MaterialApp(
        home: NotebookHome(key: UniqueKey(), book: book),
      ),
    );
    await tester.pumpAndSettle();
    final reopened = tester.widget<NavigationBar>(find.byType(NavigationBar));
    expect(reopened.selectedIndex, 0);
    expect(
      (reopened.destinations.first as NavigationDestination).label,
      'Archive',
    );
  });

  testWidgets(
    'bottom menu can hide the current page and leave one page visible',
    (tester) async {
      final book = _LocalNotebook();
      await tester.pumpWidget(MaterialApp(home: NotebookHome(book: book)));
      await tester.tap(find.widgetWithText(NavigationDestination, 'Archive'));
      await tester.pumpAndSettle();

      Future<void> openMenu() async {
        await _chooseQuickAction(tester, 'Settings');
        await tester.scrollUntilVisible(find.text('Bottom menu'), 150);
        await tester.tap(find.text('Bottom menu'));
        await tester.pumpAndSettle();
      }

      Future<void> saveMenu() async {
        await tester.tap(find.widgetWithText(FilledButton, 'Save'));
        await tester.pumpAndSettle();
        await tester.pageBack();
        await tester.pumpAndSettle();
      }

      Finder option(String label) =>
          find.widgetWithText(CheckboxListTile, label);
      await openMenu();
      await tester.tap(option('Files'));
      await tester.pumpAndSettle();
      await tester.tap(option('Archive'));
      await tester.pumpAndSettle();
      await tester.tap(option('Timeline'));
      await tester.pumpAndSettle();
      await saveMenu();
      final bar = tester.widget<NavigationBar>(find.byType(NavigationBar));
      expect(
        bar.destinations.cast<NavigationDestination>().map(
          (item) => item.label,
        ),
        ['Tags', 'Explore'],
      );
      expect(bar.selectedIndex, 0);
      expect(find.byTooltip('Quick actions'), findsOneWidget);

      await openMenu();
      expect(tester.widget<CheckboxListTile>(option('Archive')).value, isFalse);
      await tester.tap(option('Explore'));
      await tester.pumpAndSettle();
      expect(tester.widget<CheckboxListTile>(option('Tags')).onChanged, isNull);
      await saveMenu();
      expect(book.navigationTabs, [NotebookTab.tags]);
      expect(find.byType(NavigationBar), findsNothing);
      await _chooseQuickAction(tester, 'New memo');
      expect(find.byType(TextField), findsOneWidget);
    },
  );

  testWidgets('existing bottom menus can opt into the attachment library', (
    tester,
  ) async {
    final book = _LocalNotebook()
      ..navigationTabs = NotebookTab.fromStorage('tags,timeline');
    await tester.pumpWidget(MaterialApp(home: NotebookHome(book: book)));
    expect(find.text('Files'), findsNothing);
    await _chooseQuickAction(tester, 'Settings');
    await tester.scrollUntilVisible(find.text('Bottom menu'), 150);
    await tester.tap(find.text('Bottom menu'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(CheckboxListTile, 'Files'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(book.navigationTabs, [
      NotebookTab.tags,
      NotebookTab.timeline,
      NotebookTab.attachments,
    ]);
    await tester.tap(find.text('Files'));
    await tester.pumpAndSettle();
    expect(find.text('No attachments'), findsOneWidget);
  });

  testWidgets(
    'attachment library filters, searches, previews and opens the source memo',
    (tester) async {
      final now = DateTime.utc(2026);
      final book = _FileNotebook()
        ..memos = [
          Memo(
            id: 'photos',
            content: 'Holiday',
            created: now,
            updated: now,
            attachments: const [
              Attachment(
                id: 'photo',
                name: 'lake.png',
                type: 'application/octet-stream',
                url: 'https://example.org/lake',
              ),
            ],
          ),
          Memo(
            id: 'notes',
            content: 'Trip report',
            created: now,
            updated: now,
            archived: true,
            attachments: const [
              Attachment(
                id: 'one',
                name: 'packing.txt',
                type: 'text/plain; charset=UTF-8',
                path: 'abc',
              ),
              Attachment(
                id: 'two',
                name: 'ticket.pdf',
                type: 'application/pdf',
                url: 'https://example.org/ticket',
              ),
            ],
          ),
          Memo(
            id: 'removed',
            content: 'Removed',
            created: now,
            updated: now,
            deleted: true,
            attachments: const [
              Attachment(
                id: 'deleted',
                name: 'deleted.txt',
                type: 'text/plain',
              ),
            ],
          ),
        ];
      await tester.pumpWidget(MaterialApp(home: NotebookHome(book: book)));
      await tester.tap(find.text('Files'));
      await tester.pumpAndSettle();
      expect(find.text('deleted.txt'), findsNothing);
      expect(find.text('packing.txt'), findsOneWidget);
      await tester.tap(find.text('Images'));
      await tester.pumpAndSettle();
      expect(find.text('packing.txt'), findsNothing);
      final loads = book.imageLoads;
      await tester.tap(find.byType(Image).first);
      await tester.pumpAndSettle();
      expect(book.imageLoads, loads);
      expect(find.byType(InteractiveViewer), findsOneWidget);
      expect(find.text('lake.png'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Other'));
      await tester.pumpAndSettle();
      expect(find.byType(Image), findsNothing);
      await _chooseQuickAction(tester, 'Search');
      await tester.enterText(find.byType(TextField), 'PACKING');
      await tester.pumpAndSettle();
      expect(find.text('ticket.pdf'), findsNothing);
      await tester.enterText(find.byType(TextField), 'report');
      await tester.pumpAndSettle();
      expect(find.text('ticket.pdf'), findsOneWidget);
      await tester.tap(find.text('packing.txt'));
      await tester.pumpAndSettle();
      expect(find.text('Contents of packing.txt'), findsOneWidget);
      expect(find.byTooltip('Share attachment'), findsOneWidget);
      expect(find.byTooltip('Save attachment'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(BottomAppBar),
          matching: find.byTooltip('View memo'),
        ),
        findsOneWidget,
      );
      await tester.tap(find.byTooltip('View memo'));
      await tester.pumpAndSettle();
      expect(find.text('Trip report', findRichText: true), findsOneWidget);
      await tester.tap(find.text('ticket.pdf'));
      await tester.pumpAndSettle();
      expect(find.text('Open with system'), findsOneWidget);
    },
  );

  testWidgets('memo attachments support retry, overflow and editor preview', (
    tester,
  ) async {
    final now = DateTime.utc(2026);
    final book = _FileNotebook()
      ..fail = true
      ..memos = [
        Memo(
          id: 'four',
          content: 'Documents',
          created: now,
          updated: now,
          attachments: [
            for (var i = 1; i <= 4; i++)
              Attachment(id: '$i', name: '$i.txt', type: 'text/plain'),
          ],
        ),
      ];
    await tester.pumpWidget(MaterialApp(home: NotebookHome(book: book)));
    await tester.tap(find.text('+1'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('4.txt'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Save attachment'), findsNothing);
    book.fail = false;
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(find.text('Contents of 4.txt'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(8, 8));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Memo actions'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Edit'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('1.txt'));
    await tester.pumpAndSettle();
    expect(find.text('Contents of 1.txt'), findsOneWidget);
    expect(book.memos.single.attachments, hasLength(4));
  });

  testWidgets('memo tags remain usable when the Tags page is hidden', (
    tester,
  ) async {
    final now = DateTime.now();
    final book = _LocalNotebook()
      ..navigationTabs = [NotebookTab.timeline, NotebookTab.archive]
      ..memos = [
        Memo(
          id: 'one',
          content: 'A named note #work',
          created: now,
          updated: now,
        ),
        Memo(id: 'two', content: 'Another note', created: now, updated: now),
      ];
    await tester.pumpWidget(MaterialApp(home: NotebookHome(book: book)));
    await tester.tap(find.text('#work'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(InputChip, '#work'), findsOneWidget);
    expect(find.text('Another note', findRichText: true), findsNothing);
    expect(
      tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex,
      0,
    );
  });

  test(
    'device-only and server deletion records survive storage with distinct sync behavior',
    () {
      final now = DateTime.utc(2026);
      final memo = Memo(
        id: 'local-id',
        remoteId: 'memos/one',
        content: 'Private note',
        created: now,
        updated: now,
      );
      final local = Memo.fromJson(
        memo.markDeleted(onServer: false, at: now).toJson(),
      );
      final server = Memo.fromJson(
        memo.markDeleted(onServer: true, at: now).toJson(),
      );
      expect(local.deleted, isTrue);
      expect(local.content, isEmpty);
      expect(local.remoteId, 'memos/one');
      expect(local.pending, isFalse);
      expect(local.keepOnPull, isTrue);
      expect(server.deleted && server.pending && server.keepOnPull, isTrue);
    },
  );

  testWidgets('disabling server deletion changes the delete confirmation', (
    tester,
  ) async {
    final book = _ServerNotebook();
    final now = DateTime.now();
    book.memos.add(
      Memo(
        id: 'one',
        remoteId: 'memos/one',
        content: 'Private note',
        created: now,
        updated: now,
      ),
    );
    await tester.pumpWidget(MaterialApp(home: NotebookSettings(book: book)));
    final flag = find.widgetWithText(SwitchListTile, 'Delete on server too');
    await tester.scrollUntilVisible(flag, 150);
    await tester.pumpAndSettle();
    await tester.tap(flag);
    await tester.pumpAndSettle();
    expect(book.preferences.syncDeletions, isFalse);

    await tester.pumpWidget(MaterialApp(home: NotebookHome(book: book)));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Memo actions'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect(
      find.text(
        'This removes the memo from this device and keeps the server copy.',
      ),
      findsOneWidget,
    );
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect(book.memos.single.deleted, isTrue);
    expect(book.memos.single.pending, isFalse);
  });
  test('checkbox editing skips task-like lines inside code fences', () {
    const content = '~~~md\n- [ ] Example\n~~~\n- [ ] Real task';
    expect(
      toggleTask(content, 0),
      '~~~md\n- [ ] Example\n~~~\n- [x] Real task',
    );
  });
  testWidgets('write, find by tag, check a task, archive, and restore a memo', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final book = _LocalNotebook();
    await tester.pumpWidget(
      MaterialApp(
        theme: notebookTheme(Brightness.light),
        home: NotebookHome(book: book),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Your notebook is empty'), findsOneWidget);
    await _chooseQuickAction(tester, 'New memo');
    await tester.enterText(
      find.byType(TextField),
      '## Weekend\n\n- [ ] Water plants\n\n#garden',
    );
    await tester.pump();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(book.memos.single.tags, {'garden'});
    await tester.tap(find.byIcon(Icons.check_box_outline_blank_rounded));
    await tester.pumpAndSettle();
    expect(book.memos.single.content, contains('[x]'));
    await tester.tap(find.text('#garden').last);
    await tester.pumpAndSettle();
    expect(find.text('Tags'), findsWidgets);
    await tester.tap(find.byTooltip('Memo actions'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Archive').last);
    await tester.pumpAndSettle();
    expect(book.memos.single.archived, isTrue);
    await tester.tap(find.byType(NavigationDestination).at(2));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Memo actions'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Move to timeline'));
    await tester.pumpAndSettle();
    expect(book.memos.single.archived, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'server configuration is required before editing; Explore loads later pages',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: NotebookHome(book: _LocalNotebook(configured: false)),
        ),
      );
      expect(find.text('Set up server'), findsOneWidget);
      expect(find.text('New memo'), findsNothing);
      await tester.tap(find.text('Set up server'));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(TextField, 'Server URL'), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpWidget(
        MaterialApp(home: NotebookHome(book: _ServerNotebook())),
      );
      await tester.tap(find.text('Explore'));
      await tester.pumpAndSettle();
      expect(find.text('Shared memo one', findRichText: true), findsOneWidget);
      await tester.tap(find.text('Load more'));
      await tester.pumpAndSettle();
      expect(find.text('Shared memo two', findRichText: true), findsOneWidget);
      expect(find.text('Load more'), findsNothing);
      await _chooseQuickAction(tester, 'Search');
      await tester.enterText(find.byType(TextField), 'TWO');
      await tester.pumpAndSettle();
      expect(find.text('Shared memo one', findRichText: true), findsNothing);
      expect(find.text('Shared memo two', findRichText: true), findsOneWidget);
    },
  );

  testWidgets('pairs fnOS and saves a selected photo as a server attachment', (
    tester,
  ) async {
    var paired = false;
    final api = MemosApi(
      const Account(
        'example',
        'https://notes.example.net/',
        'users/1',
        'Memos',
        ApiVersion.calendar,
      ),
      'token',
      client: MockClient((request) async {
        final Object payload;
        switch ((request.method, request.url.path)) {
          case ('GET', '/api/memos:bookmarkSnapshots'):
            return http.Response('', 404);
          case ('GET', '/file/fnos/status'):
            payload = 'gateway';
          case ('GET', '/file/fnos/capabilities'):
            payload = {'bound': paired, 'library': true};
          case ('POST', '/file/fnos/bindings'):
            expect(jsonDecode(request.body), {'code': '123456'});
            paired = true;
            payload = true;
          case ('GET', '/file/fnos/library'):
            expect(paired, isTrue);
            payload = {
              'items': [
                {'name': 'NAS photo.jpg', 'ref': 'opaque-ref'},
              ],
              'next': 0,
            };
          case ('GET', '/file/fnos/preview'):
            return http.Response('', 404);
          case ('POST', '/file/fnos/resolve'):
            expect(request.url.queryParameters['ref'], 'opaque-ref');
            payload = {
              'name': 'attachments/nas-photo',
              'filename': 'NAS photo.jpg',
              'type': 'image/jpeg',
            };
          default:
            fail('Unexpected request ${request.url}');
        }
        return http.Response(
          jsonEncode(payload),
          200,
          headers: {'content-type': 'application/json'},
        );
      }),
    );
    addTearDown(api.close);
    final book = _FileNotebook(api: api);
    await tester.pumpWidget(MaterialApp(home: NotebookHome(book: book)));
    await _chooseQuickAction(tester, 'New memo');
    await tester.tap(find.byTooltip('fnOS Photos'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '123456');
    await tester.tap(find.text('Pair'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('NAS photo.jpg'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add attachments (1)'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(InputChip, 'NAS photo.jpg'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await tester.pumpAndSettle();
    expect(book.memos.single.attachments.single.remote, {
      'name': 'attachments/nas-photo',
    });
  });

  testWidgets(
    'Moments selects fnOS photos directly and publishes without text',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(360, 780));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final resolved = <String>[];
      final api = MemosApi(
        const Account(
          'example',
          'https://notes.example.net/',
          'users/1',
          'Memos',
          ApiVersion.calendar,
        ),
        'token',
        client: MockClient((request) async {
          final Object payload;
          switch ((request.method, request.url.path)) {
            case ('GET', '/file/fnos/status'):
              payload = 'gateway';
            case ('GET', '/file/fnos/capabilities'):
              payload = {'bound': true, 'library': true, 'direct': true};
            case ('GET', '/file/fnos/library'):
              expect(request.url.queryParameters['offset'], '0');
              payload = {
                'items': [
                  {'name': 'NAS photo.jpg', 'ref': 'opaque-a'},
                  {'name': 'Other photo.jpg', 'ref': 'opaque-b'},
                ],
                'next': 0,
              };
            case ('GET', '/file/fnos/preview'):
              return http.Response('', 404);
            case ('POST', '/file/fnos/resolve'):
              final query = request.url.queryParameters;
              final ref = query['ref']!;
              resolved.add(ref);
              payload = {
                'name': 'attachments/$ref',
                'filename': query['name'],
                'type': 'image/jpeg',
              };
            case ('POST', '/file/fnos/direct'):
              expect(jsonDecode(request.body), {
                'ref': 'opaque-a',
                'durable': true,
              });
              payload = {
                'url': 'https://photos.example.net/d/abc',
                'expiresAt': 0,
              };
            default:
              fail('Unexpected ${request.method} ${request.url}');
          }
          return http.Response(
            jsonEncode(payload),
            200,
            headers: {'content-type': 'application/json'},
          );
        }),
      );
      addTearDown(api.close);
      final book = _FileNotebook(api: api)
        ..preferences = const NotebookPreferences(autosave: true);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: MomentComposer(book: book)),
        ),
      );
      await tester.pumpAndSettle();

      Future<void> pickPhotos({bool both = false, bool asLinks = false}) async {
        await tester.tap(find.byTooltip('fnOS Photos'));
        await tester.pumpAndSettle();
        expect(find.byType(TextField), findsNothing);
        await tester.tap(find.text('NAS photo.jpg'));
        if (both) await tester.tap(find.text('Other photo.jpg'));
        await tester.pumpAndSettle();
        if (asLinks) {
          await tester.tap(find.widgetWithText(FilterChip, 'Insert links'));
          await tester.pumpAndSettle();
        }
        await tester.tap(
          find.text(
            '${asLinks ? 'Insert links' : 'Add attachments'} (${both ? 2 : 1})',
          ),
        );
        await tester.pumpAndSettle();
      }

      await pickPhotos(both: true);
      expect(resolved, ['opaque-a', 'opaque-b']);
      expect(book.memos, isEmpty);
      final other = find.widgetWithText(InputChip, 'Other photo.jpg');
      tester.widget<InputChip>(other).onDeleted!();
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(OutlinedButton, 'Save'));
      await tester.pumpAndSettle();
      expect(book.memos.single.content, isEmpty);
      expect(book.memos.single.attachments.single.remote, {
        'name': 'attachments/opaque-a',
      });
      expect(find.byType(InputChip), findsNothing);

      book.memos.clear();
      await tester.enterText(find.byType(TextField), 'Keep this caption');
      await pickPhotos();
      await tester.tap(find.byTooltip('Expand editor'));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(InputChip, 'NAS photo.jpg'), findsOneWidget);
      expect(find.text('Keep this caption'), findsOneWidget);
      await tester.pump(const Duration(seconds: 1));
      expect(book.memos, isEmpty);
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await tester.pumpAndSettle();
      expect(book.memos.single.content, 'Keep this caption');
      expect(book.memos.single.attachments.single.name, 'NAS photo.jpg');
      expect(find.byType(InputChip), findsNothing);

      book.memos.clear();
      await tester.enterText(find.byType(TextField), 'With a link');
      await pickPhotos(asLinks: true);
      await tester.tap(find.widgetWithText(OutlinedButton, 'Save'));
      await tester.pumpAndSettle();
      expect(
        book.memos.single.content,
        'With a link\n\n![NAS photo.jpg](<https://photos.example.net/d/abc>)\n',
      );
      expect(book.memos.single.attachments, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Moments fits a narrow phone and queues only submitted comments',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(360, 780));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final api = MemosApi(
        const Account(
          'example',
          'https://notes.example.net/',
          'users/1',
          'Memos',
          ApiVersion.calendar,
        ),
        'test',
        client: MockClient((request) async {
          final Object payload;
          switch (request.url.path) {
            case '/api/memos:bookmarkSnapshots':
              payload = {'snapshots': []};
            case '/api/users/1':
              payload = {'username': 'alex', 'displayName': 'Alex'};
            case '/api/users/1/settings/GENERAL':
              payload = {'generalSetting': {}};
            case '/api/memos':
              expect(
                request.url.queryParameters['filter'],
                'parent == "memos/moment"',
              );
              payload = {'memos': []};
            default:
              return http.Response('', 404);
          }
          return http.Response(jsonEncode(payload), 200);
        }),
      );
      addTearDown(api.close);
      final now = DateTime.now();
      final book = _FileNotebook(api: api)
        ..preferences = const NotebookPreferences(autosave: true)
        ..memos = [
          Memo(
            id: 'moment',
            remoteId: 'memos/moment',
            creator: 'users/1',
            content: 'An afternoon outside',
            created: now,
            updated: now,
            visibility: 'PUBLIC',
            attachments: const [
              Attachment(id: 'photo', name: 'Outside.jpg', type: 'image/jpeg'),
            ],
          ),
        ];
      await tester.pumpWidget(
        MaterialApp(
          theme: notebookTheme(Brightness.light),
          home: NotebookHome(book: book),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(MomentProfileHeader), findsOneWidget);
      expect(find.byType(MomentComposer), findsOneWidget);
      expect(find.byTooltip('fnOS Photos'), findsNothing);
      expect(find.text('My bookmarks'), findsOneWidget);
      final image = find.byType(AttachmentThumbnail);
      expect(tester.getSize(image).width, greaterThan(230));
      expect(tester.getSize(image).width, tester.getSize(image).height);
      final comments = find.text('Comments');
      await tester.ensureVisible(comments);
      await tester.pumpAndSettle();
      await tester.tap(comments);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'A reply');
      await tester.pump(const Duration(seconds: 1));
      expect(book.memos, hasLength(1));
      await tester.tap(find.text('Post comment'));
      await tester.pumpAndSettle();
      expect(
        book.memos.singleWhere((m) => m.parent != null).parent,
        'memos/moment',
      );
      expect(find.byType(MomentCard), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('memo details loads the discussion and supports social actions', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(360, 780));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final now = DateTime.utc(2026, 1, 1);
    final memo = Memo(
      id: 'moment',
      remoteId: 'memos/moment',
      content: 'A shared moment',
      creator: 'users/2',
      created: now,
      updated: now,
    );
    Map<String, Object?> row(String id, String content, String parent) => {
      'name': 'memos/$id',
      'parent': 'memos/$parent',
      'content': content,
      'creator': 'users/2',
      'commentCount': id == 'first' ? 1 : 0,
      'createTime': now.toIso8601String(),
    };
    const reaction = {
      'name': 'memos/moment/reactions/like-id',
      'creator': 'users/1',
      'reactionType': '👍',
    };
    var liked = false;
    var bookmarked = true;
    var failNextRefresh = false;
    final commentRequests = <(String?, String?)>[];
    final api = MemosApi(
      const Account(
        'example',
        'https://notes.example.net/',
        'users/1',
        'Memos',
        ApiVersion.calendar,
      ),
      'test',
      client: MockClient((request) async {
        final Object payload;
        switch ((request.method, request.url.path)) {
          case ('GET', '/api/memos:bookmarkSnapshots'):
            payload = {'snapshots': []};
          case ('GET', '/api/users/2'):
            payload = {'displayName': 'Friend'};
          case ('GET', '/file/fnos/status'):
            return http.Response('', 404);
          case ('GET', '/api/memos/moment'):
            payload = {
              'name': memo.remoteId,
              'content': memo.content,
              'visibility': 'PUBLIC',
              'commentCount': 2,
              'reactions': [if (liked) reaction],
              'bookmarked': bookmarked,
            };
          case ('POST', '/api/memos/moment/reactions'):
            expect(jsonDecode(request.body), {
              'reaction': {'reactionType': '👍'},
            });
            liked = true;
            payload = reaction;
          case ('DELETE', '/api/memos/moment/reactions/like-id'):
            liked = false;
            payload = {};
          case ('PATCH', '/api/memos/moment'):
            expect(request.url.queryParameters['updateMask'], 'bookmarked');
            bookmarked =
                (jsonDecode(request.body) as Map)['bookmarked'] as bool;
            payload = {};
          case ('GET', '/api/memos'):
            final query = request.url.queryParameters;
            final filter = query['filter'];
            final cursor = query['pageToken'];
            commentRequests.add((filter, cursor));
            if (failNextRefresh) {
              failNextRefresh = false;
              return http.Response('', 503);
            }
            payload = switch ((filter, cursor)) {
              ('parent == "memos/moment"', null) => {
                'memos': [row('first', 'A first comment', 'moment')],
                'nextPageToken': 'next-comments',
              },
              ('parent == "memos/moment"', 'next-comments') => {
                'memos': [row('second', 'A later comment', 'moment')],
              },
              ('parent == "memos/first"', null) => {
                'memos': [row('nested', 'A nested reply', 'first')],
              },
              _ => fail('Unexpected comment query: $query'),
            };
          default:
            fail('Unexpected ${request.method} ${request.url}');
        }
        return http.Response(
          jsonEncode(payload),
          200,
          headers: {'content-type': 'application/json'},
        );
      }),
    );
    addTearDown(api.close);
    final book = _LocalNotebook(api: api)..memos = [memo];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MomentCard(book: book, api: api, memo: memo),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(commentRequests, isEmpty);
    await tester.tap(find.text(memo.content, findRichText: true));
    await tester.pumpAndSettle();
    expect(find.byType(MemoDetails), findsOneWidget);
    expect(find.text('A first comment', findRichText: true), findsOneWidget);
    expect(find.text('A later comment', findRichText: true), findsNothing);
    final bodyCard = find.ancestor(
      of: find.text(memo.content, findRichText: true),
      matching: find.byType(Card),
    );
    final discussionCard = find.ancestor(
      of: find.text('Discussion'),
      matching: find.byType(Card),
    );
    expect(bodyCard, findsOneWidget);
    expect(discussionCard, findsOneWidget);
    expect(tester.widget(bodyCard), isNot(same(tester.widget(discussionCard))));
    for (final label in ['Like', 'Comments', 'Remove bookmark']) {
      expect(
        find.descendant(of: bodyCard, matching: find.text(label)),
        findsOneWidget,
      );
    }
    expect(
      find.descendant(
        of: discussionCard,
        matching: find.byTooltip('Refresh comments'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: discussionCard,
        matching: find.text('A first comment', findRichText: true),
      ),
      findsOneWidget,
    );

    failNextRefresh = true;
    await tester.tap(find.byTooltip('Refresh comments'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Retry comments'));
    await tester.pumpAndSettle();
    expect(commentRequests, List.filled(3, ('parent == "memos/moment"', null)));

    await tester.tap(find.text('Like'));
    await tester.pumpAndSettle();
    expect(liked, isTrue);
    expect(
      find.descendant(of: bodyCard, matching: find.text('1 likes')),
      findsOneWidget,
    );
    await tester.tap(find.text('Unlike'));
    await tester.pumpAndSettle();
    expect(liked, isFalse);
    await tester.tap(find.text('Like'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove bookmark'));
    await tester.pumpAndSettle();
    expect(bookmarked, isFalse);
    await tester.tap(find.text('Bookmark'));
    await tester.pumpAndSettle();
    expect(bookmarked, isTrue);

    await tester.tap(find.text('Load more comments'));
    await tester.pumpAndSettle();
    expect(commentRequests.last, ('parent == "memos/moment"', 'next-comments'));
    expect(find.text('A later comment', findRichText: true), findsOneWidget);
    await tester.tap(find.text('Reply 1'));
    await tester.pumpAndSettle();
    expect(find.text('A nested reply', findRichText: true), findsOneWidget);
    await tester.tap(find.text('Comments'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'A newly posted comment');
    await tester.pump();
    await tester.tap(find.text('Post comment'));
    await tester.pumpAndSettle();
    expect(book.memos.last.parent, memo.remoteId);
    expect(book.memos.last.pending, isTrue);
    expect(
      find.text('A newly posted comment', findRichText: true),
      findsOneWidget,
    );
    expect(find.text('A nested reply', findRichText: true), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('Unlike'), findsOneWidget);
    expect(find.byTooltip('Remove bookmark'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('memo details preserves the stock Memos view', (tester) async {
    final paths = <String>[];
    final api = MemosApi(
      const Account(
        'example',
        'https://notes.example.net/',
        'users/1',
        'Memos',
        ApiVersion.calendar,
      ),
      'test',
      client: MockClient((request) async {
        paths.add(request.url.path);
        return http.Response('', 404);
      }),
    );
    addTearDown(api.close);
    final memo = Memo(
      id: 'memo',
      remoteId: 'memos/memo',
      content: 'A stock Memos note',
      created: DateTime.utc(2026),
      updated: DateTime.utc(2026),
    );
    final book = _LocalNotebook(api: api)..memos = [memo];
    await tester.pumpWidget(
      MaterialApp(
        home: MemoDetails(book: book, memo: memo),
      ),
    );
    await tester.pumpAndSettle();
    expect(paths, ['/api/memos:bookmarkSnapshots']);
    expect(find.text(memo.content, findRichText: true), findsOneWidget);
    expect(find.byTooltip('Edit'), findsOneWidget);
    expect(find.text('Discussion'), findsNothing);
  });

  testWidgets(
    'shows a saved snapshot after the original becomes inaccessible',
    (tester) async {
      final api = MemosApi(
        const Account(
          'example',
          'https://notes.example.net/',
          'users/1',
          'Memos',
          ApiVersion.calendar,
        ),
        'test',
        client: MockClient((request) async {
          final Object payload;
          switch (request.url.path) {
            case '/api/memos:bookmarkSnapshots':
              payload = {
                'snapshots': [
                  {
                    'name': 'memos/private-now',
                    'content': 'Kept this version',
                    'creatorName': 'Friend',
                  },
                ],
              };
            case '/api/users/1':
              payload = {'username': 'alex'};
            case '/api/users/1/settings/GENERAL':
              payload = {'generalSetting': {}};
            case '/api/memos/private-now':
              return http.Response('', 403);
            default:
              fail('Unexpected request ${request.url.path}');
          }
          return http.Response(jsonEncode(payload), 200);
        }),
      );
      addTearDown(api.close);
      await tester.pumpWidget(
        MaterialApp(
          home: NotebookHome(book: _LocalNotebook(api: api)),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('My bookmarks'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Kept this version'));
      await tester.pumpAndSettle();
      expect(find.text('Saved version'), findsOneWidget);
      expect(find.text('The original is no longer available'), findsOneWidget);
      expect(find.text('Latest version'), findsNothing);
    },
  );

  testWidgets('autosave updates the same memo and flushes on close', (
    tester,
  ) async {
    final book = _LocalNotebook()
      ..preferences = const NotebookPreferences(autosave: true);
    await tester.pumpWidget(MaterialApp(home: NotebookHome(book: book)));
    await _chooseQuickAction(tester, 'New memo');
    await tester.enterText(find.byType(TextField), 'Saved automatically');
    await tester.pump(const Duration(milliseconds: 700));
    await tester.pumpAndSettle();
    expect(book.memos.single.content, 'Saved automatically');
    await tester.enterText(find.byType(TextField), 'Latest edit');
    await tester.pump();
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    expect(book.memos.single.content, 'Latest edit');
    expect(find.text('Discard changes?'), findsNothing);
    expect(find.text('Timeline'), findsWidgets);
  });
}
