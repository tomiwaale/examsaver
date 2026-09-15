import '../utils/note_duration.dart';

/// Where a recording is in its life.
///
/// The first three exist only on the device: they describe a recording the
/// server has never heard of, sitting in the upload queue. Everything from
/// [transcribing] on mirrors `notes.status` in the database.
enum NoteStatus {
  /// Recorded, waiting for a connection. Nothing has been sent.
  queued,

  /// Parts are going up right now.
  uploading,

  /// The server refused, or we gave up retrying. The audio is still on the
  /// device and the student decides what happens next.
  failed,

  transcribing,
  ready,
  error,
}

/// Where the written-up notes are.
///
/// Separate from [NoteStatus] on purpose: the transcript and the notes succeed
/// and fail independently, and a failed rewrite must leave a perfectly good
/// transcript alone.
enum NotesStatus { pending, ready, error }

class NoteModel {
  final String id;
  final String title;
  final NoteStatus status;

  /// Verbatim, speaker-separated. The durable record of what was said.
  final String? transcript;
  final bool transcriptEdited;

  /// The same content organised into headings and bullets — what the student
  /// opens by default and edits.
  final String? notesMd;
  final bool notesEdited;
  final NotesStatus notesStatus;

  /// What the provider actually billed. 0 until a transcript lands, so the
  /// list falls back to the declared length while a note is still in flight.
  final int durationSeconds;
  final int declaredSeconds;

  final DateTime recordedAt;
  final DateTime createdAt;
  final String? subjectId;

  /// Set once the student turns this into study material.
  final String? materialId;

  final int? speakerCount;
  final String? errorMessage;

  /// Only present on a device-side row: how far the upload has got.
  final double uploadProgress;

  const NoteModel({
    required this.id,
    required this.title,
    required this.status,
    this.transcript,
    this.transcriptEdited = false,
    this.notesMd,
    this.notesEdited = false,
    this.notesStatus = NotesStatus.pending,
    this.durationSeconds = 0,
    this.declaredSeconds = 0,
    required this.recordedAt,
    required this.createdAt,
    this.subjectId,
    this.materialId,
    this.speakerCount,
    this.errorMessage,
    this.uploadProgress = 0,
  });

  factory NoteModel.fromJson(Map<String, dynamic> json) {
    final createdAt = DateTime.parse(json['created_at'] as String).toLocal();
    return NoteModel(
      id: json['id'] as String,
      title: json['title'] as String? ?? 'Recording',
      status: _statusFrom(json['status'] as String?),
      transcript: json['transcript'] as String?,
      transcriptEdited: json['transcript_edited'] as bool? ?? false,
      notesMd: json['notes_md'] as String?,
      notesEdited: json['notes_edited'] as bool? ?? false,
      // Rows written before migration 106 have no column; treating them as
      // ready is what stops an old note showing a spinner that never ends.
      notesStatus: _notesStatusFrom(json['notes_status'] as String?),
      durationSeconds: json['duration_seconds'] as int? ?? 0,
      declaredSeconds: json['declared_seconds'] as int? ?? 0,
      recordedAt: json['recorded_at'] == null
          ? createdAt
          : DateTime.parse(json['recorded_at'] as String).toLocal(),
      createdAt: createdAt,
      subjectId: json['subject_id'] as String?,
      materialId: json['material_id'] as String?,
      speakerCount: json['speaker_count'] as int?,
      errorMessage: json['error_message'] as String?,
    );
  }

  static NotesStatus _notesStatusFrom(String? raw) {
    switch (raw) {
      case 'pending':
        return NotesStatus.pending;
      case 'error':
        return NotesStatus.error;
      default:
        return NotesStatus.ready;
    }
  }

  static NoteStatus _statusFrom(String? raw) {
    switch (raw) {
      case 'uploading':
        return NoteStatus.uploading;
      case 'transcribing':
        return NoteStatus.transcribing;
      case 'ready':
        return NoteStatus.ready;
      case 'error':
        return NoteStatus.error;
      default:
        // An unknown status is most likely a newer build's; treating it as
        // in-flight is the reading that keeps the row visible and harmless.
        return NoteStatus.transcribing;
    }
  }

  NoteModel copyWith({
    String? title,
    NoteStatus? status,
    String? transcript,
    bool? transcriptEdited,
    String? notesMd,
    bool? notesEdited,
    NotesStatus? notesStatus,
    int? durationSeconds,
    String? subjectId,
    String? materialId,
    String? errorMessage,
    double? uploadProgress,
  }) {
    return NoteModel(
      id: id,
      title: title ?? this.title,
      status: status ?? this.status,
      transcript: transcript ?? this.transcript,
      transcriptEdited: transcriptEdited ?? this.transcriptEdited,
      notesMd: notesMd ?? this.notesMd,
      notesEdited: notesEdited ?? this.notesEdited,
      notesStatus: notesStatus ?? this.notesStatus,
      durationSeconds: durationSeconds ?? this.durationSeconds,
      declaredSeconds: declaredSeconds,
      recordedAt: recordedAt,
      createdAt: createdAt,
      subjectId: subjectId ?? this.subjectId,
      materialId: materialId ?? this.materialId,
      speakerCount: speakerCount,
      errorMessage: errorMessage ?? this.errorMessage,
      uploadProgress: uploadProgress ?? this.uploadProgress,
    );
  }

  bool get isReady => status == NoteStatus.ready;
  bool get isPending =>
      status == NoteStatus.queued || status == NoteStatus.uploading;
  bool get isWorking => isPending || status == NoteStatus.transcribing;
  bool get hasError =>
      status == NoteStatus.error || status == NoteStatus.failed;
  bool get hasMaterial => materialId != null;

  bool get hasNotes => (notesMd ?? '').trim().isNotEmpty;
  bool get notesPending => notesStatus == NotesStatus.pending;
  bool get notesFailed => notesStatus == NotesStatus.error && !hasNotes;

  /// The provider's measurement once we have it, the device's claim before.
  int get bestKnownSeconds =>
      durationSeconds > 0 ? durationSeconds : declaredSeconds;

  String get lengthLabel => formatNoteLength(bestKnownSeconds);

  String get displayErrorMessage =>
      errorMessage?.trim().isNotEmpty == true
          ? errorMessage!.trim()
          : 'That recording could not be transcribed. Please try again.';

  /// One line describing where this note is, written for the list.
  String get statusLabel {
    switch (status) {
      case NoteStatus.queued:
        return 'Waiting for wifi';
      case NoteStatus.uploading:
        return 'Uploading… ${(uploadProgress * 100).round()}%';
      case NoteStatus.failed:
        return 'Upload failed';
      case NoteStatus.transcribing:
        return 'Transcribing…';
      case NoteStatus.ready:
        return lengthLabel;
      case NoteStatus.error:
        return 'Could not transcribe';
    }
  }
}
