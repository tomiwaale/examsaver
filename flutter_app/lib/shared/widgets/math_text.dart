import 'package:flutter/material.dart';
import 'package:flutter_math_fork/flutter_math.dart';

/// Renders a string that may contain inline LaTeX (`$...$`) or block LaTeX
/// (`$$...$$`) mixed with plain text.
///
/// Usage:
///   MathText('The formula $E = mc^2$ describes mass-energy equivalence.')
///   MathText('$$\\int_0^\\infty e^{-x^2}dx$$', textAlign: TextAlign.center)
class MathText extends StatelessWidget {
  final String text;
  final TextStyle? style;
  final TextAlign textAlign;

  const MathText(
    this.text, {
    super.key,
    this.style,
    this.textAlign = TextAlign.start,
  });

  @override
  Widget build(BuildContext context) {
    final spans = _parse(text, style ?? DefaultTextStyle.of(context).style);
    if (spans.length == 1 && spans.first is WidgetSpan) {
      // Single block equation — centre it
      return Align(
        alignment: textAlign == TextAlign.center
            ? Alignment.center
            : Alignment.centerLeft,
        child: (spans.first as WidgetSpan).child,
      );
    }
    return RichText(
      textAlign: textAlign,
      text: TextSpan(children: spans),
    );
  }

  /// Splits [raw] into alternating plain-text and LaTeX spans.
  /// Handles $$block$$ and $inline$ delimiters.
  static List<InlineSpan> _parse(String raw, TextStyle baseStyle) {
    final spans = <InlineSpan>[];
    // Match $$...$$ first, then $...$
    final pattern = RegExp(r'\$\$(.+?)\$\$|\$(.+?)\$', dotAll: true);
    int cursor = 0;

    for (final match in pattern.allMatches(raw)) {
      // Plain text before this match
      if (match.start > cursor) {
        spans.add(TextSpan(
          text: raw.substring(cursor, match.start),
          style: baseStyle,
        ));
      }

      final isBlock = match.group(1) != null;
      final latex = (isBlock ? match.group(1) : match.group(2))!.trim();

      spans.add(WidgetSpan(
        alignment: isBlock
            ? PlaceholderAlignment.middle
            : PlaceholderAlignment.middle,
        child: Padding(
          padding: isBlock
              ? const EdgeInsets.symmetric(vertical: 8)
              : EdgeInsets.zero,
          child: Math.tex(
            latex,
            textStyle: baseStyle,
            onErrorFallback: (err) => Text(
              '[$latex]',
              style: baseStyle.copyWith(
                fontStyle: FontStyle.italic,
                color: Colors.orange,
              ),
            ),
          ),
        ),
      ));

      cursor = match.end;
    }

    // Trailing plain text
    if (cursor < raw.length) {
      spans.add(TextSpan(
        text: raw.substring(cursor),
        style: baseStyle,
      ));
    }

    return spans.isEmpty ? [TextSpan(text: raw, style: baseStyle)] : spans;
  }
}
