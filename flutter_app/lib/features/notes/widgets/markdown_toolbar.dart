import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text_styles.dart';

/// Formatting buttons that sit above the keyboard while notes are being edited.
///
/// The notes are Markdown, and on a phone typing `**` around a drug name is
/// enough friction that nobody bothers — so the formatting the model produced
/// decays the moment a student starts editing. These buttons put the syntax in
/// for them.
///
/// Each one works on the current selection when there is one and inserts an
/// empty marker to type into when there isn't, which is what makes them useful
/// both for fixing existing text and for adding a new line.
class MarkdownToolbar extends StatelessWidget {
  final TextEditingController controller;

  const MarkdownToolbar({super.key, required this.controller});

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        color: AppColors.surface,
        border: Border(top: BorderSide(color: AppColors.border)),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            _Button(
              label: 'H',
              tooltip: 'Heading',
              textStyle: AppTextStyles.labelLarge,
              onTap: () => _linePrefix('## '),
            ),
            _Button(
              label: 'B',
              tooltip: 'Bold',
              textStyle: AppTextStyles.labelLarge
                  .copyWith(fontWeight: FontWeight.w800),
              onTap: () => _wrap('**'),
            ),
            _Button(
              icon: Icons.format_list_bulleted_rounded,
              tooltip: 'Bullet',
              onTap: () => _linePrefix('- '),
            ),
            _Button(
              icon: Icons.format_list_numbered_rounded,
              tooltip: 'Numbered',
              onTap: () => _linePrefix('1. '),
            ),
            const _Divider(),
            _Button(
              icon: Icons.help_outline_rounded,
              tooltip: 'Mark unclear',
              onTap: () => _insert('[unclear]'),
            ),
            const _Divider(),
            _Button(
              icon: Icons.keyboard_hide_rounded,
              tooltip: 'Done',
              onTap: () => FocusManager.instance.primaryFocus?.unfocus(),
            ),
          ],
        ),
      ),
    );
  }

  // ── Text manipulation ──────────────────────────────────────────────────────

  /// Wrap the selection in [marker], or drop an empty pair to type inside.
  void _wrap(String marker) {
    final value = controller.value;
    final selection = value.selection;
    if (!selection.isValid) return _insert('$marker$marker', caretBack: marker.length);

    final selected = selection.textInside(value.text);
    if (selected.isEmpty) {
      return _insert('$marker$marker', caretBack: marker.length);
    }

    final replaced = '$marker$selected$marker';
    controller.value = value.copyWith(
      text: selection.textBefore(value.text) +
          replaced +
          selection.textAfter(value.text),
      selection: TextSelection.collapsed(
        offset: selection.start + replaced.length,
      ),
      composing: TextRange.empty,
    );
    HapticFeedback.selectionClick();
  }

  /// Put [prefix] at the start of the line the caret is on.
  ///
  /// Toggles: pressing bullet on a line that is already a bullet takes it off,
  /// which is what anyone expects from a formatting button.
  void _linePrefix(String prefix) {
    final value = controller.value;
    final selection = value.selection;
    if (!selection.isValid) return;

    final text = value.text;
    final lineStart = text.lastIndexOf('\n', (selection.start - 1).clamp(0, text.length)) + 1;

    final rest = text.substring(lineStart);
    final existing = _existingPrefix(rest);

    final String newText;
    final int delta;
    if (existing == prefix) {
      newText = text.replaceRange(lineStart, lineStart + existing.length, '');
      delta = -existing.length;
    } else if (existing.isNotEmpty) {
      newText = text.replaceRange(lineStart, lineStart + existing.length, prefix);
      delta = prefix.length - existing.length;
    } else {
      newText = text.replaceRange(lineStart, lineStart, prefix);
      delta = prefix.length;
    }

    controller.value = value.copyWith(
      text: newText,
      selection: TextSelection.collapsed(
        offset: (selection.start + delta).clamp(0, newText.length),
      ),
      composing: TextRange.empty,
    );
    HapticFeedback.selectionClick();
  }

  /// Which of our own markers this line already starts with, if any.
  static String _existingPrefix(String line) {
    for (final candidate in const ['### ', '## ', '# ', '- ', '* ', '1. ']) {
      if (line.startsWith(candidate)) return candidate;
    }
    return '';
  }

  void _insert(String snippet, {int caretBack = 0}) {
    final value = controller.value;
    final selection = value.selection;
    final at = selection.isValid ? selection.start : value.text.length;

    final newText = value.text.replaceRange(
      at,
      selection.isValid ? selection.end : at,
      snippet,
    );
    controller.value = value.copyWith(
      text: newText,
      selection: TextSelection.collapsed(
        offset: (at + snippet.length - caretBack).clamp(0, newText.length),
      ),
      composing: TextRange.empty,
    );
    HapticFeedback.selectionClick();
  }
}

class _Button extends StatelessWidget {
  final String? label;
  final IconData? icon;
  final String tooltip;
  final TextStyle? textStyle;
  final VoidCallback onTap;

  const _Button({
    this.label,
    this.icon,
    required this.tooltip,
    this.textStyle,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: onTap,
        child: Container(
          width: 44,
          height: 40,
          alignment: Alignment.center,
          child: icon != null
              ? Icon(icon, size: 20, color: AppColors.textSecondary)
              : Text(label!,
                  style: (textStyle ?? AppTextStyles.labelLarge)
                      .copyWith(color: AppColors.textSecondary)),
        ),
      ),
    );
  }
}

class _Divider extends StatelessWidget {
  const _Divider();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 1,
      height: 20,
      margin: const EdgeInsets.symmetric(horizontal: 6),
      color: AppColors.border,
    );
  }
}
