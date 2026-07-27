import 'package:flutter/material.dart';
import 'package:flutter_math_fork/flutter_math.dart';

import '../../core/theme/app_colors.dart';
import '../../core/theme/app_text_styles.dart';

/// Lightweight Markdown renderer tuned for AI-generated study content.
///
/// Supports the subset the model actually produces:
///   * `#`, `##`, `###` headings
///   * `-` / `*` bullet lists (with optional `**bold**` lead-ins)
///   * `1.` numbered lists
///   * `**bold**` inline emphasis
///   * inline `$math$` / block `$$math$$` LaTeX
///
/// It intentionally ignores exotic Markdown so the output stays calm and
/// readable rather than trying to be a full CommonMark engine.
class MarkdownContent extends StatelessWidget {
  final String data;

  const MarkdownContent(this.data, {super.key});

  @override
  Widget build(BuildContext context) {
    final blocks = _parseBlocks(data);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var i = 0; i < blocks.length; i++)
          Padding(
            padding: EdgeInsets.only(top: i == 0 ? 0 : blocks[i].topGap),
            child: blocks[i].build(context),
          ),
      ],
    );
  }

  List<_Block> _parseBlocks(String raw) {
    final lines = raw.replaceAll('\r\n', '\n').split('\n');
    final blocks = <_Block>[];
    final paragraph = <String>[];

    void flushParagraph() {
      if (paragraph.isEmpty) return;
      blocks.add(_ParagraphBlock(paragraph.join(' ').trim()));
      paragraph.clear();
    }

    for (final rawLine in lines) {
      final line = rawLine.trimRight();
      final trimmed = line.trim();

      if (trimmed.isEmpty) {
        flushParagraph();
        continue;
      }

      // Headings: #, ##, ###
      final heading = RegExp(r'^(#{1,3})\s+(.*)$').firstMatch(trimmed);
      if (heading != null) {
        flushParagraph();
        blocks.add(_HeadingBlock(
          level: heading.group(1)!.length,
          text: _stripBold(heading.group(2)!.trim()),
        ));
        continue;
      }

      // Numbered list: "1. text"
      final numbered = RegExp(r'^(\d+)\.\s+(.*)$').firstMatch(trimmed);
      if (numbered != null) {
        flushParagraph();
        blocks.add(_ListItemBlock(
          marker: '${numbered.group(1)}.',
          text: numbered.group(2)!.trim(),
        ));
        continue;
      }

      // Bullet list: "- text" or "* text"
      final bullet = RegExp(r'^[-*•]\s+(.*)$').firstMatch(trimmed);
      if (bullet != null) {
        flushParagraph();
        blocks.add(_ListItemBlock(text: bullet.group(1)!.trim()));
        continue;
      }

      paragraph.add(trimmed);
    }
    flushParagraph();
    return blocks;
  }

  static String _stripBold(String s) => s.replaceAll('**', '');
}

// ---------------------------------------------------------------------------
// Blocks
// ---------------------------------------------------------------------------

abstract class _Block {
  double get topGap;
  Widget build(BuildContext context);
}

class _HeadingBlock extends _Block {
  final int level;
  final String text;

  _HeadingBlock({required this.level, required this.text});

  @override
  double get topGap => level == 1 ? 24 : (level == 2 ? 20 : 16);

  @override
  Widget build(BuildContext context) {
    final style = switch (level) {
      1 => AppTextStyles.headingMedium,
      2 => AppTextStyles.headingSmall,
      _ => AppTextStyles.labelLarge.copyWith(fontSize: 15),
    };
    if (level >= 2) {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Container(
            width: 4,
            height: style.fontSize! + 2,
            margin: const EdgeInsets.only(right: 10),
            decoration: BoxDecoration(
              color: AppColors.accent,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          Expanded(child: Text(text, style: style)),
        ],
      );
    }
    return Text(text, style: style);
  }
}

class _ListItemBlock extends _Block {
  final String? marker; // numbered marker, e.g. "1."
  final String text;

  _ListItemBlock({this.marker, required this.text});

  @override
  double get topGap => 8;

  @override
  Widget build(BuildContext context) {
    final base = AppTextStyles.bodyMedium.copyWith(fontSize: 15, height: 1.55);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(right: 10),
          child: marker != null
              ? Text(
                  marker!,
                  style: base.copyWith(
                    fontWeight: FontWeight.w700,
                    color: AppColors.primary,
                  ),
                )
              : Padding(
                  padding: const EdgeInsets.only(top: 7),
                  child: Container(
                    width: 6,
                    height: 6,
                    decoration: const BoxDecoration(
                      color: AppColors.accent,
                      shape: BoxShape.circle,
                    ),
                  ),
                ),
        ),
        Expanded(child: _InlineText(text, style: base)),
      ],
    );
  }
}

class _ParagraphBlock extends _Block {
  final String text;

  _ParagraphBlock(this.text);

  @override
  double get topGap => 12;

  @override
  Widget build(BuildContext context) {
    return _InlineText(
      text,
      style: AppTextStyles.bodyMedium.copyWith(fontSize: 15, height: 1.6),
    );
  }
}

// ---------------------------------------------------------------------------
// Inline rendering: **bold** + $math$
// ---------------------------------------------------------------------------

class _InlineText extends StatelessWidget {
  final String text;
  final TextStyle style;

  const _InlineText(this.text, {required this.style});

  @override
  Widget build(BuildContext context) {
    return RichText(
      text: TextSpan(children: _parseInline(text, style)),
    );
  }

  static List<InlineSpan> _parseInline(String raw, TextStyle base) {
    final spans = <InlineSpan>[];
    final pattern = RegExp(
      r'\*\*(.+?)\*\*|\$\$(.+?)\$\$|\$(.+?)\$',
      dotAll: true,
    );
    int cursor = 0;

    for (final match in pattern.allMatches(raw)) {
      if (match.start > cursor) {
        spans.add(TextSpan(text: raw.substring(cursor, match.start), style: base));
      }

      if (match.group(1) != null) {
        // **bold**
        spans.add(TextSpan(
          text: match.group(1),
          style: base.copyWith(
            fontWeight: FontWeight.w800,
            color: AppColors.textPrimary,
          ),
        ));
      } else {
        // math
        final latex = (match.group(2) ?? match.group(3))!.trim();
        spans.add(WidgetSpan(
          alignment: PlaceholderAlignment.middle,
          child: Math.tex(
            latex,
            textStyle: base,
            onErrorFallback: (_) => Text(latex, style: base),
          ),
        ));
      }
      cursor = match.end;
    }

    if (cursor < raw.length) {
      spans.add(TextSpan(text: raw.substring(cursor), style: base));
    }
    return spans.isEmpty ? [TextSpan(text: raw, style: base)] : spans;
  }
}
