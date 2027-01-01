import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matricmate/features/notifications/screens/widgets/notification_body_text.dart';

void main() {
  group('NotificationBodyText Widget', () {
    testWidgets('renders plain text and link text properly', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: NotificationBodyText(
              text: 'Hello, please visit [a]https://t.me/matric_et[/a] today!',
            ),
          ),
        ),
      );

      expect(find.byType(NotificationBodyText), findsOneWidget);
      expect(find.byType(RichText), findsWidgets);
    });

    testWidgets('tapping link calls onLinkTap callback with target url',
        (tester) async {
      String? tappedUrl;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: NotificationBodyText(
              text: 'Check [a href="https://t.me/matric_et"]Telegram[/a] now.',
              onLinkTap: (url) {
                tappedUrl = url;
              },
            ),
          ),
        ),
      );

      final richTextFinder = find.byType(RichText);
      expect(richTextFinder, findsWidgets);

      // Find the RichText that contains our link TextSpan
      RichText? targetRichText;
      for (final element in richTextFinder.evaluate()) {
        final widget = element.widget as RichText;
        if (widget.text.toPlainText().contains('Telegram')) {
          targetRichText = widget;
          break;
        }
      }
      expect(targetRichText, isNotNull);

      // Verify the TextSpan has a TapGestureRecognizer and invoke it
      final span = targetRichText!.text as TextSpan;
      TapGestureRecognizer? recognizer;
      span.visitChildren((child) {
        if (child is TextSpan && child.text == 'Telegram') {
          recognizer = child.recognizer as TapGestureRecognizer?;
          return false;
        }
        return true;
      });

      expect(recognizer, isNotNull);
      recognizer?.onTap?.call();

      expect(tappedUrl, 'https://t.me/matric_et');
    });

    testWidgets('renders multiple links and triggers independent taps',
        (tester) async {
      final tapped = <String>[];

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: NotificationBodyText(
              text:
                  'Join [a]https://t.me/channel1[/a] and [a href="https://example.com"]Website[/a]',
              onLinkTap: (url) {
                tapped.add(url);
              },
            ),
          ),
        ),
      );

      final richTextFinder = find.byType(RichText);
      expect(richTextFinder, findsWidgets);

      // Collect all TapGestureRecognizers from the RichTexts
      final recognizers = <String, TapGestureRecognizer>{};
      for (final element in richTextFinder.evaluate()) {
        final widget = element.widget as RichText;
        if (widget.text is TextSpan) {
          (widget.text as TextSpan).visitChildren((child) {
            if (child is TextSpan && child.recognizer is TapGestureRecognizer) {
              final text = child.text ?? '';
              recognizers[text] = child.recognizer as TapGestureRecognizer;
            }
            return true;
          });
        }
      }

      expect(recognizers.containsKey('https://t.me/channel1'), isTrue);
      recognizers['https://t.me/channel1']?.onTap?.call();

      expect(recognizers.containsKey('Website'), isTrue);
      recognizers['Website']?.onTap?.call();

      expect(tapped, ['https://t.me/channel1', 'https://example.com']);
    });

    testWidgets(
        'renders question and explanation formatting (math, tables, bold)',
        (tester) async {
      const text = '''
[b]Question 1:[/b] What is the solution to \$x^2 = 4\$?
[table]
[row][cell]Option[/cell][cell]Value[/cell][/row]
[row][cell]A[/cell][cell]2[/cell][/row]
[/table]
Check [a]https://t.me/matric_et[/a] for full explanation!
''';

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: NotificationBodyText(text: text),
          ),
        ),
      );

      expect(find.byType(NotificationBodyText), findsOneWidget);
      expect(find.textContaining('Question 1:'), findsWidgets);
    });

    testWidgets(
        'renders explanation formatting with colors, sizes, and headings',
        (tester) async {
      const text = '''
[h1]Exam Tips[/h1]
[c=red]Important:[/c] [color=blue][b]Read carefully[/b][/color]
[size=20]Large Heading[/size]
[bg=yellow]Highlighted note[/bg]
\\(x = \\frac{-b \\pm \\sqrt{b^2-4ac}}{2a}\\)
''';

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: NotificationBodyText(text: text),
          ),
        ),
      );

      expect(find.byType(NotificationBodyText), findsOneWidget);
      expect(find.textContaining('Exam Tips'), findsWidgets);
      expect(find.textContaining('Important:'), findsWidgets);
      expect(find.textContaining('Read carefully'), findsWidgets);
      expect(find.textContaining('Large Heading'), findsWidgets);
    });

    testWidgets(
        'preserves formatting tags wrapping links and nested colored bold text',
        (tester) async {
      final tapped = <String>[];
      const text =
          '[c=red][b]Alert:[/b] [a href="challenge:c-99"]Open Challenge[/a][/c]\n'
          '[ color = blue ]Read [a href="https://t.me/matric_et"][b]Telegram[/b][/a] now[/ color ]';

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: NotificationBodyText(
              text: text,
              onLinkTap: tapped.add,
            ),
          ),
        ),
      );

      final rich = tester.widget<RichText>(find.byType(RichText).last);
      final plain = rich.text.toPlainText();

      // Raw tag brackets must not appear literally
      expect(plain, isNot(contains('[c=')));
      expect(plain, isNot(contains('[/c]')));
      expect(plain, isNot(contains('[ color')));
      expect(plain, isNot(contains('[b]')));

      // Nested [b] inside [c=red] must preserve red color
      Color? alertColor;
      Color? blueColor;
      final leafRecognizers = <String, TapGestureRecognizer>{};
      (rich.text as TextSpan).visitChildren((child) {
        if (child is TextSpan) {
          if (child.text == 'Alert:') {
            alertColor = child.style?.color;
          }
          if (child.text != null && child.text!.contains('Read ')) {
            blueColor = child.style?.color;
          }
          if (child.recognizer is TapGestureRecognizer && child.text != null) {
            leafRecognizers[child.text!] =
                child.recognizer! as TapGestureRecognizer;
          }
        }
        return true;
      });

      expect(alertColor, equals(const Color(0xFFEF4444)));
      expect(blueColor, equals(const Color(0xFF3B82F6)));
      expect(leafRecognizers.containsKey('Open Challenge'), isTrue);
      expect(leafRecognizers.containsKey('Telegram'), isTrue);

      leafRecognizers['Open Challenge']!.onTap?.call();
      leafRecognizers['Telegram']!.onTap?.call();
      expect(tapped, equals(['challenge:c-99', 'https://t.me/matric_et']));
    });
  });
}

