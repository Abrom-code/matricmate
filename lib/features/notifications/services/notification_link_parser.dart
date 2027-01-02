import 'dart:async';

import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:matricmate/features/notifications/services/notification_navigator.dart';
import 'package:matricmate/features/personalization/utils/profile_actions_helper.dart';
import 'package:matricmate/routes/app_routes.dart';
import 'package:matricmate/utils/helpers/test_access_helper.dart';
import 'package:matricmate/utils/helpers/toast_helper.dart';
import 'package:url_launcher/url_launcher.dart';

/// Represents an interactive link extracted from notification text or payload.
class NotificationLink {
  const NotificationLink({
    required this.text,
    required this.url,
  });

  /// Display text for the link.
  final String text;

  /// Target URL, deep link, or in-app route.
  final String url;

  /// Whether this link points to Telegram (app or web).
  bool get isTelegram {
    final lower = url.trim().toLowerCase();
    return lower.startsWith('tg://') ||
        lower.startsWith('t.me/') ||
        lower.startsWith('https://t.me/') ||
        lower.startsWith('http://t.me/') ||
        lower.startsWith('telegram.me/') ||
        lower.startsWith('https://telegram.me/') ||
        (url.trim().startsWith('@') && !url.trim().contains(' '));
  }

  /// Whether this link points to Google Play Store / App Store.
  bool get isPlayStore {
    final lower = url.trim().toLowerCase();
    return lower.contains('play.google.com/store') ||
        lower.startsWith('market://') ||
        lower.contains('apps.apple.com');
  }

  /// Whether this link points to contact or support.
  bool get isContactOrSupport {
    final lower = url.trim().toLowerCase();
    return lower.startsWith('mailto:') ||
        lower.contains('contact') ||
        lower.contains('support') ||
        lower.contains('help');
  }

  static final RegExp _challengeUrlRegex = RegExp(
    r'^(?:challenge:(?://)?|matricet://challenges?/|/challenges?/)([A-Za-z0-9_-]+)/?(?:\?.*)?$',
    caseSensitive: false,
  );

  static final RegExp _pilotUrlRegex = RegExp(
    r'^(?:pilot(?:-exams?)?:(?://)?|matricet://pilot(?:-exams?)?/|/pilot(?:-exams?)?/)(\d+)/?(?:\?.*)?$',
    caseSensitive: false,
  );

  /// Extracts the challenge ID from links such as `challenge:<id>`,
  /// `challenge://<id>`, `matricet://challenge/<id>`, or `/challenges/<id>`.
  String? get challengeId {
    final match = _challengeUrlRegex.firstMatch(url.trim());
    final id = match?.group(1)?.trim();
    return (id != null && id.isNotEmpty) ? id : null;
  }

  /// Extracts the numeric Pilot Exam ID from links such as `pilot:<id>`,
  /// `pilot://<id>`, `matricet://pilot/<id>`, or `/pilot-exam/<id>`.
  String? get pilotExamId {
    final match = _pilotUrlRegex.firstMatch(url.trim());
    final id = match?.group(1)?.trim();
    return (id != null && id.isNotEmpty) ? id : null;
  }

  /// Whether this link navigates to an in-app challenge or the Challenges tab.
  bool get isChallenge {
    if (challengeId != null) return true;
    final lower = url.trim().toLowerCase();
    return lower == 'challenge' ||
        lower == 'challenges' ||
        lower == '/challenge' ||
        lower == '/challenges' ||
        lower == Routes.challengeHome ||
        lower == 'matricet://challenge' ||
        lower == 'matricet://challenges';
  }

  /// Whether this link navigates to the Pilot Exams screen or a specific Pilot Exam.
  bool get isPilotExam {
    if (pilotExamId != null) return true;
    final lower = url.trim().toLowerCase();
    return lower == 'pilot' ||
        lower == 'pilots' ||
        lower == 'pilot-exam' ||
        lower == 'pilot-exams' ||
        lower == '/pilot' ||
        lower == '/pilots' ||
        lower == Routes.pilotExam ||
        lower == '/pilot-exams' ||
        lower == Routes.pilotExamSubjects ||
        lower == 'matricet://pilot' ||
        lower == 'matricet://pilot-exam' ||
        lower == 'matricet://pilot-exams';
  }

  /// Whether this link navigates to the in-app Buy Premium screen.
  bool get isPremiumUpgrade {
    final lower = url.trim().toLowerCase();
    return lower == '/premium' ||
        lower == 'premium' ||
        lower == 'pricing' ||
        lower == '/pricing' ||
        lower == '/activate' ||
        lower == 'activate' ||
        lower == '/activate-now' ||
        lower == 'activate-now' ||
        lower == '/activate-premium' ||
        lower == 'activate-premium' ||
        lower == 'matricet://premium' ||
        lower == 'matricet://pricing' ||
        lower == 'matricet://activate' ||
        lower == 'matricet://activate-now' ||
        lower == 'matricet://activate-premium';
  }

  /// Context-aware label for prominent action buttons.
  String get actionButtonLabel {
    final cleanText = text.trim();
    final lowerText = cleanText.toLowerCase();
    final lowerUrl = url.trim().toLowerCase();
    if (isPremiumUpgrade &&
        (cleanText.isEmpty ||
            lowerText == 'open link' ||
            cleanText.startsWith('/') ||
            lowerText == 'pricing' ||
            lowerText == 'premium' ||
            lowerText == 'activate' ||
            lowerText == 'activate-now' ||
            lowerText == 'activate-premium' ||
            lowerText.startsWith('matricet://'))) {
      return lowerUrl.contains('activate')
          ? 'Activate Now'
          : 'Activate Premium';
    }
    if (isPilotExam &&
        (cleanText.isEmpty ||
            lowerText == 'open link' ||
            cleanText.startsWith('/') ||
            lowerText == 'pilot' ||
            lowerText == 'pilot-exam' ||
            lowerText == 'pilot-exams' ||
            lowerText.startsWith('pilot:') ||
            lowerText.startsWith('matricet://'))) {
      return 'Go to Pilot';
    }
    if (isChallenge &&
        (cleanText.isEmpty ||
            lowerText == 'open link' ||
            cleanText.startsWith('/') ||
            lowerText == 'challenge' ||
            lowerText == 'challenges' ||
            lowerText.startsWith('challenge:') ||
            lowerText.startsWith('matricet://'))) {
      return 'Open Challenge';
    }
    if (cleanText.isNotEmpty &&
        cleanText.length <= 40 &&
        !cleanText.startsWith('http://') &&
        !cleanText.startsWith('https://') &&
        lowerText != 'open link') {
      return cleanText;
    }
    if (isPremiumUpgrade) {
      return lowerUrl.contains('activate')
          ? 'Activate Now'
          : 'Activate Premium';
    }
    if (isPilotExam) {
      return 'Go to Pilot';
    }
    if (isChallenge) {
      return 'Open Challenge';
    }
    if (isPlayStore) {
      return 'Update App';
    }
    if (isContactOrSupport) {
      return 'Contact Us';
    }
    if (isTelegram) {
      return 'Join Telegram';
    }
    return 'Open Link';
  }
}

/// Represents a parsed segment of notification text (either styled text or clickable link).
class NotificationTextSegment {
  const NotificationTextSegment({
    required this.text,
    this.isLink = false,
    this.link,
    this.isBold = false,
    this.isItalic = false,
    this.isUnderline = false,
  });

  final String text;
  final bool isLink;
  final NotificationLink? link;
  final bool isBold;
  final bool isItalic;
  final bool isUnderline;

  /// Merges base style with segment formatting (bold, italic, underline).
  TextStyle applyFormatting(TextStyle baseStyle) {
    var style = baseStyle;
    if (isBold) {
      style = style.copyWith(fontWeight: FontWeight.w700);
    }
    if (isItalic) {
      style = style.copyWith(fontStyle: FontStyle.italic);
    }
    if (isUnderline) {
      style = style.copyWith(
        decoration: TextDecoration.underline,
        decorationColor: style.color?.withValues(alpha: 0.6),
      );
    }
    return style;
  }
}

/// Robust parser and navigator for notification links, supporting:
/// - `[a]the link[/a]`
/// - `[a href="url"]text[/a]` / `[a=url]text[/a]` / `[a url="url"]text[/a]`
/// - `[a]text|url[/a]` / `[a]url|text[/a]`
/// - `[a]text (url)[/a]`
/// - `<a href="url">text</a>`
/// - `[text](url)`
/// - Raw URLs (`https://...`, `t.me/...`, `www....`)
class NotificationLinkParser {
  NotificationLinkParser._();

  // BBCode [a] anchor tags
  static final RegExp _bbcodeLinkRegex = RegExp(
    r'\[a(?:\s+href\s*=\s*["' "'" r']?([^"' "'" r'\]\s>]+)["' "'" r']?|\s+url\s*=\s*["' "'" r']?([^"' "'" r'\]\s>]+)["' "'" r']?|=\s*([^\s\]]+))?\s*\](.*?)\[/a\]',
    caseSensitive: false,
    dotAll: true,
  );

  // HTML <a href="...">text</a>
  static final RegExp _htmlLinkRegex = RegExp(
    r'<a(?:\s+[^>]*?)?href\s*=\s*["' "'" r']?([^"' "'" r'\s>]+)["' "'" r']?[^>]*>(.*?)</a>',
    caseSensitive: false,
    dotAll: true,
  );

  // Markdown [text](url)
  static final RegExp _markdownLinkRegex = RegExp(
    r'\[([^\]\r\n]+)\]\(((?:https?://|tg://|t\.me/|challenge:(?://)?|pilot(?:-exams?)?:(?://)?|matricet://|/pilot(?:-exams?)?|/premium|/pricing|/activate(?:-now|-premium)?|/challenge(?:-home|s)?|pilot(?:-exams?)?|pricing|premium|activate(?:-now|-premium)?|mailto:|tel:)[^\)\s]*)\)',
    caseSensitive: false,
  );

  // Raw URLs in plain text
  static final RegExp _rawUrlRegex = RegExp(
    r'(https?://[^\s<>"' "'" r'\]\)]+|(?<!@)(?:t\.me|telegram\.me)/[a-zA-Z0-9_+/]+|(?<![\w@])www\.[a-zA-Z0-9.-]+\.[a-zA-Z]{2,}[^\s<>"' "'" r'\]\)]*)',
    caseSensitive: false,
  );

  static const String linkTokenPrefix = '\uE002L';
  static const String linkTokenSuffix = '\uE003';
  static final RegExp linkTokenRegex = RegExp(r'\uE002L(\d+)\uE003');

  // Inline formatting tags: [b], [i], [u]
  static final RegExp _inlineFormatRegex = RegExp(
    r'\[([biu])\](.*?)\[/\1\]',
    caseSensitive: false,
    dotAll: true,
  );

  /// Strips markup tags from text for clean preview tiles and push notifications.
  static String stripTags(String rawText) {
    if (rawText.isEmpty) return '';
    var text = rawText;

    // 0. Normalize literal escapes and decode common HTML entities
    text = text.replaceAll(r'\r\n', ' ').replaceAll(r'\n', ' ');
    text = text
        .replaceAll('&amp;', '&')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll('&#39;', "'")
        .replaceAll('&apos;', "'")
        .replaceAll('&nbsp;', ' ');

    // 1. Replace [a...]content[/a] with content (or label if piped)
    text = text.replaceAllMapped(_bbcodeLinkRegex, (m) {
      final inner = (m.group(4) ?? '').trim();
      if (inner.contains('|')) {
        return inner.split('|').first.trim();
      }
      return inner;
    });

    // 2. Replace <a...>content</a> with content
    text = text.replaceAllMapped(_htmlLinkRegex, (m) {
      return (m.group(2) ?? '').trim();
    });

    // 3. Replace [text](url) with text
    text = text.replaceAllMapped(_markdownLinkRegex, (m) {
      return (m.group(1) ?? '').trim();
    });

    // 4. Remove table tags [table], [row], [cell]
    text = text.replaceAll(
      RegExp(r'\[/?(?:table|row|cell)\]', caseSensitive: false),
      ' ',
    );

    // 5. Remove LaTeX math delimiters
    text = text.replaceAll(RegExp(r'\\{1,2}[\[\]\(\)]'), '');
    text = text.replaceAll(r'$$', '').replaceAll(r'$', '');

    // 6. Remove BBCode tags including spaced/attributed tags ([b], [ b ], [c = red], [/color])
    text = text.replaceAll(
      RegExp(r'\[/?\s*[a-zA-Z0-9]+(?:\s*=[^\]]*)?\s*\]'),
      '',
    );

    // 7. Convert HTML breaks/paragraphs to spaces, then remove remaining HTML tags
    text = text.replaceAll(
      RegExp(r'<\s*(?:br\s*/?|/\s*p)\s*>', caseSensitive: false),
      ' ',
    );
    text = text.replaceAll(RegExp(r'</?[a-zA-Z]+(?:[^>]*?)>'), '');

    // 8. Strip Markdown formatting (**bold**, *italic*, ~~strike~~, # Heading, `code`)
    text = text.replaceAllMapped(
      RegExp(r'^[ \t]*#{1,6}[ \t]+', multiLine: true),
      (_) => '',
    );
    text = text
        .replaceAllMapped(RegExp(r'\*\*\*(.*?)\*\*\*', dotAll: true), (m) => m.group(1) ?? '')
        .replaceAllMapped(RegExp(r'___(.*?)___', dotAll: true), (m) => m.group(1) ?? '')
        .replaceAllMapped(RegExp(r'\*\*(.*?)\*\*', dotAll: true), (m) => m.group(1) ?? '')
        .replaceAllMapped(RegExp(r'__(.*?)__', dotAll: true), (m) => m.group(1) ?? '')
        .replaceAllMapped(RegExp(r'~~(.*?)~~', dotAll: true), (m) => m.group(1) ?? '')
        .replaceAllMapped(
          RegExp(r'(?<!\*)\*(?!\s|\*)([^\*\n]+?)(?<!\s|\*)\*(?!\*)'),
          (m) => m.group(1) ?? '',
        )
        .replaceAllMapped(
          RegExp(r'(?<![a-zA-Z0-9_\\])_(?!\s|_)([^_\n]+?)(?<!\s|_)_(?![a-zA-Z0-9_])'),
          (m) => m.group(1) ?? '',
        )
        .replaceAllMapped(RegExp(r'`([^`\n]+?)`'), (m) => m.group(1) ?? '');

    // 9. Collapse whitespace
    text = text.replaceAll(RegExp(r'[ \t]+'), ' ');
    return text.trim();
  }

  /// Strips only interactive link wrappers ([a]...[/a], <a...>...</a>, [text](url)) to their inner text,
  /// preserving other BBCode formatting tags ([b], [color=...], [size=...]) and math intact.
  static String stripLinksOnly(String rawText) {
    if (rawText.isEmpty) return '';
    var text = rawText;

    // 1. Replace [a...]content[/a] with content (or label if piped)
    text = text.replaceAllMapped(_bbcodeLinkRegex, (m) {
      final inner = (m.group(4) ?? '').trim();
      if (inner.contains('|')) {
        return inner.split('|').first.trim();
      }
      return inner;
    });

    // 2. Replace <a...>content</a> with content
    text = text.replaceAllMapped(_htmlLinkRegex, (m) {
      return (m.group(2) ?? '').trim();
    });

    // 3. Replace [text](url) with text
    text = text.replaceAllMapped(_markdownLinkRegex, (m) {
      return (m.group(1) ?? '').trim();
    });

    return text.trim();
  }

  /// Extracts all distinct links found in the text and/or payload.
  static List<NotificationLink> extractAllLinks(
    String rawText, {
    Map<String, dynamic>? payload,
  }) {
    final links = <NotificationLink>[];
    final seenUrls = <String>{};

    // 1. Collect all links from parsed segments
    final segments = parseSegments(rawText, payload: payload);
    for (final seg in segments) {
      if (seg.isLink && seg.link != null) {
        final normalized = seg.link!.url.trim();
        if (normalized.isNotEmpty && !seenUrls.contains(normalized)) {
          seenUrls.add(normalized);
          links.add(seg.link!);
        }
      }
    }

    // 2. Also check payload if not already added
    if (payload != null) {
      final pilotPayloadUrl = payload['pilot_url']?.toString().trim();
      final pilotExamId = payload['pilot_exam_id']?.toString().trim();
      final isOpenPilotAction =
          payload['action']?.toString().toLowerCase() == 'open_pilot' ||
          payload['action_pilot']?.toString().toLowerCase() == 'open_pilot';
      if (!links.any((l) => l.isPilotExam) &&
          ((pilotPayloadUrl != null && pilotPayloadUrl.isNotEmpty) ||
              (pilotExamId != null && pilotExamId.isNotEmpty) ||
              isOpenPilotAction)) {
        final resolvedPilotUrl =
            (pilotPayloadUrl != null && pilotPayloadUrl.isNotEmpty)
                ? pilotPayloadUrl
                : (pilotExamId != null && pilotExamId.isNotEmpty)
                    ? 'pilot:$pilotExamId'
                    : Routes.pilotExam;
        if (!seenUrls.contains(resolvedPilotUrl)) {
          seenUrls.add(resolvedPilotUrl);
          final customPilotLabel = payload['pilot_button_text']?.toString().trim();
          links.add(
            NotificationLink(
              text: (customPilotLabel != null && customPilotLabel.isNotEmpty)
                  ? customPilotLabel
                  : 'Go to Pilot',
              url: resolvedPilotUrl,
            ),
          );
        }
      }

      final payloadUrl = payload['url'] ??
          payload['link'] ??
          payload['action_url'] ??
          payload['target_url'] ??
          payload['href'];
      if (payloadUrl != null && payloadUrl.toString().trim().isNotEmpty) {
        final urlStr = payloadUrl.toString().trim();
        final candidate = NotificationLink(text: '', url: urlStr);
        final duplicatePilot =
            candidate.isPilotExam && links.any((l) => l.isPilotExam);
        if (!seenUrls.contains(urlStr) && !duplicatePilot) {
          seenUrls.add(urlStr);
          final customLabel = payload['action_text'] ??
              payload['action_title'] ??
              payload['button_text'] ??
              payload['button_title'] ??
              payload['button_label'] ??
              payload['label'];
          links.add(
            NotificationLink(
              text: customLabel?.toString().trim() ?? 'Open Link',
              url: urlStr,
            ),
          );
        }
      }
    }

    return links;
  }

  /// Extracts the first primary link from text or payload, if available.
  static NotificationLink? extractPrimaryLink(
    String rawText, {
    Map<String, dynamic>? payload,
  }) {
    final all = extractAllLinks(rawText, payload: payload);
    return all.isNotEmpty ? all.first : null;
  }

  static List<_ExplicitTagMatch> _collectNonOverlappingLinkMatches(
    String rawText, {
    Map<String, dynamic>? payload,
  }) {
    final matches = <_ExplicitTagMatch>[];

    // 1. Collect BBCode [a] tags
    for (final m in _bbcodeLinkRegex.allMatches(rawText)) {
      final explicitAttr = m.group(1) ?? m.group(2) ?? m.group(3);
      final innerContent = m.group(4) ?? '';
      final parsed = _resolveLinkParts(
        explicitAttr: explicitAttr,
        innerContent: innerContent,
        payload: payload,
      );
      matches.add(
        _ExplicitTagMatch(
          start: m.start,
          end: m.end,
          displayText: parsed.text,
          targetUrl: parsed.url,
        ),
      );
    }

    // 2. Collect HTML <a href="..."> tags
    for (final m in _htmlLinkRegex.allMatches(rawText)) {
      final href = m.group(1) ?? '';
      final inner = m.group(2) ?? '';
      matches.add(
        _ExplicitTagMatch(
          start: m.start,
          end: m.end,
          displayText: inner.trim().isNotEmpty ? inner.trim() : href.trim(),
          targetUrl: href.trim(),
        ),
      );
    }

    // 3. Collect Markdown [text](url) links
    for (final m in _markdownLinkRegex.allMatches(rawText)) {
      final text = m.group(1) ?? '';
      final url = m.group(2) ?? '';
      matches.add(
        _ExplicitTagMatch(
          start: m.start,
          end: m.end,
          displayText: text.trim(),
          targetUrl: url.trim(),
        ),
      );
    }

    // Sort matches by start position and remove overlaps
    matches.sort((a, b) => a.start.compareTo(b.start));
    final nonOverlapping = <_ExplicitTagMatch>[];
    int lastEnd = 0;
    for (final m in matches) {
      if (m.start >= lastEnd) {
        nonOverlapping.add(m);
        lastEnd = m.end;
      }
    }
    return nonOverlapping;
  }

  /// Replaces explicit link tags and raw URLs with sentinels (`\uE002L<i>\uE003`)
  /// so rich-text formatting wrapping links stays intact during full-tree parsing.
  static (String text, List<NotificationLink> links) tokenizeLinks(
    String rawText, {
    Map<String, dynamic>? payload,
  }) {
    if (rawText.isEmpty) return ('', const []);

    final nonOverlapping = _collectNonOverlappingLinkMatches(
      rawText,
      payload: payload,
    );
    final links = <NotificationLink>[];
    final out = StringBuffer();
    int cursor = 0;

    void appendPlainChunk(String chunk) {
      if (chunk.isEmpty) return;
      final urlMatches = _rawUrlRegex.allMatches(chunk);
      int chunkCursor = 0;
      for (final m in urlMatches) {
        if (m.start > chunkCursor) {
          out.write(chunk.substring(chunkCursor, m.start));
        }
        final url = m.group(0)!;
        final idx = links.length;
        links.add(NotificationLink(text: url, url: url));
        out.write('$linkTokenPrefix$idx$linkTokenSuffix');
        chunkCursor = m.end;
      }
      if (chunkCursor < chunk.length) {
        out.write(chunk.substring(chunkCursor));
      }
    }

    for (final tag in nonOverlapping) {
      if (tag.start > cursor) {
        appendPlainChunk(rawText.substring(cursor, tag.start));
      }
      final idx = links.length;
      links.add(NotificationLink(text: tag.displayText, url: tag.targetUrl));
      out.write('$linkTokenPrefix$idx$linkTokenSuffix');
      cursor = tag.end;
    }

    if (cursor < rawText.length) {
      appendPlainChunk(rawText.substring(cursor));
    }

    return (out.toString(), links);
  }

  /// Parses text into styled and clickable segments.
  static List<NotificationTextSegment> parseSegments(
    String rawText, {
    Map<String, dynamic>? payload,
  }) {
    if (rawText.isEmpty) return const [];

    final nonOverlapping = _collectNonOverlappingLinkMatches(
      rawText,
      payload: payload,
    );

    // Build segment list
    final segments = <NotificationTextSegment>[];
    int cursor = 0;

    for (final tag in nonOverlapping) {
      if (tag.start > cursor) {
        final chunk = rawText.substring(cursor, tag.start);
        _parseChunkWithRawUrlsAndFormatting(chunk, segments);
      }

      segments.add(
        NotificationTextSegment(
          text: tag.displayText,
          isLink: true,
          link: NotificationLink(
            text: tag.displayText,
            url: tag.targetUrl,
          ),
        ),
      );
      cursor = tag.end;
    }

    if (cursor < rawText.length) {
      final tail = rawText.substring(cursor);
      _parseChunkWithRawUrlsAndFormatting(tail, segments);
    }

    return segments;
  }

  /// Parses non-explicit text for raw URLs and inline BBCode formatting ([b], [i], [u]).
  static void _parseChunkWithRawUrlsAndFormatting(
    String chunk,
    List<NotificationTextSegment> out,
  ) {
    if (chunk.isEmpty) return;

    // First scan for raw URLs
    final urlMatches = _rawUrlRegex.allMatches(chunk).toList();
    if (urlMatches.isEmpty) {
      _parseInlineFormatting(chunk, out);
      return;
    }

    int cursor = 0;
    for (final m in urlMatches) {
      if (m.start > cursor) {
        final textBefore = chunk.substring(cursor, m.start);
        _parseInlineFormatting(textBefore, out);
      }

      final url = m.group(0)!;
      out.add(
        NotificationTextSegment(
          text: url,
          isLink: true,
          link: NotificationLink(
            text: url,
            url: url,
          ),
        ),
      );
      cursor = m.end;
    }

    if (cursor < chunk.length) {
      final tail = chunk.substring(cursor);
      _parseInlineFormatting(tail, out);
    }
  }

  /// Parses inline formatting ([b], [i], [u]) in plain text chunks.
  static void _parseInlineFormatting(
    String text,
    List<NotificationTextSegment> out,
  ) {
    if (text.isEmpty) return;

    // If text contains complex/nested BBCode, HTML, Markdown, or LaTeX, do NOT split
    // with simple [b]/[i]/[u] regex so RichTextParser processes the full tag tree cleanly.
    final lower = text.toLowerCase();
    if (lower.contains('[c=') ||
        lower.contains('[c ') ||
        lower.contains('[color=') ||
        lower.contains('[color ') ||
        lower.contains('[size=') ||
        lower.contains('[size ') ||
        lower.contains('[s=') ||
        lower.contains('[bg=') ||
        lower.contains('[bg ') ||
        lower.contains('[background=') ||
        lower.contains('[highlight=') ||
        lower.contains('[h') ||
        lower.contains('[s]') ||
        lower.contains('[strike]') ||
        lower.contains('[del]') ||
        lower.contains('[bi]') ||
        lower.contains('[sup]') ||
        lower.contains('[sub]') ||
        lower.contains('[code]') ||
        lower.contains('[mono]') ||
        lower.contains('[bold]') ||
        lower.contains('[italic]') ||
        lower.contains('[underline]') ||
        text.contains('<') ||
        text.contains('**') ||
        text.contains('__') ||
        text.contains('~~') ||
        text.contains('`') ||
        text.contains(r'$') ||
        text.contains(r'\')) {
      out.add(NotificationTextSegment(text: text));
      return;
    }

    final formatMatches = _inlineFormatRegex.allMatches(text).toList();
    if (formatMatches.isEmpty) {
      out.add(NotificationTextSegment(text: text));
      return;
    }

    // If any matched tag encloses another open tag of the same family, defer to RichTextParser
    for (final m in formatMatches) {
      final tag = (m.group(1) ?? '').toLowerCase();
      final content = (m.group(2) ?? '').toLowerCase();
      if (content.contains('[$tag]')) {
        out.add(NotificationTextSegment(text: text));
        return;
      }
    }

    int cursor = 0;
    for (final m in formatMatches) {
      if (m.start > cursor) {
        out.add(
          NotificationTextSegment(
            text: text.substring(cursor, m.start),
          ),
        );
      }

      final tag = (m.group(1) ?? '').toLowerCase();
      final content = m.group(2) ?? '';
      out.add(
        NotificationTextSegment(
          text: content,
          isBold: tag == 'b',
          isItalic: tag == 'i',
          isUnderline: tag == 'u',
        ),
      );
      cursor = m.end;
    }

    if (cursor < text.length) {
      out.add(
        NotificationTextSegment(
          text: text.substring(cursor),
        ),
      );
    }
  }

  /// Resolves display text and URL from [a] tag parts.
  static NotificationLink _resolveLinkParts({
    String? explicitAttr,
    required String innerContent,
    Map<String, dynamic>? payload,
  }) {
    final trimmedInner = innerContent.trim();

    // 1. If explicit attribute provided: [a href="url"]text[/a]
    if (explicitAttr != null && explicitAttr.trim().isNotEmpty) {
      final url = explicitAttr.trim();
      final text = trimmedInner.isNotEmpty ? trimmedInner : url;
      return NotificationLink(text: text, url: url);
    }

    // 2. Pipe syntax: [a]Label|url[/a] or [a]url|Label[/a]
    if (trimmedInner.contains('|')) {
      final split = trimmedInner.split('|');
      final part1 = split[0].trim();
      final part2 = split.length > 1 ? split[1].trim() : '';

      if (_isLikelyUrl(part2)) {
        return NotificationLink(text: part1, url: part2);
      } else if (_isLikelyUrl(part1)) {
        return NotificationLink(text: part2, url: part1);
      } else {
        return NotificationLink(text: part1, url: part2);
      }
    }

    // 3. Parentheses syntax: [a]Label (url)[/a]
    final parenMatch = RegExp(
      r'^(.*?)\s*\(((?:https?://|t\.me/|tg://|www\.)\S+)\)$',
      caseSensitive: false,
    ).firstMatch(trimmedInner);
    if (parenMatch != null) {
      return NotificationLink(
        text: parenMatch.group(1)!.trim(),
        url: parenMatch.group(2)!.trim(),
      );
    }

    // 4. Content itself is a URL: [a]https://...[/a] or [a]t.me/...[/a]
    if (_isLikelyUrl(trimmedInner)) {
      return NotificationLink(text: trimmedInner, url: trimmedInner);
    }

    // 5. Content contains a URL: [a]Join us at https://t.me/channel[/a]
    final urlMatch = _rawUrlRegex.firstMatch(trimmedInner);
    if (urlMatch != null) {
      return NotificationLink(
        text: trimmedInner,
        url: urlMatch.group(0)!,
      );
    }

    // 6. Check payload URL if content is just a label: [a]Click here[/a]
    if (payload != null) {
      final payloadUrl = payload['url'] ??
          payload['link'] ??
          payload['action_url'] ??
          payload['target_url'] ??
          payload['href'];
      if (payloadUrl != null && payloadUrl.toString().trim().isNotEmpty) {
        return NotificationLink(
          text: trimmedInner.isNotEmpty ? trimmedInner : 'Open Link',
          url: payloadUrl.toString().trim(),
        );
      }
    }

    // 7. Fallback: treat inner content as both text and destination
    return NotificationLink(text: trimmedInner, url: trimmedInner);
  }

  /// Checks if string has URL or known in-app link characteristics.
  static bool _isLikelyUrl(String s) {
    final clean = s.trim().toLowerCase();
    if (clean.startsWith('http://') ||
        clean.startsWith('https://') ||
        clean.startsWith('t.me/') ||
        clean.startsWith('tg://') ||
        clean.startsWith('challenge:') ||
        clean.startsWith('pilot:') ||
        clean.startsWith('pilot-exam:') ||
        clean.startsWith('matricet://') ||
        clean.startsWith('www.') ||
        clean.startsWith('mailto:') ||
        clean.startsWith('tel:') ||
        (clean.startsWith('/') && !clean.startsWith('//')) ||
        clean == 'challenge' ||
        clean == 'challenges' ||
        clean == 'pilot' ||
        clean == 'pilots' ||
        clean == 'pilot-exam' ||
        clean == 'pilot-exams' ||
        clean == 'pricing' ||
        clean == 'premium' ||
        clean == 'activate' ||
        clean == 'activate-now' ||
        clean == 'activate-premium') {
      return true;
    }
    // Match common domain patterns e.g. matricmate.com or example.org/test
    return RegExp(
      r'^[a-zA-Z0-9][a-zA-Z0-9-]{1,61}[a-zA-Z0-9]\.[a-zA-Z]{2,}(?:/\S*)?$',
    ).hasMatch(clean);
  }

  /// Launches the link using in-app navigation, native Telegram handler, or external browser.
  static Future<void> launchLink(String rawUrl) async {
    final clean = rawUrl.trim();
    if (clean.isEmpty) return;

    final parsedLink = NotificationLink(text: '', url: clean);

    // 1. In-app Buy Premium / Payment / Verification links ('/premium', '/activate-now', '/payment-verification', etc.)
    final lowerClean = clean.toLowerCase();
    if (parsedLink.isPremiumUpgrade ||
        lowerClean == Routes.payment ||
        lowerClean == Routes.paymentVerification ||
        lowerClean == Routes.contactAdmin) {
      final targetRoute = lowerClean == Routes.paymentVerification
          ? Routes.paymentVerification
          : lowerClean == Routes.contactAdmin
              ? Routes.contactAdmin
              : Routes.premium;
      TestAccessHelper.openPremiumRoute(
        route: targetRoute,
        showAlreadyActiveToast: true,
      );
      return;
    }

    // 2. In-app Pilot Exam links ('pilot:<id>', '/pilot-exam', 'matricet://pilot', etc.)
    if (parsedLink.isPilotExam) {
      await NotificationTestOpener.open({
        'type': 'pilot',
        if (parsedLink.pilotExamId != null)
          'pilot_exam_id': parsedLink.pilotExamId,
      });
      return;
    }

    // 3. In-app Challenge links ('challenge:<id>', 'matricet://challenge/<id>', '/challenge-home', etc.)
    if (parsedLink.isChallenge) {
      await NotificationTestOpener.open({
        'type': 'challenge',
        if (parsedLink.challengeId != null)
          'challenge_id': parsedLink.challengeId,
      });
      return;
    }

    // 3. Telegram links or handles: native app first, web browser fallback
    final lower = clean.toLowerCase();
    final isTelegram = lower.startsWith('tg://') ||
        lower.startsWith('t.me/') ||
        lower.startsWith('https://t.me/') ||
        lower.startsWith('http://t.me/') ||
        lower.startsWith('telegram.me/') ||
        lower.startsWith('https://telegram.me/') ||
        (clean.startsWith('@') && !clean.contains(' '));

    if (isTelegram) {
      await ProfileActionsHelper.launchTelegram(clean);
      return;
    }

    // 2. In-App routes: '/challenges', '/profile', etc.
    if (clean.startsWith('/') && !clean.startsWith('//')) {
      try {
        Get.toNamed(clean);
        return;
      } catch (e) {
        debugPrint('[NotificationLinkParser] In-app route failed: $e');
      }
    }

    // 3. Web URLs
    String targetUrl = clean;
    if (!targetUrl.contains('://')) {
      if (targetUrl.startsWith('www.') ||
          RegExp(r'^[a-zA-Z0-9.-]+\.[a-zA-Z]{2,}').hasMatch(targetUrl)) {
        targetUrl = 'https://$targetUrl';
      }
    }

    final uri = Uri.tryParse(targetUrl);
    if (uri == null || (!uri.hasScheme && !targetUrl.startsWith('http'))) {
      ToastHelper.error('Invalid link: $clean');
      return;
    }

    try {
      final launched = await launchUrl(
        uri,
        mode: LaunchMode.externalApplication,
      );
      if (!launched) {
        ToastHelper.error('Could not open link.');
      }
    } catch (e) {
      debugPrint('[NotificationLinkParser] Launch failed: $e');
      ToastHelper.error('Could not open link.');
    }
  }
}

class _ExplicitTagMatch {
  final int start;
  final int end;
  final String displayText;
  final String targetUrl;

  const _ExplicitTagMatch({
    required this.start,
    required this.end,
    required this.displayText,
    required this.targetUrl,
  });
}

