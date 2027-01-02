import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:matricmate/features/notifications/services/notification_link_parser.dart';
import 'package:matricmate/routes/app_routes.dart';

void main() {
  group('NotificationLinkParser', () {
    // ── 1. Basic [a]url[/a] tags ──────────────────────────────────────────

    test('parses [a]https://t.me/matric_et[/a]', () {
      const text = 'Join us: [a]https://t.me/matric_et[/a]';
      final segments = NotificationLinkParser.parseSegments(text);

      expect(segments.length, 2);
      expect(segments[0].isLink, isFalse);
      expect(segments[0].text, 'Join us: ');

      expect(segments[1].isLink, isTrue);
      expect(segments[1].text, 'https://t.me/matric_et');
      expect(segments[1].link?.url, 'https://t.me/matric_et');
      expect(segments[1].link?.isTelegram, isTrue);
    });

    test('parses [a] https://t.me/matric_et [/a] with surrounding spaces', () {
      const text = 'Check [a] https://t.me/matric_et [/a] now!';
      final segments = NotificationLinkParser.parseSegments(text);

      expect(segments.length, 3);
      expect(segments[1].isLink, isTrue);
      expect(segments[1].text, 'https://t.me/matric_et');
      expect(segments[1].link?.url, 'https://t.me/matric_et');
      expect(segments[1].link?.isTelegram, isTrue);
      expect(segments[2].text, ' now!');
    });

    test('is case-insensitive for [A]...[/A]', () {
      const text = 'Check [A]https://t.me/matric_et[/A]';
      final segments = NotificationLinkParser.parseSegments(text);

      expect(segments.length, 2);
      expect(segments[1].isLink, isTrue);
      expect(segments[1].text, 'https://t.me/matric_et');
      expect(segments[1].link?.url, 'https://t.me/matric_et');
    });

    // ── 2. Tag attributes: href, url, = ────────────────────────────────────

    test('parses [a href="https://example.com"]Click Here[/a]', () {
      const text = 'Please [a href="https://example.com"]Click Here[/a] to see.';
      final segments = NotificationLinkParser.parseSegments(text);

      expect(segments.length, 3);
      expect(segments[1].isLink, isTrue);
      expect(segments[1].text, 'Click Here');
      expect(segments[1].link?.url, 'https://example.com');
      expect(segments[1].link?.isTelegram, isFalse);
      expect(segments[1].link?.actionButtonLabel, 'Click Here');
    });

    test('parses [a=https://t.me/channel]Telegram Channel[/a]', () {
      const text = '[a=https://t.me/channel]Telegram Channel[/a]';
      final segments = NotificationLinkParser.parseSegments(text);

      expect(segments.length, 1);
      expect(segments[0].isLink, isTrue);
      expect(segments[0].text, 'Telegram Channel');
      expect(segments[0].link?.url, 'https://t.me/channel');
      expect(segments[0].link?.isTelegram, isTrue);
    });

    test('parses [a url="https://matricmate.com"]Website[/a]', () {
      const text = '[a url="https://matricmate.com"]Website[/a]';
      final segments = NotificationLinkParser.parseSegments(text);

      expect(segments.length, 1);
      expect(segments[0].isLink, isTrue);
      expect(segments[0].text, 'Website');
      expect(segments[0].link?.url, 'https://matricmate.com');
    });

    // ── 3. Piped and Parentheses syntax ────────────────────────────────────

    test('parses [a]Join Telegram|https://t.me/matric_et[/a]', () {
      const text = 'News: [a]Join Telegram|https://t.me/matric_et[/a]';
      final segments = NotificationLinkParser.parseSegments(text);

      expect(segments.length, 2);
      expect(segments[1].isLink, isTrue);
      expect(segments[1].text, 'Join Telegram');
      expect(segments[1].link?.url, 'https://t.me/matric_et');
      expect(segments[1].link?.isTelegram, isTrue);
    });

    test('parses [a]https://t.me/matric_et|Join Telegram[/a] (inverted pipe)', () {
      const text = '[a]https://t.me/matric_et|Join Telegram[/a]';
      final segments = NotificationLinkParser.parseSegments(text);

      expect(segments.length, 1);
      expect(segments[0].isLink, isTrue);
      expect(segments[0].text, 'Join Telegram');
      expect(segments[0].link?.url, 'https://t.me/matric_et');
    });

    test('parses [a]Join Telegram (https://t.me/matric_et)[/a]', () {
      const text = '[a]Join Telegram (https://t.me/matric_et)[/a]';
      final segments = NotificationLinkParser.parseSegments(text);

      expect(segments.length, 1);
      expect(segments[0].isLink, isTrue);
      expect(segments[0].text, 'Join Telegram');
      expect(segments[0].link?.url, 'https://t.me/matric_et');
    });

    // ── 4. Fallback to notification payload ────────────────────────────────

    test('uses payload url when [a] contains only label', () {
      const text = 'Update available! [a]Download Now[/a]';
      final payload = {'url': 'https://matricmate.com/app'};
      final segments = NotificationLinkParser.parseSegments(
        text,
        payload: payload,
      );

      expect(segments.length, 2);
      expect(segments[1].isLink, isTrue);
      expect(segments[1].text, 'Download Now');
      expect(segments[1].link?.url, 'https://matricmate.com/app');
    });

    // ── 5. HTML and Markdown links ─────────────────────────────────────────

    test('parses HTML <a href="https://t.me/matric_et">Telegram</a>', () {
      const text = 'Check <a href="https://t.me/matric_et">Telegram</a>';
      final segments = NotificationLinkParser.parseSegments(text);

      expect(segments.length, 2);
      expect(segments[1].isLink, isTrue);
      expect(segments[1].text, 'Telegram');
      expect(segments[1].link?.url, 'https://t.me/matric_et');
    });

    test('parses Markdown [Telegram](https://t.me/matric_et)', () {
      const text = 'Check [Telegram](https://t.me/matric_et)';
      final segments = NotificationLinkParser.parseSegments(text);

      expect(segments.length, 2);
      expect(segments[1].isLink, isTrue);
      expect(segments[1].text, 'Telegram');
      expect(segments[1].link?.url, 'https://t.me/matric_et');
    });

    // ── 6. Standalone raw URLs in text ─────────────────────────────────────

    test('auto-links standalone raw URLs', () {
      const text = 'Visit https://matricmate.com for more info.';
      final segments = NotificationLinkParser.parseSegments(text);

      expect(segments.length, 3);
      expect(segments[0].text, 'Visit ');
      expect(segments[1].isLink, isTrue);
      expect(segments[1].text, 'https://matricmate.com');
      expect(segments[2].text, ' for more info.');
    });

    // ── 7. Mixed formatting: [b], [i], [u] with links ─────────────────────

    test('preserves bold, italic, and underline in surrounding text', () {
      const text = '[b]Important:[/b] Join [a]https://t.me/matric_et[/a] today!';
      final segments = NotificationLinkParser.parseSegments(text);

      expect(segments.length, 4);
      expect(segments[0].text, 'Important:');
      expect(segments[0].isBold, isTrue);

      expect(segments[1].text, ' Join ');
      expect(segments[1].isBold, isFalse);

      expect(segments[2].isLink, isTrue);
      expect(segments[2].text, 'https://t.me/matric_et');

      expect(segments[3].text, ' today!');
    });

    // ── 8. stripTags with question and explanation formatting ──────────────

    test('stripTags cleanly strips BBCode, HTML, math, and table tags', () {
      const text =
          r'[b]Q1:[/b] Solve $\Delta > 0$ with [table][row][cell]A[/cell][/row][/table] [a]https://t.me/matric_et[/a]!';
      final clean = NotificationLinkParser.stripTags(text);
      expect(clean, r'Q1: Solve \Delta > 0 with A https://t.me/matric_et!');
    });

    test('stripTags cleanly strips markdown, spaced tags, and HTML breaks', () {
      const text =
          '# Update<br>[ b ]Bold[/ b ] **markdown** ~~old~~ [ color = red ]Notice[/ color ]';
      final clean = NotificationLinkParser.stripTags(text);
      expect(clean, 'Update Bold markdown old Notice');
    });

    // ── 9. extractPrimaryLink and extractAllLinks ──────────────────────────

    test('extractPrimaryLink finds first link in text', () {
      const text = 'Updates on [a]https://t.me/matric_et[/a]!';
      final link = NotificationLinkParser.extractPrimaryLink(text);
      expect(link, isNotNull);
      expect(link?.url, 'https://t.me/matric_et');
      expect(link?.isTelegram, isTrue);
      expect(link?.actionButtonLabel, 'Join Telegram');
    });

    test('extractAllLinks finds all distinct links and deduplicates', () {
      const text =
          'Join [a]https://t.me/channel1[/a] and [a href="https://example.com"]Website[/a] or [a]https://t.me/channel1[/a]';
      final links = NotificationLinkParser.extractAllLinks(text);
      expect(links.length, 2);
      expect(links[0].url, 'https://t.me/channel1');
      expect(links[0].isTelegram, isTrue);
      expect(links[1].url, 'https://example.com');
      expect(links[1].text, 'Website');
    });

    test('extractAllLinks includes payload url if not already in text', () {
      const text = 'Check [a]https://t.me/channel[/a]';
      final payload = {'url': 'https://matricmate.com'};
      final links = NotificationLinkParser.extractAllLinks(text, payload: payload);
      expect(links.length, 2);
      expect(links[0].url, 'https://t.me/channel');
      expect(links[1].url, 'https://matricmate.com');
    });

    test('actionButtonLabel auto-detects Play Store link as Update App', () {
      const text =
          'New features available: [a]https://play.google.com/store/apps/details?id=com.abopia.matricmate[/a]';
      final link = NotificationLinkParser.extractPrimaryLink(text);
      expect(link, isNotNull);
      expect(link?.isPlayStore, isTrue);
      expect(link?.actionButtonLabel, 'Update App');
    });

    test('actionButtonLabel auto-detects support link as Contact Us', () {
      const text = 'Need help? [a]https://t.me/matric_support[/a]';
      final link = NotificationLinkParser.extractPrimaryLink(text);
      expect(link, isNotNull);
      expect(link?.isContactOrSupport, isTrue);
      expect(link?.actionButtonLabel, 'Contact Us');
    });

    test('actionButtonLabel respects custom label in [a] tag and payload', () {
      const text = '[a href="https://t.me/matric_et"]Join Channel[/a]';
      final link = NotificationLinkParser.extractPrimaryLink(text);
      expect(link?.actionButtonLabel, 'Join Channel');

      final payloadLink = NotificationLinkParser.extractPrimaryLink(
        'Check out our bot',
        payload: {
          'url': 'https://t.me/my_bot',
          'button_text': 'Start Bot',
        },
      );
      expect(payloadLink?.actionButtonLabel, 'Start Bot');
    });

    test('parses Activate Premium links and route aliases cleanly', () {
      const bbcode =
          'Unlock all exams: [a href="/premium"]Activate Premium[/a]';
      final link = NotificationLinkParser.extractPrimaryLink(bbcode);
      expect(link, isNotNull);
      expect(link?.url, '/premium');
      expect(link?.isPremiumUpgrade, isTrue);
      expect(link?.actionButtonLabel, 'Activate Premium');

      final bare = NotificationLinkParser.extractPrimaryLink('[a]/premium[/a]');
      expect(bare?.isPremiumUpgrade, isTrue);
      expect(bare?.actionButtonLabel, 'Activate Premium');

      final pricing = NotificationLinkParser.extractPrimaryLink(
        '[a href="pricing"][/a]',
      );
      expect(pricing?.isPremiumUpgrade, isTrue);
      expect(pricing?.actionButtonLabel, 'Activate Premium');

      final custom = NotificationLinkParser.extractPrimaryLink(
        '[a href="matricet://premium"]Buy Now[/a]',
      );
      expect(custom?.isPremiumUpgrade, isTrue);
      expect(custom?.actionButtonLabel, 'Buy Now');
    });

    testWidgets('launchLink navigates to Buy Premium screen on /premium link',
        (tester) async {
      Get.reset();
      addTearDown(Get.reset);

      await tester.pumpWidget(
        GetMaterialApp(
          initialRoute: '/',
          getPages: [
            GetPage(
              name: '/',
              page: () => const Scaffold(body: Text('Notification Panel')),
            ),
            GetPage(
              name: Routes.premium,
              page: () => const Scaffold(body: Text('Buy Premium Screen')),
            ),
          ],
        ),
      );
      await tester.pumpAndSettle();

      await NotificationLinkParser.launchLink('/premium');
      await tester.pumpAndSettle();

      expect(find.text('Buy Premium Screen'), findsOneWidget);
    });

    test('parses challenge: links and extracts challengeId cleanly', () {
      const bbcode =
          'Compete now: [a href="challenge:c3755407-2323-4bdf-b51e-34055034e654"]Open Challenge[/a]';
      final link = NotificationLinkParser.extractPrimaryLink(bbcode);
      expect(link, isNotNull);
      expect(link?.url, 'challenge:c3755407-2323-4bdf-b51e-34055034e654');
      expect(link?.isChallenge, isTrue);
      expect(link?.challengeId, 'c3755407-2323-4bdf-b51e-34055034e654');
      expect(link?.actionButtonLabel, 'Open Challenge');

      final bare = NotificationLinkParser.extractPrimaryLink(
        '[a]challenge:472cc662-d47a-4a09-811d-b64e22f48edc[/a]',
      );
      expect(bare?.isChallenge, isTrue);
      expect(bare?.challengeId, '472cc662-d47a-4a09-811d-b64e22f48edc');
      expect(bare?.actionButtonLabel, 'Open Challenge');

      final piped = NotificationLinkParser.extractPrimaryLink(
        '[a]Join Challenge|challenge:c3755407-2323-4bdf-b51e-34055034e654[/a]',
      );
      expect(piped?.isChallenge, isTrue);
      expect(piped?.challengeId, 'c3755407-2323-4bdf-b51e-34055034e654');
      expect(piped?.actionButtonLabel, 'Join Challenge');

      final markdown = NotificationLinkParser.extractPrimaryLink(
        'Tap [Open Challenge](challenge:c3755407-2323-4bdf-b51e-34055034e654)',
      );
      expect(markdown?.isChallenge, isTrue);
      expect(markdown?.challengeId, 'c3755407-2323-4bdf-b51e-34055034e654');
      expect(markdown?.actionButtonLabel, 'Open Challenge');

      final deepLink = NotificationLinkParser.extractPrimaryLink(
        '[a href="matricet://challenge/abc_123"]Enter Round[/a]',
      );
      expect(deepLink?.isChallenge, isTrue);
      expect(deepLink?.challengeId, 'abc_123');
      expect(deepLink?.actionButtonLabel, 'Enter Round');

      final genericTab = NotificationLinkParser.extractPrimaryLink(
        '[a href="/challenge-home"][/a]',
      );
      expect(genericTab?.isChallenge, isTrue);
      expect(genericTab?.challengeId, isNull);
      expect(genericTab?.actionButtonLabel, 'Open Challenge');
    });

    testWidgets(
        'launchLink routes challenge:<id> to ChallengeDetailScreen and /challenge-home to navigationMenu',
        (tester) async {
      Get.reset();
      addTearDown(Get.reset);

      String? openedChallengeId;
      await tester.pumpWidget(
        GetMaterialApp(
          initialRoute: '/',
          getPages: [
            GetPage(
              name: '/',
              page: () => const Scaffold(body: Text('Notification Detail')),
            ),
            GetPage(
              name: Routes.challengeDetail,
              page: () {
                final args = Get.arguments as Map<String, dynamic>? ?? {};
                openedChallengeId = args['challenge_id']?.toString();
                return Scaffold(
                  body: Text('Challenge Detail: $openedChallengeId'),
                );
              },
            ),
            GetPage(
              name: Routes.navigationMenu,
              page: () => const Scaffold(body: Text('Main Navigation')),
            ),
          ],
        ),
      );
      await tester.pumpAndSettle();

      await NotificationLinkParser.launchLink(
        'challenge:c3755407-2323-4bdf-b51e-34055034e654',
      );
      await tester.pumpAndSettle();

      expect(
        find.text('Challenge Detail: c3755407-2323-4bdf-b51e-34055034e654'),
        findsOneWidget,
      );

      await NotificationLinkParser.launchLink('/challenge-home');
      await tester.pumpAndSettle();

      expect(find.text('Main Navigation'), findsOneWidget);
    });

    test('parses Activate Now button payloads and activate aliases cleanly', () {
      final fromPayload = NotificationLinkParser.extractPrimaryLink(
        'Unlock all subjects today!',
        payload: {
          'url': '/premium',
          'button_text': 'Activate Now',
          'action': 'activate_premium',
        },
      );
      expect(fromPayload, isNotNull);
      expect(fromPayload?.isPremiumUpgrade, isTrue);
      expect(fromPayload?.url, '/premium');
      expect(fromPayload?.actionButtonLabel, 'Activate Now');

      final activateRoute = NotificationLinkParser.extractPrimaryLink(
        '[a href="/activate-now"][/a]',
      );
      expect(activateRoute?.isPremiumUpgrade, isTrue);
      expect(activateRoute?.actionButtonLabel, 'Activate Now');

      final activateTag = NotificationLinkParser.extractPrimaryLink(
        '[a href="/premium"]Activate Now[/a]',
      );
      expect(activateTag?.isPremiumUpgrade, isTrue);
      expect(activateTag?.actionButtonLabel, 'Activate Now');
    });

    testWidgets('launchLink navigates to Buy Premium screen on /activate-now',
        (tester) async {
      Get.reset();
      addTearDown(Get.reset);

      await tester.pumpWidget(
        GetMaterialApp(
          initialRoute: '/',
          getPages: [
            GetPage(
              name: '/',
              page: () => const Scaffold(body: Text('Notification Detail')),
            ),
            GetPage(
              name: Routes.premium,
              page: () => const Scaffold(body: Text('Activate Premium Screen')),
            ),
          ],
        ),
      );
      await tester.pumpAndSettle();

      await NotificationLinkParser.launchLink('/activate-now');
      await tester.pumpAndSettle();

      expect(find.text('Activate Premium Screen'), findsOneWidget);
    });

    test('parses Go to Pilot tags, deep links, and combined payloads cleanly', () {
      final routeLink = NotificationLinkParser.extractPrimaryLink(
        '[a href="/pilot-exam"][/a]',
      );
      expect(routeLink?.isPilotExam, isTrue);
      expect(routeLink?.pilotExamId, isNull);
      expect(routeLink?.actionButtonLabel, 'Go to Pilot');

      final specificExam = NotificationLinkParser.extractPrimaryLink(
        '[a href="pilot:6"]Open 2017 Pilot[/a]',
      );
      expect(specificExam?.isPilotExam, isTrue);
      expect(specificExam?.pilotExamId, '6');
      expect(specificExam?.actionButtonLabel, 'Open 2017 Pilot');

      final deepLink = NotificationLinkParser.extractPrimaryLink(
        'Ready? [Go to Pilot](matricet://pilot/12)',
      );
      expect(deepLink?.isPilotExam, isTrue);
      expect(deepLink?.pilotExamId, '12');
      expect(deepLink?.actionButtonLabel, 'Go to Pilot');

      // Body already contains pilot link + payload includes pilot_exam_id + Activate Now -> no duplicate Pilot button
      final combined = NotificationLinkParser.extractAllLinks(
        'Try [a href="matricet://pilot/6"]Go to Pilot[/a]',
        payload: {
          'pilot_exam_id': '6',
          'pilot_url': 'pilot:6',
          'pilot_button_text': 'Go to Pilot',
          'action_pilot': 'open_pilot',
          'url': '/premium',
          'button_text': 'Activate Now',
          'action': 'activate_premium',
        },
      );
      expect(combined.length, 2);
      expect(combined[0].isPilotExam, isTrue);
      expect(combined[1].isPremiumUpgrade, isTrue);
      expect(combined[1].actionButtonLabel, 'Activate Now');
    });

    testWidgets('launchLink navigates to Pilot Exams screen on /pilot-exam',
        (tester) async {
      Get.reset();
      addTearDown(Get.reset);

      await tester.pumpWidget(
        GetMaterialApp(
          initialRoute: '/',
          getPages: [
            GetPage(
              name: '/',
              page: () => const Scaffold(body: Text('Notification Detail')),
            ),
            GetPage(
              name: Routes.pilotExam,
              page: () => const Scaffold(body: Text('Pilot Exams Screen')),
            ),
          ],
        ),
      );
      await tester.pumpAndSettle();

      await NotificationLinkParser.launchLink('/pilot-exam');
      await tester.pumpAndSettle();

      expect(find.text('Pilot Exams Screen'), findsOneWidget);
    });
  });
}


