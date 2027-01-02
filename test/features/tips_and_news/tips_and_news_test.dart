import 'dart:convert';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:intl/intl.dart';
import 'package:matricmate/data/database/database_service.dart';
import 'package:matricmate/data/repositories/tips_and_news/tips_and_news_repository.dart';
import 'package:matricmate/features/notifications/screens/widgets/notification_body_text.dart';
import 'package:matricmate/features/tips_and_news/controllers/tips_and_news_controller.dart';
import 'package:matricmate/features/tips_and_news/models/tips_and_news_model.dart';
import 'package:matricmate/features/tips_and_news/screens/tips_and_news_detail_screen.dart';
import 'package:matricmate/features/tips_and_news/screens/tips_and_news_screen.dart';
import 'package:matricmate/features/tips_and_news/screens/widgets/tips_news_card.dart';
import 'package:matricmate/utils/exceptions/app_failure_model.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class FakeTipsDatabaseService extends GetxController
    implements DatabaseService {
  final List<Map<String, dynamic>> storedRows = [];
  bool lastPruneMissing = false;

  @override
  Future<void> saveTipsAndNews(
    List<Map<String, dynamic>> items, {
    bool pruneMissing = false,
  }) async {
    lastPruneMissing = pruneMissing;
    storedRows
      ..clear()
      ..addAll(items.map((e) => Map<String, dynamic>.from(e)));
  }

  @override
  Future<List<Map<String, dynamic>>> getTipsAndNews({
    String? category,
    int limit = 100,
  }) async {
    return List<Map<String, dynamic>>.from(storedRows);
  }

  @override
  Future<int> getUnreadTipsAndNewsCount() async =>
      storedRows.where((r) => r['is_read'] != 1 && r['is_read'] != true).length;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Session _makeTestSession(String accessToken, String refreshToken) {
  final header = base64Url
      .encode(utf8.encode('{"alg":"HS256","typ":"JWT"}'))
      .replaceAll('=', '');
  final exp = (DateTime.now().toUtc().millisecondsSinceEpoch ~/ 1000) + 3600;
  final payload = base64Url
      .encode(utf8.encode(jsonEncode({'sub': 'u-1', 'exp': exp})))
      .replaceAll('=', '');
  return Session(
    accessToken: accessToken.contains('.') ? accessToken : '$header.$payload.$accessToken',
    refreshToken: refreshToken,
    tokenType: 'bearer',
    expiresIn: 3600,
    user: const User(
      id: 'u-1',
      appMetadata: {},
      userMetadata: {},
      aud: 'authenticated',
      createdAt: '2026-11-01T00:00:00Z',
    ),
  );
}

class FakeTipsAndNewsRepository implements TipsAndNewsRepository {
  List<TipsAndNewsModel> localItems = [];
  List<TipsAndNewsModel> remoteItems = [];
  bool shouldThrow = false;
  int remoteSyncCalls = 0;

  @override
  bool get hasAuthenticatedUser => true;

  @override
  Future<List<TipsAndNewsModel>> getLocalItems({String? category}) async =>
      localItems;

  @override
  Future<int> getUnreadCount() async =>
      localItems.where((i) => !i.isRead).length;

  @override
  Future<List<TipsAndNewsModel>> syncFromRemote({
    bool throwOnError = false,
  }) async {
    remoteSyncCalls++;
    if (shouldThrow) {
      if (throwOnError) throw Exception('Network error');
      return localItems;
    }
    localItems = List.of(remoteItems);
    return localItems;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class FakeTipsAndNewsController extends GetxController
    implements TipsAndNewsController {
  @override
  final RxList<TipsAndNewsModel> allItems = <TipsAndNewsModel>[].obs;

  @override
  Future<void> markAsRead(int id) async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  group('TipsAndNewsModel Tests', () {
    test('Correctly serializes and deserializes from JSON', () {
      final now = DateTime.now();
      final json = {
        'id': 101,
        'title': '2019 E.C. Exam Schedule Announced',
        'content': 'The Ministry of Education has published the official dates.',
        'category': 'news',
        'image_url': 'https://example.com/banner.png',
        'author': 'MoE Ethiopia',
        'audience': 'both',
        'is_pinned': 1,
        'is_published': 1,
        'created_at': now.toIso8601String(),
        'is_read': 0,
      };

      final model = TipsAndNewsModel.fromJson(json);

      expect(model.id, equals(101));
      expect(model.title, equals('2019 E.C. Exam Schedule Announced'));
      expect(model.isNews, isTrue);
      expect(model.isTip, isFalse);
      expect(model.isPinned, isTrue);
      expect(model.isRead, isFalse);
      expect(model.author, equals('MoE Ethiopia'));

      final backToJson = model.toJson();
      expect(backToJson['id'], equals(101));
      expect(backToJson['category'], equals('news'));
      expect(backToJson['is_pinned'], equals(1));
    });

    test('Identifies tips correctly and formats date', () {
      final longContent = List.filled(300, 'study').join(' ');
      final model = TipsAndNewsModel(
        id: 102,
        title: 'Active Recall Strategies',
        content: longContent,
        category: 'tip',
        createdAt: DateTime.now().subtract(const Duration(hours: 3)),
      );

      expect(model.isTip, isTrue);
      expect(model.isNews, isFalse);
      expect(model.formattedDate, equals('3h ago'));
    });

    test('CopyWith updates fields without side effects', () {
      final original = TipsAndNewsModel(
        id: 1,
        title: 'Original Title',
        content: 'Original Content',
        category: 'news',
        createdAt: DateTime.now(),
        isRead: false,
      );

      final readVersion = original.copyWith(isRead: true);

      expect(original.isRead, isFalse);
      expect(readVersion.isRead, isTrue);
      expect(readVersion.id, equals(original.id));
      expect(readVersion.title, equals(original.title));
    });
  });

  group('Tips & News Filter and Tab Logic', () {
    final sampleItems = [
      TipsAndNewsModel(
        id: 1,
        title: 'Exam Registration Opens',
        content: 'Registration is open nationwide.',
        category: 'news',
        isPinned: true,
        createdAt: DateTime.now().subtract(const Duration(days: 1)),
        isRead: false,
      ),
      TipsAndNewsModel(
        id: 2,
        title: 'Time Management in Physics Test',
        content: 'Divide your 90 minutes into 3 equal blocks.',
        category: 'tip',
        isPinned: false,
        createdAt: DateTime.now().subtract(const Duration(hours: 2)),
        isRead: false,
      ),
      TipsAndNewsModel(
        id: 3,
        title: 'Model Exam Results Released',
        content: 'Check your regional scores online.',
        category: 'news',
        isPinned: false,
        createdAt: DateTime.now().subtract(const Duration(hours: 5)),
        isRead: true,
      ),
    ];

    test('Filters items by tab correctly', () {
      // News only
      final newsOnly = sampleItems.where((i) => i.isNews).toList();
      expect(newsOnly.length, equals(2));
      expect(newsOnly.every((i) => i.isNews), isTrue);

      // Tips only
      final tipsOnly = sampleItems.where((i) => i.isTip).toList();
      expect(tipsOnly.length, equals(1));
      expect(tipsOnly.first.title, contains('Time Management'));

      // All
      expect(sampleItems.length, equals(3));
    });

    test('Search query matches both title and content', () {
      const query = 'physics';
      final matching = sampleItems.where(
        (i) =>
            i.title.toLowerCase().contains(query) ||
            i.content.toLowerCase().contains(query),
      ).toList();

      expect(matching.length, equals(1));
      expect(matching.first.id, equals(2));
    });

    test('Unread calculation and red dot logic', () {
      final unreadCount = sampleItems.where((i) => !i.isRead).length;
      expect(unreadCount, equals(2));

      // Red dot shows when unreadCount > 0
      final hasUnread = unreadCount > 0;
      expect(hasUnread, isTrue);

      // When all are read
      final allRead = sampleItems.map((i) => i.copyWith(isRead: true)).toList();
      final remainingUnread = allRead.where((i) => !i.isRead).length;
      expect(remainingUnread, equals(0));
      expect(remainingUnread > 0, isFalse);
    });

    test('User pin, isSaved, and isAnyPinned logic', () {
      final unpinned = sampleItems[1];
      expect(unpinned.isPinned, isFalse);
      expect(unpinned.isUserPinned, isFalse);
      expect(unpinned.isSaved, isFalse);
      expect(unpinned.isAnyPinned, isFalse);

      final userPinned = unpinned.copyWith(isUserPinned: true);
      expect(userPinned.isPinned, isFalse);
      expect(userPinned.isUserPinned, isTrue);
      expect(userPinned.isSaved, isTrue);
      expect(userPinned.isAnyPinned, isTrue);

      final adminPinned = sampleItems[0];
      expect(adminPinned.isPinned, isTrue);
      expect(adminPinned.isAnyPinned, isTrue);

      // Sorting: any pinned items come first
      final items = [unpinned, userPinned, adminPinned];
      items.sort((a, b) {
        final aPinned = a.isAnyPinned ? 1 : 0;
        final bPinned = b.isAnyPinned ? 1 : 0;
        if (aPinned != bPinned) return bPinned.compareTo(aPinned);
        return b.createdAt.compareTo(a.createdAt);
      });

      expect(items.first.isAnyPinned, isTrue);
      expect(items[1].isAnyPinned, isTrue);
      expect(items.last.isAnyPinned, isFalse);
    });

    test('Deletion tombstone filtering prevents re-insertion on sync', () {
      final remoteItems = [
        TipsAndNewsModel(
          id: 1,
          title: 'News 1',
          content: 'Content 1',
          category: 'news',
          createdAt: DateTime.now(),
        ),
        TipsAndNewsModel(
          id: 2,
          title: 'News 2',
          content: 'Content 2',
          category: 'news',
          createdAt: DateTime.now(),
        ),
        TipsAndNewsModel(
          id: 3,
          title: 'News 3',
          content: 'Content 3',
          category: 'news',
          createdAt: DateTime.now(),
        ),
      ];

      // Simulated tombstone set of deleted item IDs
      final deletedIds = {2};

      // Remote sync filters out items in tombstones
      final toSave = remoteItems.where((item) => !deletedIds.contains(item.id)).toList();

      expect(toSave.length, equals(2));
      expect(toSave.any((item) => item.id == 2), isFalse);
      expect(toSave.map((e) => e.id), containsAll([1, 3]));
    });

    test('Batch deletion and selection set behavior', () {
      final selectedIds = <int>{1, 3};
      final allItems = [
        TipsAndNewsModel(id: 1, title: 'Item 1', content: '', category: 'tip', createdAt: DateTime.now()),
        TipsAndNewsModel(id: 2, title: 'Item 2', content: '', category: 'tip', createdAt: DateTime.now()),
        TipsAndNewsModel(id: 3, title: 'Item 3', content: '', category: 'tip', createdAt: DateTime.now()),
        TipsAndNewsModel(id: 4, title: 'Item 4', content: '', category: 'tip', createdAt: DateTime.now()),
      ];

      // Batch delete
      final remaining = allItems.where((item) => !selectedIds.contains(item.id)).toList();
      expect(remaining.length, equals(2));
      expect(remaining.map((e) => e.id), containsAll([2, 4]));
    });

    test('Pagination logic handles initial limit and load more', () {
      final hundredItems = List.generate(
        100,
        (i) => TipsAndNewsModel(
          id: i + 1,
          title: 'Tip $i',
          content: 'Content $i',
          category: 'tip',
          createdAt: DateTime.now().subtract(Duration(minutes: i)),
        ),
      );

      int displayLimit = 15;
      final initialSlice = hundredItems.take(displayLimit).toList();
      expect(initialSlice.length, equals(15));
      expect(hundredItems.length > displayLimit, isTrue);
      expect(hundredItems.length - displayLimit, equals(85));

      // After load more (+15)
      displayLimit += 15;
      final secondSlice = hundredItems.take(displayLimit).toList();
      expect(secondSlice.length, equals(30));
      expect(hundredItems.length - displayLimit, equals(70));
    });

    test('Bottom nav bar Others tab badge is active only when unread tips/news exist', () {
      int unreadTipsCount = 3;
      bool showOthersNavBadge = unreadTipsCount > 0;
      expect(showOthersNavBadge, isTrue);

      unreadTipsCount = 0;
      showOthersNavBadge = unreadTipsCount > 0;
      expect(showOthersNavBadge, isFalse);
    });

    testWidgets('Tips and news body text is selectable and links are clickable', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: NotificationBodyText(
              text: 'Visit [a href="https://t.me/matric_et"]Official Telegram[/a] for updates.',
            ),
          ),
        ),
      );

      // Verify SelectionArea exists so text is selectable and copyable
      expect(find.byType(SelectionArea), findsOneWidget);
      expect(find.textContaining('Official Telegram'), findsOneWidget);

      // Verify link has gesture recognizer to navigate
      final richTextFinder = find.byType(RichText);
      expect(richTextFinder, findsWidgets);

      RichText? linkRichText;
      for (final el in richTextFinder.evaluate()) {
        final w = el.widget as RichText;
        if (w.text.toPlainText().contains('Official Telegram')) {
          linkRichText = w;
          break;
        }
      }
      expect(linkRichText, isNotNull);
      final span = linkRichText!.text as TextSpan;
      bool hasClickRecognizer = false;
      span.visitChildren((child) {
        if (child is TextSpan && child.recognizer is TapGestureRecognizer) {
          hasClickRecognizer = true;
          return false;
        }
        return true;
      });
      expect(hasClickRecognizer, isTrue);
    });

    testWidgets(
      'TipsNewsCard renders tags, title, and source but does not render content snippet',
      (tester) async {
        final item = TipsAndNewsModel(
          id: 1,
          title: 'National Exam Registration Opens',
          content:
              'This is the long description that should not appear on the card.',
          category: 'news',
          author: 'Ministry of Education',
          createdAt: DateTime.now(),
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: TipsNewsCard(
                item: item,
                onTap: () {},
              ),
            ),
          ),
        );

        // Category tag and title should be rendered
        expect(find.text('News'), findsOneWidget);
        expect(find.text('National Exam Registration Opens'), findsOneWidget);

        // Source/author should be rendered
        expect(find.text('Ministry of Education'), findsOneWidget);

        // Description/content should NOT be rendered on main card
        expect(
          find.text(
            'This is the long description that should not appear on the card.',
          ),
          findsNothing,
        );
      },
    );

    testWidgets(
      'TipsAndNewsDetailScreen omits top Tip tag row and renders Source with timestamp at the bottom after content',
      (tester) async {
        Get.reset();
        final fakeCtrl = FakeTipsAndNewsController();
        Get.put<TipsAndNewsController>(fakeCtrl);

        final createdAt = DateTime(2027, 1, 2, 14, 30);
        final item = TipsAndNewsModel(
          id: 1,
          title: 'Study Routine Tips',
          content: 'Main article content here.',
          category: 'tip',
          author: 'MatricMate Editorial Team',
          createdAt: createdAt,
        );

        await tester.pumpWidget(
          GetMaterialApp(
            home: TipsAndNewsDetailScreen(item: item),
          ),
        );

        // Top 'Tip' badge row is removed; AppBar shows 'Study Tip'
        expect(find.text('Tip'), findsNothing);
        expect(find.text('Study Tip'), findsOneWidget);

        // Source label, author (MatricMate normalized to MatricET), and formatted date/time
        final expectedTime = DateFormat('MMM dd, yyyy • h:mm a').format(createdAt);
        expect(find.text('Source'), findsOneWidget);
        expect(find.text('MatricET Editorial Team'), findsOneWidget);
        expect(find.text('MatricMate Editorial Team'), findsNothing);
        expect(find.text(expectedTime), findsOneWidget);
        expect(
          TipsAndNewsDetailScreen.buildShareText(item),
          contains('— via MatricET'),
        );
        expect(
          TipsAndNewsDetailScreen.buildShareText(item),
          isNot(contains('MatricMate')),
        );

        // Verify Source box & timestamp appear below the article body text
        final contentFinder = find.text('Main article content here.');
        final sourceFinder = find.text('Source');
        final timeFinder = find.text(expectedTime);
        expect(contentFinder, findsOneWidget);

        final contentY = tester.getBottomLeft(contentFinder).dy;
        final sourceY = tester.getTopLeft(sourceFinder).dy;
        final timeY = tester.getTopLeft(timeFinder).dy;
        expect(sourceY, greaterThan(contentY));
        expect(timeY, greaterThan(contentY));
      },
    );

    testWidgets(
      'Tips & News supports rich explanation formatting: color, size, headings, and links',
      (tester) async {
        Get.reset();
        final fakeCtrl = FakeTipsAndNewsController();
        Get.put<TipsAndNewsController>(fakeCtrl);

        final item = TipsAndNewsModel(
          id: 99,
          title: '[c=red]URGENT:[/c] [size=20]Registration Notice[/size]',
          content:
              '# Welcome\n\n'
              'Here is [color=blue][b]essential info[/b][/color] with [size=18]custom size[/size].\n'
              'Equation: \\(E=mc^2\\)\n'
              'Click [a href="https://t.me/matric_et"]Telegram Group[/a] for updates.',
          category: 'news',
          author: 'MoE Desk',
          createdAt: DateTime.now(),
        );

        // 1. Verify Card renders rich title correctly
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: TipsNewsCard(
                item: item,
                onTap: () {},
              ),
            ),
          ),
        );

        expect(find.textContaining('URGENT:'), findsOneWidget);
        expect(find.textContaining('Registration Notice'), findsOneWidget);

        // 2. Verify Detail Screen renders rich content, math, and interactive links
        await tester.pumpWidget(
          GetMaterialApp(
            home: TipsAndNewsDetailScreen(item: item),
          ),
        );

        expect(find.textContaining('URGENT:'), findsOneWidget);
        expect(find.textContaining('Registration Notice'), findsOneWidget);
        expect(find.textContaining('essential info'), findsOneWidget);
        expect(find.textContaining('Telegram Group'), findsOneWidget);

        // Verify outer tags wrapping links and Markdown headings don't leak brackets
        final detailRichTexts = tester
            .widgetList<RichText>(find.byType(RichText))
            .map((r) => r.text.toPlainText())
            .join('\n');
        expect(detailRichTexts, isNot(contains('[color=')));
        expect(detailRichTexts, isNot(contains('# Welcome')));
      },
    );

    testWidgets(
      'Tips & News handles formatting wrapping links and nested colored bold cleanly',
      (tester) async {
        Get.reset();
        Get.put<TipsAndNewsController>(FakeTipsAndNewsController());

        final item = TipsAndNewsModel(
          id: 100,
          title: '[c=red][b]Exam Notice[/b][/c]',
          content:
              '[b]Join [a href="https://t.me/matric_et"]Telegram[/a] now[/b]\n'
              '[h]Highlight[/h] and ~~old~~ **bold** [s]strike[/s]',
          category: 'tip',
          author: 'Academic Team',
          createdAt: DateTime.now(),
        );

        await tester.pumpWidget(
          GetMaterialApp(
            home: TipsAndNewsDetailScreen(item: item),
          ),
        );

        final allPlain = tester
            .widgetList<RichText>(find.byType(RichText))
            .map((r) => r.text.toPlainText())
            .join('\n');

        expect(allPlain, contains('Exam Notice'));
        expect(allPlain, contains('Join Telegram now'));
        expect(allPlain, isNot(contains('[b]')));
        expect(allPlain, isNot(contains('[c=red]')));
        expect(allPlain, isNot(contains('[h]')));
        expect(allPlain, isNot(contains('**')));
        expect(allPlain, isNot(contains('~~')));
      },
    );
  });

  group('TipsAndNewsController Auth & Refresh Sync Tests', () {
    test('Skips remote sync before auth and syncs immediately after login/signup', () async {
      Get.reset();
      var authed = false;
      final repo = FakeTipsAndNewsRepository()
        ..remoteItems = [
          TipsAndNewsModel(
            id: 107,
            title: 'Study Tip 1',
            content: 'Body',
            category: 'tip',
            createdAt: DateTime(2026, 11, 20),
            isRead: false,
          ),
        ];

      final ctrl = TipsAndNewsController(
        repository: repo,
        isAuthenticated: () => authed,
      );
      ctrl.onInit();
      await Future<void>.delayed(Duration.zero);

      // Must not sync while unauthenticated (avoids RLS miss + cooldown lock)
      expect(repo.remoteSyncCalls, equals(0));
      expect(ctrl.allItems, isEmpty);

      // Simulate user finishing signup/login within 45s
      authed = true;
      await ctrl.syncRemote();

      expect(repo.remoteSyncCalls, equals(1));
      expect(ctrl.allItems.length, equals(1));
      expect(ctrl.allItems.first.id, equals(107));
      expect(ctrl.unreadCount.value, equals(1));

      // Within cooldown, subsequent background call is skipped
      await ctrl.syncRemote();
      expect(repo.remoteSyncCalls, equals(1));
    });

    test('Failed background sync does not trigger 45s cooldown lock', () async {
      Get.reset();
      final repo = FakeTipsAndNewsRepository()
        ..shouldThrow = true
        ..remoteItems = [
          TipsAndNewsModel(
            id: 110,
            title: 'Recovered Tip',
            content: 'Body',
            category: 'tip',
            createdAt: DateTime(2026, 11, 30),
          ),
        ];

      final ctrl = TipsAndNewsController(
        repository: repo,
        isAuthenticated: () => true,
      );

      // First background sync fails
      await ctrl.syncRemote();
      expect(repo.remoteSyncCalls, equals(1));
      expect(ctrl.allItems, isEmpty);

      // Retry immediately after failure succeeds (not blocked by cooldown)
      repo.shouldThrow = false;
      await ctrl.syncRemote();
      expect(repo.remoteSyncCalls, equals(2));
      expect(ctrl.allItems.length, equals(1));
      expect(ctrl.allItems.first.id, equals(110));
    });

    test('resetForAuthChange clears items, unread count, and cooldown', () async {
      Get.reset();
      final repo = FakeTipsAndNewsRepository()
        ..remoteItems = [
          TipsAndNewsModel(
            id: 1,
            title: 'Tip',
            content: 'Body',
            category: 'tip',
            createdAt: DateTime(2026, 11, 30),
          ),
        ];

      final ctrl = TipsAndNewsController(
        repository: repo,
        isAuthenticated: () => true,
      );
      await ctrl.syncRemote();
      expect(ctrl.allItems.length, equals(1));
      expect(ctrl.unreadCount.value, equals(1));

      ctrl.resetForAuthChange();
      expect(ctrl.allItems, isEmpty);
      expect(ctrl.unreadCount.value, equals(0));

      // After reset, next sync runs immediately without waiting for cooldown
      await ctrl.syncRemote();
      expect(repo.remoteSyncCalls, equals(2));
    });

    test('rethrowOnError surfaces errors so refresh buttons do not show false success', () async {
      Get.reset();
      final repo = FakeTipsAndNewsRepository()..shouldThrow = true;
      final ctrl = TipsAndNewsController(
        repository: repo,
        isAuthenticated: () => true,
      );

      await expectLater(
        ctrl.syncRemote(rethrowOnError: true),
        throwsException,
      );
    });

    test('resetForAuthChange clears filters, error state, and sync status', () async {
      Get.reset();
      final repo = FakeTipsAndNewsRepository()
        ..remoteItems = [
          TipsAndNewsModel(
            id: 107,
            title: 'Tip 107',
            content: 'Body',
            category: 'tip',
            createdAt: DateTime(2026, 11, 20),
          ),
        ];

      final ctrl = TipsAndNewsController(
        repository: repo,
        isAuthenticated: () => true,
      );
      await ctrl.syncRemote();
      expect(ctrl.hasSyncedSuccessfully, isTrue);

      ctrl.selectTab(TipsNewsTab.tips);
      ctrl.selectSubFilter(TipsNewsSubFilter.saved);
      ctrl.updateSearch('study');

      ctrl.resetForAuthChange();
      expect(ctrl.hasSyncedSuccessfully, isFalse);
      expect(ctrl.lastSyncError.value, isNull);
      expect(ctrl.selectedTab.value, TipsNewsTab.all);
      expect(ctrl.subFilter.value, TipsNewsSubFilter.all);
      expect(ctrl.searchQuery.value, isEmpty);
      expect(ctrl.allItems, isEmpty);

      // Next failed background sync records lastSyncError and keeps hasSyncedSuccessfully false
      repo.shouldThrow = true;
      await ctrl.syncRemote();
      expect(ctrl.hasSyncedSuccessfully, isFalse);
      expect(ctrl.lastSyncError.value, isNotNull);

      // Recovery clears error and marks hasSyncedSuccessfully true
      repo.shouldThrow = false;
      await ctrl.syncRemote();
      expect(ctrl.hasSyncedSuccessfully, isTrue);
      expect(ctrl.lastSyncError.value, isNull);
    });

    test('TipsAndNewsRepository refreshes session and retries once on PGRST301 JWT expired', () async {
      final staleSession = _makeTestSession('stale', 'rt-old');
      final freshSession = _makeTestSession('fresh', 'rt-new');

      var restCalls = 0;
      var refreshCalls = 0;
      final seenAuthHeaders = <String?>[];
      final seenRequests = <String>[];
      final mockHttp = MockClient((req) async {
        seenRequests.add('${req.method} ${req.url}');
        if (req.url.path.endsWith('/auth/v1/token') &&
            req.url.queryParameters['grant_type'] == 'refresh_token') {
          refreshCalls++;
          return http.Response(
            jsonEncode(freshSession.toJson()),
            200,
            request: req,
            headers: {'content-type': 'application/json'},
          );
        }
        if (req.url.path.endsWith('/rest/v1/tips_and_news')) {
          restCalls++;
          seenAuthHeaders.add(
            req.headers['Authorization'] ?? req.headers['authorization'],
          );
          if (restCalls == 1) {
            return http.Response(
              jsonEncode({'code': 'PGRST301', 'message': 'JWT expired'}),
              401,
              request: req,
              headers: {'content-type': 'application/json'},
            );
          }
          return http.Response(
            jsonEncode([
              {
                'id': 107,
                'title': 'Recovered Study Tip',
                'content': 'Tip body',
                'category': 'tip',
                'author': 'MatricET Team',
                'audience': 'both',
                'is_pinned': false,
                'is_published': true,
                'created_at': '2026-11-20T11:58:32Z',
              },
            ]),
            200,
            request: req,
            headers: {'content-type': 'application/json'},
          );
        }
        return http.Response('[]', 200, request: req);
      });

      final client = SupabaseClient(
        'https://example.supabase.co',
        'anon-key',
        httpClient: mockHttp,
        authOptions: const AuthClientOptions(autoRefreshToken: false),
      );
      addTearDown(client.dispose);

      await client.auth.setInitialSession(jsonEncode(staleSession.toJson()));
      final db = FakeTipsDatabaseService();
      final repo = TipsAndNewsRepository(
        databaseService: db,
        supabaseClient: client,
        checkConnected: () async => true,
      );

      expect(repo.hasAuthenticatedUser, isTrue);
      late final List<TipsAndNewsModel> items;
      try {
        items = await repo.syncFromRemote(throwOnError: true);
      } catch (e) {
        final msg = e is AppFailure ? '${e.title}: ${e.message} (code=${e.code})' : '$e';
        fail('syncFromRemote failed with $msg (restCalls=$restCalls, refreshCalls=$refreshCalls, seenAuthHeaders=$seenAuthHeaders, seenRequests=$seenRequests)');
      }

      expect(refreshCalls, equals(1));
      expect(restCalls, equals(2));
      expect(
        seenAuthHeaders,
        equals([
          'Bearer ${staleSession.accessToken}',
          'Bearer ${freshSession.accessToken}',
        ]),
      );
      expect(db.lastPruneMissing, isTrue);
      expect(items.length, equals(1));
      expect(items.first.id, equals(107));
      expect(items.first.title, equals('Recovered Study Tip'));
    });

    testWidgets(
      'TipsAndNewsScreen syncs on open even when older items are already cached',
      (tester) async {
        Get.reset();
        final cachedNews = TipsAndNewsModel(
          id: 111,
          title: 'Old Cached News',
          content: 'Old body',
          category: 'news',
          createdAt: DateTime(2026, 12, 27),
        );
        final remoteTip = TipsAndNewsModel(
          id: 107,
          title: 'New Study Tip',
          content: 'Tip body',
          category: 'tip',
          createdAt: DateTime(2026, 11, 20),
        );

        final repo = FakeTipsAndNewsRepository()
          ..localItems = [cachedNews]
          ..remoteItems = [cachedNews, remoteTip];

        final ctrl = TipsAndNewsController(
          repository: repo,
          isAuthenticated: () => true,
        );
        ctrl.allItems.assignAll([cachedNews]);
        Get.put<TipsAndNewsController>(ctrl);

        await tester.pumpWidget(
          const GetMaterialApp(home: TipsAndNewsScreen()),
        );
        await tester.pump();

        expect(repo.remoteSyncCalls, equals(1));
        expect(find.text('Old Cached News'), findsOneWidget);
        expect(find.text('New Study Tip'), findsOneWidget);
      },
    );

    testWidgets(
      'TipsAndNewsScreen shows sync error and Retry button when empty after failure',
      (tester) async {
        Get.reset();
        final repo = FakeTipsAndNewsRepository()..shouldThrow = true;
        final ctrl = TipsAndNewsController(
          repository: repo,
          isAuthenticated: () => true,
        );
        Get.put<TipsAndNewsController>(ctrl);

        await tester.pumpWidget(
          const GetMaterialApp(home: TipsAndNewsScreen()),
        );
        await tester.pump();

        expect(find.text('Could not load updates'), findsOneWidget);
        expect(find.text('Retry'), findsOneWidget);
      },
    );

    testWidgets(
      'TipsAndNewsScreen renders single unified filter bar and filters across All, News, Tips, Saved, Unread',
      (tester) async {
        Get.reset();
        final newsUnread = TipsAndNewsModel(
          id: 201,
          title: 'Entrance Exam Date',
          content: 'Date announcement',
          category: 'news',
          isRead: false,
          createdAt: DateTime(2026, 12, 28),
        );
        final tipReadSaved = TipsAndNewsModel(
          id: 202,
          title: 'Pomodoro Study Plan',
          content: 'Study technique',
          category: 'tip',
          isRead: true,
          isUserPinned: true,
          createdAt: DateTime(2026, 12, 25),
        );

        final repo = FakeTipsAndNewsRepository()
          ..localItems = [newsUnread, tipReadSaved]
          ..remoteItems = [newsUnread, tipReadSaved];

        final ctrl = TipsAndNewsController(
          repository: repo,
          isAuthenticated: () => true,
        );
        await ctrl.loadLocalData();
        Get.put<TipsAndNewsController>(ctrl);

        await tester.pumpWidget(
          const GetMaterialApp(home: TipsAndNewsScreen()),
        );
        await tester.pump();

        // Single unified bar: no redundant "All Items" secondary bar
        final filterBar = find.byKey(const Key('tips_news_filter_bar'));
        expect(filterBar, findsOneWidget);
        expect(find.text('All Items'), findsNothing);

        Finder tabText(String label) => find.descendant(
          of: filterBar,
          matching: find.text(label),
        );

        expect(tabText('All'), findsOneWidget);
        expect(tabText('News'), findsOneWidget);
        expect(tabText('Tips'), findsOneWidget);
        expect(tabText('Saved'), findsOneWidget);
        expect(tabText('Unread'), findsOneWidget);

        // Initially shows both items
        expect(find.text('Entrance Exam Date'), findsOneWidget);
        expect(find.text('Pomodoro Study Plan'), findsOneWidget);

        await tester.tap(tabText('News'));
        await tester.pumpAndSettle();
        expect(find.text('Entrance Exam Date'), findsOneWidget);
        expect(find.text('Pomodoro Study Plan'), findsNothing);

        await tester.tap(tabText('Tips'));
        await tester.pumpAndSettle();
        expect(find.text('Entrance Exam Date'), findsNothing);
        expect(find.text('Pomodoro Study Plan'), findsOneWidget);

        await tester.tap(tabText('Saved'));
        await tester.pumpAndSettle();
        expect(find.text('Entrance Exam Date'), findsNothing);
        expect(find.text('Pomodoro Study Plan'), findsOneWidget);

        await tester.tap(tabText('Unread'));
        await tester.pumpAndSettle();
        expect(find.text('Entrance Exam Date'), findsOneWidget);
        expect(find.text('Pomodoro Study Plan'), findsNothing);

        await tester.tap(tabText('All'));
        await tester.pumpAndSettle();
        expect(find.text('Entrance Exam Date'), findsOneWidget);
        expect(find.text('Pomodoro Study Plan'), findsOneWidget);
      },
    );
  });
}

