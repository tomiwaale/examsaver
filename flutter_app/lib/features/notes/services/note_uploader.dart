/// Sending a recording to the server, in pieces.
///
/// Three calls: `/init` reserves the note and charges its declared minutes,
/// `/part` takes one chunk, `/complete` assembles and starts transcribing.
/// Chunked because a three-hour recording is ~43 MB, which no single request
/// survives through Railway's proxy — and because a drop on a weak connection
/// then costs one part rather than the whole recording.
///
/// `clientNoteId` is what makes a retry safe: the server keys the note on it
/// and hands back the one it already made, so a response lost on a flaky
/// connection cannot become a second transcription or a second charge.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io'
    if (dart.library.html) 'package:examsaver/core/stubs/io_stub.dart';

import 'package:http/http.dart' as http;

import '../../../core/constants/app_constants.dart';
import '../../../core/services/backend_auth.dart';
import '../../practice/providers/study_set_provider.dart'
    show UpgradeRequiredException, AiBusyException;
import '../utils/note_duration.dart';
import 'note_recorder.dart';

String get _base => '${AppConstants.apiBaseUrl}${AppConstants.apiVersion}/notes';

/// Chunk size. Matches `note_part_max_mb` on the backend.
const int kPartBytes = 5 * 1024 * 1024;

/// What one finished upload tells the caller.
class NoteUploadResult {
  final String noteId;

  /// True when the server recognised this recording and gave back the note it
  /// already had. Treated as success everywhere: the audio is on the server,
  /// which is the only thing the caller wanted.
  final bool duplicate;

  const NoteUploadResult({required this.noteId, this.duplicate = false});
}

/// A recording the server will never accept — out of minutes, too long, or
/// refused outright. Distinct from a network failure because the answer is
/// different: there is no point retrying, but the audio must be kept.
class NoteUploadRefused implements Exception {
  final String message;
  final String? reason;
  final String? requiredPlan;

  const NoteUploadRefused(this.message, {this.reason, this.requiredPlan});

  @override
  String toString() => message;
}

class NoteUploadService {
  /// Upload [handle], reporting 0..1 through [onProgress].
  ///
  /// [alreadySent] lets a resumed upload skip parts that already landed.
  static Future<NoteUploadResult> upload(
    RecordingHandle handle, {
    required String title,
    required DateTime recordedAt,
    String? subjectId,
    int alreadySent = 0,
    void Function(double progress)? onProgress,
  }) async {
    final totalParts = partCountForBytes(handle.byteSize, partBytes: kPartBytes);

    final init = await _init(
      clientNoteId: handle.clientNoteId,
      declaredSeconds: handle.duration.inSeconds,
      totalParts: totalParts,
      title: title,
      recordedAt: recordedAt,
      subjectId: subjectId,
    );

    final noteId = init['note_id'] as String;

    // A note the server already finished needs nothing more from us.
    final status = init['status'] as String?;
    if (status == 'ready' || status == 'transcribing') {
      onProgress?.call(1);
      return NoteUploadResult(noteId: noteId, duplicate: true);
    }

    // Resume from whichever is further along: what we remembered locally, or
    // what the server says it has.
    final serverHas = init['parts_received'] as int? ?? 0;
    var startAt = alreadySent > serverHas ? alreadySent : serverHas;
    if (startAt >= totalParts) startAt = 0; // counts disagree — send it all

    for (var index = startAt; index < totalParts; index++) {
      await _sendPart(noteId, handle, index);
      onProgress?.call((index + 1) / totalParts);
    }

    await _complete(noteId);
    onProgress?.call(1);
    return NoteUploadResult(noteId: noteId, duplicate: init['duplicate'] == true);
  }

  static Future<Map<String, dynamic>> _init({
    required String clientNoteId,
    required int declaredSeconds,
    required int totalParts,
    required String title,
    required DateTime recordedAt,
    String? subjectId,
  }) async {
    final response = await _send(
      () async => http.post(
        Uri.parse('$_base/init'),
        headers: await _headers(json: true),
        body: jsonEncode({
          'client_note_id': clientNoteId,
          'declared_seconds': declaredSeconds,
          'total_parts': totalParts,
          'title': title,
          'recorded_at': recordedAt.toUtc().toIso8601String(),
          if (subjectId != null) 'subject_id': subjectId,
        }),
      ),
      timeout: const Duration(seconds: 30),
    );
    return jsonDecode(response.body) as Map<String, dynamic>;
  }

  static Future<void> _sendPart(
    String noteId,
    RecordingHandle handle,
    int index,
  ) async {
    final chunk = await _chunk(handle, index);

    final request = http.MultipartRequest('POST', Uri.parse('$_base/$noteId/part'))
      ..headers.addAll(await _headers())
      ..fields['index'] = '$index'
      ..files.add(http.MultipartFile.fromBytes(
        'file',
        chunk,
        filename: 'part_$index',
      ));

    // Sized to the chunk rather than fixed: 5 MB on a 200 kbps connection is
    // over three minutes, and a flat 30-second ceiling would guarantee failure
    // exactly where this feature is meant to work.
    final timeout = Duration(seconds: 90 + (chunk.length ~/ 20000));

    final streamed = await request.send().timeout(timeout);
    final body = await streamed.stream.bytesToString();
    _raiseForStatus(streamed.statusCode, body);
  }

  /// Read one slice of the recording.
  ///
  /// Native recordings are read off disk a slice at a time so a 43 MB file is
  /// never fully resident; a web recording is already bytes in memory.
  static Future<List<int>> _chunk(RecordingHandle handle, int index) async {
    final start = index * kPartBytes;

    final bytes = handle.bytes;
    if (bytes != null) {
      final end = (start + kPartBytes).clamp(0, bytes.length);
      return bytes.sublist(start, end);
    }

    final path = handle.filePath;
    if (path == null) {
      throw StateError('Recording has neither bytes nor a file path.');
    }

    final file = File(path);
    final raf = await file.open();
    try {
      await raf.setPosition(start);
      final remaining = handle.byteSize - start;
      return await raf.read(remaining < kPartBytes ? remaining : kPartBytes);
    } finally {
      await raf.close();
    }
  }

  static Future<void> _complete(String noteId) async {
    final response = await _send(
      () async => http.post(
        Uri.parse('$_base/$noteId/complete'),
        headers: await _headers(json: true),
      ),
      timeout: const Duration(seconds: 60),
    );

    // The server names the parts it is missing so a resend can be narrow.
    if (response.statusCode == 409) {
      final body = jsonDecode(response.body) as Map<String, dynamic>;
      if (body['error'] == 'incomplete_upload') {
        throw StateError('Upload incomplete: parts ${body['missing_parts']}');
      }
    }
  }

  /// Ask the server to write the notes up again from the transcript.
  ///
  /// The result arrives asynchronously — this only kicks it off, and the list
  /// poll picks up the finished notes. Costs a cheap generation call and no
  /// recording minutes: the audio is long gone by this point.
  static Future<void> rewriteNotes(String noteId) async {
    await _send(
      () async => http.post(
        Uri.parse('$_base/$noteId/rewrite'),
        headers: await _headers(json: true),
      ),
      timeout: const Duration(seconds: 30),
    );
  }

  /// Convert a finished note into a study material.
  static Future<String> toMaterial(String noteId, {String? title}) async {
    final response = await _send(
      () async => http.post(
        Uri.parse('$_base/$noteId/to-material'),
        headers: await _headers(json: true),
        body: jsonEncode({if (title != null) 'title': title}),
      ),
      timeout: const Duration(seconds: 60),
    );
    final body = jsonDecode(response.body) as Map<String, dynamic>;
    return body['material_id'] as String;
  }

  static Future<Map<String, String>> _headers({bool json = false}) async {
    final token = await BackendAuth.accessToken();
    return {
      if (json) 'Content-Type': 'application/json',
      if (token != null) 'Authorization': 'Bearer $token',
    };
  }

  static Future<http.Response> _send(
    Future<http.Response> Function() call, {
    required Duration timeout,
  }) async {
    // `call` builds its headers through `_headers`, so a resend after a 401
    // picks up the refreshed token without being handed it.
    final response = await BackendAuth.send((_) => call().timeout(timeout));
    _raiseForStatus(response.statusCode, response.body);
    return response;
  }

  /// Map a status code onto the three answers the caller can act on: keep
  /// going, try again later, or stop and keep the audio.
  static void _raiseForStatus(int statusCode, String body) {
    if (statusCode == 200 || statusCode == 201) return;
    if (statusCode == 409) return; // handled by the caller that expects it

    if (statusCode == 402) {
      final detail = _detail(body);
      throw UpgradeRequiredException(
        reason: detail['reason'] as String? ?? 'note_minutes_limit',
        message: detail['message'] as String? ??
            'You are out of recording minutes this month.',
        requiredPlan: detail['required_plan'] as String? ?? 'standard',
      );
    }

    if (statusCode == 503) {
      throw AiBusyException(
        message: _detailString(body) ??
            'Transcription is busy right now. Your recording is saved.',
        retryAfterSeconds: 60,
      );
    }

    // 413 too long, 429 daily ceiling, 400 malformed: all permanent for this
    // recording. The audio stays on the device either way.
    if (statusCode == 413 || statusCode == 429 || statusCode == 400) {
      throw NoteUploadRefused(
        _detailString(body) ?? 'That recording could not be uploaded.',
      );
    }

    // Carry the body into the message. A bare status code means another
    // round trip through the user to find out what the server actually said.
    final detail = _detailString(body) ?? body.trim();
    throw Exception(
      'Upload failed ($statusCode)'
      '${detail.isEmpty ? '' : ': ${detail.substring(0, detail.length.clamp(0, 300))}'}',
    );
  }

  static Map<String, dynamic> _detail(String body) {
    try {
      final data = jsonDecode(body) as Map<String, dynamic>;
      final detail = data['detail'];
      if (detail is Map<String, dynamic>) return detail;
    } catch (_) {
      // Never surface a raw body to the user.
    }
    return const {};
  }

  static String? _detailString(String body) {
    try {
      final data = jsonDecode(body) as Map<String, dynamic>;
      final detail = data['detail'];
      if (detail is String) return detail;
      if (detail is Map && detail['message'] is String) {
        return detail['message'] as String;
      }
    } catch (_) {
      // Fall through to the caller's default copy.
    }
    return null;
  }
}
