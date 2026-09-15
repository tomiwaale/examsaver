import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:timeago/timeago.dart' as timeago;

import '../../../core/router/app_router.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text_styles.dart';
import '../../../shared/widgets/examsaver_button.dart';
import '../../../shared/widgets/fade_slide_in.dart';
import '../../../shared/widgets/skeleton.dart';
import '../models/note_model.dart';
import '../providers/notes_provider.dart';

/// The notes list as its own screen.
///
/// Kept alongside the embedded [NotesListView] because a note-ready push
/// notification opens `/materials/notes/:id`, and that needs something to pop
/// back to that is not the Materials tab's internal tab state.
class NotesListScreen extends ConsumerWidget {
  const NotesListScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: const Text('My Notes'),
        actions: [
          IconButton(
            tooltip: 'Record',
            onPressed: () => context.push(AppRoutes.recordNote),
            icon: const Icon(Icons.mic_rounded),
          ),
        ],
      ),
      body: const SafeArea(child: NotesListView()),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => context.push(AppRoutes.recordNote),
        backgroundColor: AppColors.primary,
        foregroundColor: Colors.white,
        icon: const Icon(Icons.mic_rounded),
        label: const Text('Record'),
      ),
    );
  }
}

/// The list itself, with no chrome of its own, so it can also sit inside the
/// Materials tab next to Documents.
class NotesListView extends ConsumerWidget {
  const NotesListView({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final notes = ref.watch(notesProvider);

    return RefreshIndicator(
      color: AppColors.primary,
      onRefresh: () => ref.read(notesProvider.notifier).refresh(),
      child: notes.when(
        loading: () => const SkeletonList(),
        error: (e, _) => const _Empty(
          icon: Icons.cloud_off_rounded,
          title: "Couldn't load your notes",
          body: 'Pull down to try again.',
        ),
        data: (items) {
          if (items.isEmpty) {
            return ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              children: const [
                SizedBox(height: 60),
                _Empty(
                  icon: Icons.mic_none_rounded,
                  title: 'No recordings yet',
                  body: 'Record a lecture or a ward round and we\'ll '
                      'transcribe it, so you can read it back and turn it '
                      'into questions.',
                ),
                SizedBox(height: 24),
                Padding(
                  padding: EdgeInsets.symmetric(horizontal: 40),
                  child: _RecordButton(),
                ),
              ],
            );
          }
          // The list carries its own Record button because it is embedded in
          // the Materials tab, which has no FAB of its own — without it there
          // is no way to start a recording from the tab that shows them.
          return ListView.separated(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
            itemCount: items.length + 1,
            separatorBuilder: (_, __) => const SizedBox(height: 12),
            itemBuilder: (context, i) {
              if (i == 0) return const _RecordButton();
              return FadeSlideIn(
                delay: Duration(milliseconds: 30 * (i - 1)),
                child: _NoteTile(note: items[i - 1]),
              );
            },
          );
        },
      ),
    );
  }
}

class _RecordButton extends StatelessWidget {
  const _RecordButton();

  @override
  Widget build(BuildContext context) {
    return ExamSaverButton(
      label: 'Record',
      icon: Icons.mic_rounded,
      variant: ExamSaverButtonVariant.outline,
      onTap: () => context.push(AppRoutes.recordNote),
    );
  }
}

class _NoteTile extends StatelessWidget {
  final NoteModel note;
  const _NoteTile({required this.note});

  @override
  Widget build(BuildContext context) {
    final (Color tint, IconData icon) = switch (note.status) {
      NoteStatus.ready => (AppColors.success, Icons.description_rounded),
      NoteStatus.transcribing => (AppColors.info, Icons.graphic_eq_rounded),
      NoteStatus.queued => (AppColors.textMuted, Icons.schedule_rounded),
      NoteStatus.uploading => (AppColors.primary, Icons.cloud_upload_rounded),
      NoteStatus.failed || NoteStatus.error => (
          AppColors.error,
          Icons.error_outline_rounded,
        ),
    };

    return Material(
      color: AppColors.surface,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: note.isReady || note.hasError
            ? () => context.push('${AppRoutes.notes}/${note.id}')
            : null,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: tint.withValues(alpha: 0.10),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(icon, color: tint, size: 22),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      note.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyles.labelLarge,
                    ),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        Text(
                          note.statusLabel,
                          style: AppTextStyles.caption.copyWith(color: tint),
                        ),
                        Text(
                          '  ·  ${timeago.format(note.recordedAt)}',
                          style: AppTextStyles.caption
                              .copyWith(color: AppColors.textMuted),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              if (note.hasMaterial)
                const Icon(Icons.auto_stories_rounded,
                    size: 18, color: AppColors.textMuted),
              if (note.isReady || note.hasError)
                const Icon(Icons.chevron_right_rounded,
                    color: AppColors.textMuted),
            ],
          ),
        ),
      ),
    );
  }
}

class _Empty extends StatelessWidget {
  final IconData icon;
  final String title;
  final String body;

  const _Empty({required this.icon, required this.title, required this.body});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 40),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(icon, size: 48, color: AppColors.textMuted),
          const SizedBox(height: 16),
          Text(title, style: AppTextStyles.headingSmall),
          const SizedBox(height: 8),
          Text(
            body,
            textAlign: TextAlign.center,
            style: AppTextStyles.bodySmall
                .copyWith(color: AppColors.textSecondary),
          ),
        ],
      ),
    );
  }
}
