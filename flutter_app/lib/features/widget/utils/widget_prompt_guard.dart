import 'package:flutter/material.dart';

import '../../../core/services/home_widget_bridge.dart';
import '../screens/add_widget_prompt_screen.dart';

/// Shows the "add widget" prompt as a near-full-height sheet if
/// [HomeWidgetBridge.shouldShowAddWidgetPrompt] says it's warranted —
/// call once per app session (e.g. from the main shell's `initState`).
Future<void> maybeShowAddWidgetPrompt(BuildContext context) async {
  if (!await HomeWidgetBridge.shouldShowAddWidgetPrompt()) return;
  if (!context.mounted) return;

  await showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => DraggableScrollableSheet(
      initialChildSize: 0.85,
      maxChildSize: 0.9,
      minChildSize: 0.6,
      builder: (_, controller) => const ClipRRect(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
        child: AddWidgetPromptScreen(),
      ),
    ),
  );
}
