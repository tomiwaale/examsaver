import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/router/app_router.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text_styles.dart';
import '../../../core/utils/error_messages.dart';
import '../../../shared/widgets/examsaver_button.dart';
import '../../../shared/widgets/markdown_content.dart';
import '../../billing/utils/upgrade_guard.dart';
import '../../practice/providers/study_set_provider.dart'
    show UpgradeRequiredException;
import '../models/note_model.dart';
import '../providers/notes_provider.dart';
import '../services/note_uploader.dart';
import '../widgets/markdown_toolbar.dart';

/// One recording, in the two forms it takes.
///
/// **Notes** is what the student opens: the same content organised into
/// headings and bullets, rendered rather than shown as raw Markdown, and
/// editable in place. **Transcript** is the verbatim record underneath it.
///
/// Both are kept because they fail differently. The model can drop or garble
/// something in the write-up, and when it does, the transcript is what makes
/// that recoverable — fix the word there, ask for a rewrite, and the notes are
/// rebuilt from the corrected text.
class NoteDetailScreen extends ConsumerStatefulWidget {
  final String noteId;
  const NoteDetailScreen({super.key, required this.noteId});

  @override
  ConsumerState<NoteDetailScreen> createState() => _NoteDetailScreenState();
}

class _NoteDetailScreenState extends ConsumerState<NoteDetailScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs = TabController(length: 2, vsync: this)
    // The edit action belongs to the Notes tab only, so the bar has to
    // rebuild when the tab changes.
    ..addListener(() {
      if (mounted) setState(() {});
    });

  final _notes = TextEditingController();
  final _transcript = TextEditingController();
  final _title = TextEditingController();
  final _notesFocus = FocusNode();

  Timer? _debounce;

  // Seeded per field, not once for the screen. Arriving straight from the
  // recorder means the note is still transcribing and BOTH texts are empty;
  // they land later, by poll. A single _seeded latch made that a data-loss
  // bug: the controllers stayed empty, and the first autosave — triggered by
  // something as innocent as editing the title — wrote those empty strings
  // back over the real transcript and notes.
  bool _titleSeeded = false;
  bool _transcriptSeeded = false;
  bool _notesSeeded = false;

  bool _editingNotes = false;
  bool _converting = false;
  bool _saving = false;

  @override
  void dispose() {
    _debounce?.cancel();
    _tabs.dispose();
    _notes.dispose();
    _transcript.dispose();
    _title.dispose();
    _notesFocus.dispose();
    super.dispose();
  }

  /// Fill each controller the first time real content exists for it.
  ///
  /// Each field latches independently and only on non-empty content, so a
  /// note opened mid-transcription picks up its text when it arrives, and a
  /// field the student is already typing in is never overwritten underneath
  /// them by a poll.
  void _seed(NoteModel note) {
    if (!_titleSeeded) {
      _title.text = note.title;
      _titleSeeded = true;
    }
    if (!_transcriptSeeded && (note.transcript ?? '').trim().isNotEmpty) {
      _transcript.text = note.transcript!;
      _transcriptSeeded = true;
    }
    if (!_notesSeeded && (note.notesMd ?? '').trim().isNotEmpty) {
      _notes.text = note.notesMd!;
      _notesSeeded = true;
    }
  }

  /// Autosave, debounced. Correcting drug names is a lot of small edits; one
  /// write per keystroke would be absurd, and a Save button they can forget to
  /// press would lose the work.
  void _scheduleSave() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 900), _saveNow);
  }

  Future<void> _saveNow() async {
    if (!mounted) return;
    setState(() => _saving = true);
    try {
      await ref.read(notesProvider.notifier).save(
            widget.noteId,
            title: _title.text.trim().isEmpty ? null : _title.text.trim(),
            // Only ever send a field that has actually been loaded. An unseeded
            // controller holds '' because the server has not sent anything
            // yet — not because the student cleared it.
            transcript: _transcriptSeeded ? _transcript.text : null,
            notesMd: _notesSeeded ? _notes.text : null,
          );
    } catch (e) {
      if (mounted) _snack(friendlyError(e, context: 'note save'));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _rewrite(NoteModel note) async {
    if (note.notesEdited) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Rewrite these notes?'),
          content: const Text(
            'Your edits to the notes will be replaced by a fresh write-up of '
            'the transcript. The transcript itself is untouched.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Keep mine'),
            ),
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('Rewrite'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
    }

    // Flush first, or the rewrite reads a transcript the server has not seen.
    _debounce?.cancel();
    await _saveNow();
    if (!mounted) return;

    setState(() => _editingNotes = false);
    ref.read(notesProvider.notifier).markRewriting(widget.noteId);
    // Unlatch just the notes, so the fresh write-up lands in the controller.
    // The transcript is untouched by a rewrite and must keep its edits.
    _notesSeeded = false;

    try {
      await NoteUploadService.rewriteNotes(widget.noteId);
      if (mounted) _tabs.animateTo(0);
    } catch (e) {
      if (mounted) _snack(friendlyError(e, context: 'note rewrite'));
    }
  }

  Future<void> _makeMaterial(NoteModel note) async {
    if (note.hasMaterial) {
      context.push('/materials/${note.materialId}');
      return;
    }

    if (!await UpgradeGuard.checkUploadQuota(context, ref)) return;
    if (!mounted) return;

    _debounce?.cancel();
    setState(() => _converting = true);
    try {
      await _saveNow();
      final materialId = await NoteUploadService.toMaterial(
        widget.noteId,
        title: _title.text.trim().isEmpty ? null : _title.text.trim(),
      );
      ref.read(notesProvider.notifier).markConverted(widget.noteId, materialId);
      if (!mounted) return;
      context.push('/materials/$materialId?prompt=process');
    } on UpgradeRequiredException catch (e) {
      if (!mounted) return;
      await UpgradeGuard.handleBackendUpgradeError(
        context,
        ref,
        reason: e.reason,
        message: e.message,
      );
    } catch (e) {
      if (mounted) _snack(friendlyError(e, context: 'note to material'));
    } finally {
      if (mounted) setState(() => _converting = false);
    }
  }

  void _snack(String message) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final note = ref.watch(noteDetailProvider(widget.noteId));

    if (note == null) {
      return Scaffold(
        backgroundColor: AppColors.background,
        appBar: AppBar(leading: const _BackButton()),
        body: const Center(child: CircularProgressIndicator()),
      );
    }

    _seed(note);

    if (note.hasError) {
      return Scaffold(
        backgroundColor: AppColors.background,
        appBar: AppBar(leading: const _BackButton()),
        body: SafeArea(child: _FailedBody(note: note)),
      );
    }

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        leading: const _BackButton(),
        title: Text(note.lengthLabel, style: AppTextStyles.labelLarge),
        actions: [
          if (_saving)
            const Padding(
              padding: EdgeInsets.only(right: 8),
              child: Center(
                child: SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              ),
            ),
          // Edit lives here rather than on a floating button: the Notes tab
          // is a reading surface, and a FAB parked over the text is in the way
          // of the thing you came to read.
          if (_tabs.index == 0 && note.hasNotes)
            IconButton(
              tooltip: _editingNotes ? 'Done' : 'Edit',
              icon: Icon(_editingNotes
                  ? Icons.check_rounded
                  : Icons.edit_outlined),
              onPressed: () {
                if (_editingNotes) {
                  _notesFocus.unfocus();
                  setState(() => _editingNotes = false);
                  _debounce?.cancel();
                  _saveNow();
                } else {
                  setState(() => _editingNotes = true);
                  _notesFocus.requestFocus();
                }
              },
            ),
          PopupMenuButton<String>(
            onSelected: (value) {
              if (value == 'rewrite') _rewrite(note);
              if (value == 'delete') _confirmDelete(note);
            },
            itemBuilder: (_) => [
              PopupMenuItem(
                value: 'rewrite',
                enabled: !note.notesPending,
                child: const Text('Rewrite notes from transcript'),
              ),
              const PopupMenuItem(value: 'delete', child: Text('Delete')),
            ],
          ),
        ],
        bottom: TabBar(
          controller: _tabs,
          labelColor: AppColors.primary,
          unselectedLabelColor: AppColors.textSecondary,
          indicatorColor: AppColors.primary,
          labelStyle: AppTextStyles.labelLarge,
          tabs: const [Tab(text: 'Notes'), Tab(text: 'Transcript')],
        ),
      ),
      body: SafeArea(
        child: Column(
          children: [
            _TitleField(controller: _title, onChanged: _scheduleSave),
            Expanded(
              child: TabBarView(
                controller: _tabs,
                children: [
                  _NotesTab(
                    note: note,
                    controller: _notes,
                    focusNode: _notesFocus,
                    editing: _editingNotes,
                    converting: _converting,
                    onChanged: _scheduleSave,
                    onRewrite: () => _rewrite(note),
                    onMakeMaterial: () => _makeMaterial(note),
                  ),
                  _TranscriptTab(
                    note: note,
                    controller: _transcript,
                    onChanged: _scheduleSave,
                    onRewrite: () => _rewrite(note),
                  ),
                ],
              ),
            ),
            if (_editingNotes) MarkdownToolbar(controller: _notes),
          ],
        ),
      ),
    );
  }

  Future<void> _confirmDelete(NoteModel note) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete this note?'),
        content: const Text('The notes and the transcript both go for good.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: TextButton.styleFrom(foregroundColor: AppColors.error),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await ref.read(notesProvider.notifier).delete(note.id);
    if (mounted) context.popOr(AppRoutes.notes);
  }
}

// ── Tabs ─────────────────────────────────────────────────────────────────────

class _NotesTab extends StatelessWidget {
  final NoteModel note;
  final TextEditingController controller;
  final FocusNode focusNode;
  final bool editing;
  final bool converting;
  final VoidCallback onChanged;
  final VoidCallback onRewrite;
  final VoidCallback onMakeMaterial;

  const _NotesTab({
    required this.note,
    required this.controller,
    required this.focusNode,
    required this.editing,
    required this.converting,
    required this.onChanged,
    required this.onRewrite,
    required this.onMakeMaterial,
  });

  @override
  Widget build(BuildContext context) {
    // Two different waits, and saying the wrong one is worse than saying
    // nothing: while the audio is still being transcribed there is no
    // transcript to go and read, so offering it would send the student to an
    // empty tab.
    if (note.status == NoteStatus.transcribing) {
      return const _Waiting(
        title: 'Transcribing your recording…',
        body: 'Turning the audio into text. You can close the app — this keeps '
            'going, and we\'ll let you know when your notes are ready.',
      );
    }

    if (note.notesPending && !note.hasNotes) {
      return const _Waiting(
        title: 'Writing up your notes…',
        body: 'Tidying the transcript into headings and bullets. This usually '
            'takes a few seconds — the transcript is ready now if you want it.',
      );
    }

    if (!note.hasNotes) {
      return _Waiting(
        icon: Icons.refresh_rounded,
        title: "Couldn't write these up",
        body: 'The transcript is safe. Try again — it usually works second '
            'time.',
        action: ExamSaverButton(
          label: 'Try again',
          variant: ExamSaverButtonVariant.outline,
          fullWidth: false,
          onTap: onRewrite,
        ),
      );
    }

    if (editing) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
        children: [
          TextField(
            controller: controller,
            focusNode: focusNode,
            onChanged: (_) => onChanged(),
            maxLines: null,
            style: AppTextStyles.bodyLarge,
            decoration: const InputDecoration(
              border: InputBorder.none,
              contentPadding: EdgeInsets.zero,
              hintText: 'Your notes',
            ),
          ),
        ],
      );
    }

    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
      children: [
        MarkdownContent(note.notesMd!),
        const SizedBox(height: 20),
        const _Provenance(),
        const SizedBox(height: 24),
        // Inline rather than pinned to the bottom of the screen. This screen
        // already sits above the app's own nav bar, and a second full-width
        // bar stacked on it was both cramped and — because ExamSaverButton
        // centres its content with no fixed height — able to expand into the
        // whole body when Scaffold handed it bounded constraints.
        ExamSaverButton(
          label: note.hasMaterial
              ? 'Open study material'
              : 'Make questions from this',
          icon: note.hasMaterial
              ? Icons.auto_stories_rounded
              : Icons.auto_awesome_rounded,
          loading: converting,
          onTap: onMakeMaterial,
        ),
      ],
    );
  }
}

class _TranscriptTab extends StatelessWidget {
  final NoteModel note;
  final TextEditingController controller;
  final VoidCallback onChanged;
  final VoidCallback onRewrite;

  const _TranscriptTab({
    required this.note,
    required this.controller,
    required this.onChanged,
    required this.onRewrite,
  });

  @override
  Widget build(BuildContext context) {
    if (note.status == NoteStatus.transcribing) {
      return const _Waiting(
        title: 'Transcribing your recording…',
        body: 'The transcript appears here as soon as it is done.',
      );
    }

    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
      children: [
        if ((note.speakerCount ?? 1) > 1)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(
              '${note.speakerCount} speakers detected',
              style:
                  AppTextStyles.caption.copyWith(color: AppColors.textMuted),
            ),
          ),
        const _EditHint(),
        const SizedBox(height: 12),
        TextField(
          controller: controller,
          onChanged: (_) => onChanged(),
          maxLines: null,
          style: AppTextStyles.bodyLarge,
          decoration: const InputDecoration(
            border: InputBorder.none,
            contentPadding: EdgeInsets.zero,
            hintText: 'Transcript',
          ),
        ),
        const SizedBox(height: 20),
        ExamSaverButton(
          label: 'Rewrite notes from this',
          icon: Icons.auto_fix_high_rounded,
          variant: ExamSaverButtonVariant.outline,
          loading: note.notesPending,
          onTap: onRewrite,
        ),
      ],
    );
  }
}

// ── Pieces ───────────────────────────────────────────────────────────────────

class _TitleField extends StatelessWidget {
  final TextEditingController controller;
  final VoidCallback onChanged;

  const _TitleField({required this.controller, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
      child: TextField(
        controller: controller,
        onChanged: (_) => onChanged(),
        style: AppTextStyles.headingMedium,
        decoration: const InputDecoration(
          border: InputBorder.none,
          isDense: true,
          contentPadding: EdgeInsets.zero,
          hintText: 'Recording',
        ),
      ),
    );
  }
}

class _EditHint extends StatelessWidget {
  const _EditHint();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.surfaceVariant,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          const Icon(Icons.edit_note_rounded,
              size: 18, color: AppColors.textSecondary),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              'Fix a mis-heard drug name here, then rewrite the notes from it.',
              style: AppTextStyles.caption
                  .copyWith(color: AppColors.textSecondary),
            ),
          ),
        ],
      ),
    );
  }
}

/// Says where these notes came from.
///
/// A student revising at speed can forget these were written by a model from a
/// recording, and read a `[unclear]` gap or a mis-heard dose as fact.
class _Provenance extends StatelessWidget {
  const _Provenance();

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Icon(Icons.info_outline_rounded,
            size: 14, color: AppColors.textMuted),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            'Written up from your recording. Check anything that matters '
            'against the transcript.',
            style: AppTextStyles.caption.copyWith(color: AppColors.textMuted),
          ),
        ),
      ],
    );
  }
}

class _Waiting extends StatelessWidget {
  final IconData? icon;
  final String title;
  final String body;
  final Widget? action;

  const _Waiting({
    this.icon,
    required this.title,
    required this.body,
    this.action,
  });

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 40),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null)
              Icon(icon, size: 40, color: AppColors.textMuted)
            else
              const SizedBox(
                width: 28,
                height: 28,
                child: CircularProgressIndicator(strokeWidth: 2.5),
              ),
            const SizedBox(height: 20),
            Text(title,
                style: AppTextStyles.headingSmall,
                textAlign: TextAlign.center),
            const SizedBox(height: 8),
            Text(
              body,
              textAlign: TextAlign.center,
              style: AppTextStyles.bodySmall
                  .copyWith(color: AppColors.textSecondary),
            ),
            if (action != null) ...[
              const SizedBox(height: 20),
              action!,
            ],
          ],
        ),
      ),
    );
  }
}

class _FailedBody extends StatelessWidget {
  final NoteModel note;
  const _FailedBody({required this.note});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 40),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const Icon(Icons.error_outline_rounded,
              size: 48, color: AppColors.error),
          const SizedBox(height: 16),
          const Text("This one didn't transcribe",
              style: AppTextStyles.headingSmall, textAlign: TextAlign.center),
          const SizedBox(height: 8),
          Text(
            note.displayErrorMessage,
            textAlign: TextAlign.center,
            style: AppTextStyles.bodySmall
                .copyWith(color: AppColors.textSecondary),
          ),
          const SizedBox(height: 24),
          ExamSaverButton(
            label: 'Record another',
            variant: ExamSaverButtonVariant.outline,
            fullWidth: false,
            onTap: () => context.push(AppRoutes.recordNote),
          ),
        ],
      ),
    );
  }
}

class _BackButton extends StatelessWidget {
  const _BackButton();

  @override
  Widget build(BuildContext context) {
    return IconButton(
      icon: const Icon(Icons.arrow_back_rounded),
      // A note opened from a push notification has nothing beneath it.
      onPressed: () => context.popOr(AppRoutes.notes),
    );
  }
}
