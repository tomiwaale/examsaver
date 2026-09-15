import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/offline/offline_read.dart';
import '../../../core/offline/offline_store.dart';
import '../../auth/providers/auth_provider.dart';
import '../models/note_model.dart';

/// Cache key for the note list.
///
/// Metadata caching is open to everyone (`_canCacheMetadata`), not just
/// Premium — a student opening the app to check a transcript should not watch
/// a shimmer while the network answers something we already know.
const kNotesList = 'recordings';

const _columns =
    'id, title, status, transcript, transcript_edited, notes_md, notes_edited, '
    'notes_status, duration_seconds, declared_seconds, recorded_at, created_at, '
    'subject_id, material_id, speaker_count, error_message';

/// How often to re-read while something is still transcribing.
const _pollInterval = Duration(seconds: 3);

/// Transcription takes seconds, not minutes — but a queued Deepgram job behind
/// a redeploy can take longer, and the server's sweeper fails anything still
/// unfinished at 30 minutes.
const _pollTimeout = Duration(minutes: 30);

class NotesNotifier extends AsyncNotifier<List<NoteModel>> {
  bool _disposed = false;
  Timer? _poll;

  @override
  Future<List<NoteModel>> build() async {
    _disposed = false;
    ref.onDispose(() {
      _disposed = true;
      _poll?.cancel();
    });

    final user = ref.watch(currentUserProvider);
    if (user == null) return [];

    final read = _read(user.id);
    final cached = read.cached;

    if (cached == null) {
      final fresh = await read.fresh;
      _schedulePoll(fresh);
      return fresh;
    }

    // Paint what we know, correct it when the network lands.
    unawaited(read.fresh.then((notes) {
      if (_disposed) return;
      state = AsyncData(notes);
      _schedulePoll(notes);
    }, onError: (Object _) {}));

    _schedulePoll(cached);
    return cached;
  }

  ({List<NoteModel>? cached, Future<List<NoteModel>> fresh}) _read(String userId) {
    return cacheFirst(
      online: () async {
        final response = await Supabase.instance.client
            .from('notes')
            .select(_columns)
            .eq('user_id', userId)
            .order('created_at', ascending: false);

        await OfflineStore.putList(kNotesList, response as List);

        return [
          for (final row in response as List)
            NoteModel.fromJson(Map<String, dynamic>.from(row as Map)),
        ];
      },
      cached: () {
        final rows = OfflineStore.list(kNotesList);
        if (rows == null) return null;
        return [for (final row in rows) NoteModel.fromJson(row)];
      },
    );
  }

  /// Keep re-reading only while something is actually in flight.
  ///
  /// Same shape as the materials list: a transcript that lands while the
  /// student is looking at the list should appear without them pulling to
  /// refresh, but a settled list must not poll forever.
  void _schedulePoll(List<NoteModel> notes) {
    _poll?.cancel();
    if (_disposed) return;
    if (!notes.any(_stillWorking)) return;

    final deadline = DateTime.now().add(_pollTimeout);
    _poll = Timer.periodic(_pollInterval, (timer) async {
      if (_disposed || DateTime.now().isAfter(deadline)) {
        timer.cancel();
        return;
      }
      final user = ref.read(currentUserProvider);
      if (user == null) {
        timer.cancel();
        return;
      }
      try {
        final notes = await _read(user.id).fresh;
        if (_disposed) return;
        state = AsyncData(notes);
        if (!notes.any(_stillWorking)) {
          timer.cancel();
        }
      } catch (_) {
        // A failed poll is not worth showing: the list on screen is real.
      }
    });
  }

  /// Whether a note still has a server-side job running. Covers the write-up
  /// as well as the transcript: notes land after the note is already `ready`,
  /// so polling only on transcription would leave the Notes tab spinning until
  /// the student pulled to refresh.
  static bool _stillWorking(NoteModel n) =>
      n.status == NoteStatus.transcribing ||
      (n.status == NoteStatus.ready && n.notesPending);

  Future<void> refresh() async {
    final user = ref.read(currentUserProvider);
    if (user == null) return;
    final notes = await _read(user.id).fresh;
    if (_disposed) return;
    state = AsyncData(notes);
    _schedulePoll(notes);
  }

  /// Save an edited transcript or title.
  ///
  /// Written straight to PostgREST: the columns a student may change are
  /// enforced by the trigger in migration 105, so there is nothing for a
  /// server route to decide here.
  Future<void> save(
    String noteId, {
    String? title,
    String? transcript,
    String? notesMd,
  }) async {
    final patch = <String, dynamic>{
      if (title != null) 'title': title,
      if (transcript != null) 'transcript': transcript,
      if (notesMd != null) 'notes_md': notesMd,
    };
    if (patch.isEmpty) return;

    await Supabase.instance.client.from('notes').update(patch).eq('id', noteId);

    state = AsyncData([
      for (final note in state.valueOrNull ?? <NoteModel>[])
        if (note.id == noteId)
          note.copyWith(
            title: title,
            transcript: transcript,
            transcriptEdited: transcript != null ? true : null,
            notesMd: notesMd,
            notesEdited: notesMd != null ? true : null,
          )
        else
          note,
    ]);
  }

  /// Mark a note as awaiting a fresh write-up, so the tab shows progress
  /// immediately rather than after the next poll.
  void markRewriting(String noteId) {
    state = AsyncData([
      for (final note in state.valueOrNull ?? <NoteModel>[])
        if (note.id == noteId)
          note.copyWith(notesStatus: NotesStatus.pending)
        else
          note,
    ]);
    _schedulePoll(state.valueOrNull ?? const []);
  }

  Future<void> delete(String noteId) async {
    await Supabase.instance.client.from('notes').delete().eq('id', noteId);
    state = AsyncData([
      for (final note in state.valueOrNull ?? <NoteModel>[])
        if (note.id != noteId) note,
    ]);
  }

  /// Record that a note now has a material behind it, without a round trip.
  void markConverted(String noteId, String materialId) {
    state = AsyncData([
      for (final note in state.valueOrNull ?? <NoteModel>[])
        if (note.id == noteId) note.copyWith(materialId: materialId) else note,
    ]);
  }
}

final notesProvider =
    AsyncNotifierProvider<NotesNotifier, List<NoteModel>>(NotesNotifier.new);

/// One note, for the detail screen.
final noteDetailProvider =
    Provider.family<NoteModel?, String>((ref, noteId) {
  final notes = ref.watch(notesProvider).valueOrNull;
  if (notes == null) return null;
  for (final note in notes) {
    if (note.id == noteId) return note;
  }
  return null;
});
