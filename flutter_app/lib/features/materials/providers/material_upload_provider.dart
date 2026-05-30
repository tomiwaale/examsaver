import 'dart:convert';
import 'dart:io'
    if (dart.library.html) 'package:examsaver/core/stubs/io_stub.dart';
import 'dart:typed_data';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/constants/app_constants.dart';
import '../../auth/providers/auth_provider.dart';
import 'materials_provider.dart';

// How often to poll Supabase for processing status.
const _pollInterval = Duration(seconds: 2);
// Handwritten scanned PDFs can take several minutes to OCR on CPU.
const _pollTimeout = Duration(minutes: 12);

class MaterialUploadState {
  final bool isUploading;
  final bool isSuccess;
  final String? materialId;
  final String? error;

  /// null  = not a plan error
  /// non-null = 402 detail map from backend {reason, message, required_plan}
  final Map<String, dynamic>? upgradeRequired;
  final double progress;
  final String statusLabel;
  final String processingStatus;

  const MaterialUploadState({
    this.isUploading = false,
    this.isSuccess = false,
    this.materialId,
    this.error,
    this.upgradeRequired,
    this.progress = 0.0,
    this.statusLabel = '',
    this.processingStatus = '',
  });

  MaterialUploadState copyWith({
    bool? isUploading,
    bool? isSuccess,
    String? materialId,
    String? error,
    Map<String, dynamic>? upgradeRequired,
    double? progress,
    String? statusLabel,
    String? processingStatus,
  }) {
    return MaterialUploadState(
      isUploading: isUploading ?? this.isUploading,
      isSuccess: isSuccess ?? this.isSuccess,
      materialId: materialId ?? this.materialId,
      error: error,
      upgradeRequired: upgradeRequired,
      progress: progress ?? this.progress,
      statusLabel: statusLabel ?? this.statusLabel,
      processingStatus: processingStatus ?? this.processingStatus,
    );
  }
}

class MaterialUploadNotifier extends StateNotifier<MaterialUploadState> {
  final Ref _ref;
  bool _cancelled = false;

  MaterialUploadNotifier(this._ref) : super(const MaterialUploadState());

  Future<void> uploadFile(File file, String title) async {
    final user = _ref.read(currentUserProvider);
    if (user == null) {
      state = state.copyWith(error: 'Not logged in.', isUploading: false);
      return;
    }

    _cancelled = false;
    state = const MaterialUploadState(
      isUploading: true,
      progress: 0.1,
      statusLabel: 'Preparing upload…',
      processingStatus: 'preparing',
    );

    try {
      final session = Supabase.instance.client.auth.currentSession;
      if (session == null) {
        _fail('Session expired. Please log in again.');
        return;
      }

      // ── 1. Upload file to backend ─────────────────────────────────────────
      final uri = Uri.parse(
          '${AppConstants.apiBaseUrl}${AppConstants.apiVersion}/documents/upload');
      final request = http.MultipartRequest('POST', uri)
        ..headers['Authorization'] = 'Bearer ${session.accessToken}'
        ..fields['title'] = title
        ..files.add(await http.MultipartFile.fromPath('file', file.path));

      _setProgress(0.35, 'Uploading file…', processingStatus: 'uploading');
      final streamed = await request.send();
      final body = await streamed.stream.bytesToString();

      // ── Handle 402 upgrade required ──────────────────────────────────────
      if (streamed.statusCode == 402) {
        final detail = _parse402(body);
        if (!_cancelled) {
          state = MaterialUploadState(
            isUploading: false,
            upgradeRequired: detail,
          );
        }
        return;
      }

      if (streamed.statusCode != 200 && streamed.statusCode != 201) {
        _fail('Upload failed (${streamed.statusCode}):\n$body');
        return;
      }

      // ── 2. Parse material_id from response ───────────────────────────────
      final Map<String, dynamic> json =
          jsonDecode(body) as Map<String, dynamic>;
      final materialId = json['material_id'] as String?;
      if (materialId == null) {
        _fail('Server returned no material ID.');
        return;
      }

      _setProgress(0.5, 'Upload complete — processing…',
          processingStatus: 'processing');

      // ── 3. Poll Supabase until status is ready / error ───────────────────
      final deadline = DateTime.now().add(_pollTimeout);
      var processingPollCount = 0;
      var embeddingPollCount = 0;

      while (!_cancelled) {
        await Future.delayed(_pollInterval);

        if (_cancelled) break;
        if (DateTime.now().isAfter(deadline)) {
          _fail('Processing timed out. The file may still be processing — '
              'check your materials list.');
          return;
        }

        final row = await Supabase.instance.client
            .from('materials')
            .select('status, error_message')
            .eq('id', materialId)
            .single();

        final status = (row)['status'] as String?;
        final errorMessage = (row)['error_message'] as String?;

        if (status == 'processing') {
          processingPollCount += 1;
          embeddingPollCount = 0;
          _setProgress(
            _processingProgressForPoll(processingPollCount),
            _processingLabelForPoll(processingPollCount),
            processingStatus: 'processing',
          );
          continue;
        }

        if (status == 'embedding') {
          embeddingPollCount += 1;
          _setProgress(
            _embeddingProgressForPoll(embeddingPollCount),
            _embeddingLabelForPoll(embeddingPollCount),
            processingStatus: 'embedding',
          );
          continue;
        }

        if (status == 'ready') {
          if (!_cancelled) {
            _ref.invalidate(materialsProvider);
            state = MaterialUploadState(
              isUploading: false,
              isSuccess: true,
              materialId: materialId,
              progress: 1.0,
              statusLabel: 'Done!',
              processingStatus: 'ready',
            );
          }
          return;
        }

        if (status == 'error') {
          _fail(
            (errorMessage != null && errorMessage.trim().isNotEmpty)
                ? errorMessage.trim()
                : 'Processing failed. Try uploading the file again.',
          );
          return;
        }
      }
    } catch (e) {
      _fail('Error: $e\nEnsure the backend is running.');
    }
  }

  /// Upload raw bytes (used on web where dart:io File paths are unavailable).
  Future<void> uploadBytes(Uint8List bytes, String filename) async {
    final user = _ref.read(currentUserProvider);
    if (user == null) {
      state = state.copyWith(error: 'Not logged in.', isUploading: false);
      return;
    }

    _cancelled = false;
    state = const MaterialUploadState(
      isUploading: true,
      progress: 0.1,
      statusLabel: 'Preparing upload…',
      processingStatus: 'preparing',
    );

    try {
      final session = Supabase.instance.client.auth.currentSession;
      if (session == null) {
        _fail('Session expired. Please log in again.');
        return;
      }

      final uri = Uri.parse(
          '${AppConstants.apiBaseUrl}${AppConstants.apiVersion}/documents/upload');
      final request = http.MultipartRequest('POST', uri)
        ..headers['Authorization'] = 'Bearer ${session.accessToken}'
        ..fields['title'] = filename
        ..files.add(
            http.MultipartFile.fromBytes('file', bytes, filename: filename));

      _setProgress(0.35, 'Uploading file…', processingStatus: 'uploading');
      final streamed = await request.send();
      final body = await streamed.stream.bytesToString();

      if (streamed.statusCode == 402) {
        final detail = _parse402(body);
        if (!_cancelled) {
          state =
              MaterialUploadState(isUploading: false, upgradeRequired: detail);
        }
        return;
      }

      if (streamed.statusCode != 200 && streamed.statusCode != 201) {
        _fail('Upload failed (${streamed.statusCode}):\n$body');
        return;
      }

      final Map<String, dynamic> json =
          jsonDecode(body) as Map<String, dynamic>;
      final materialId = json['material_id'] as String?;
      if (materialId == null) {
        _fail('Server returned no material ID.');
        return;
      }

      _setProgress(0.5, 'Upload complete — processing…',
          processingStatus: 'processing');

      final deadline = DateTime.now().add(_pollTimeout);
      var processingPollCount = 0;
      var embeddingPollCount = 0;

      while (!_cancelled) {
        await Future.delayed(_pollInterval);
        if (_cancelled) break;
        if (DateTime.now().isAfter(deadline)) {
          _fail('Processing timed out. The file may still be processing — '
              'check your materials list.');
          return;
        }

        final row = await Supabase.instance.client
            .from('materials')
            .select('status, error_message')
            .eq('id', materialId)
            .single();

        final status = (row)['status'] as String?;
        final errorMessage = (row)['error_message'] as String?;

        if (status == 'processing') {
          processingPollCount += 1;
          embeddingPollCount = 0;
          _setProgress(
            _processingProgressForPoll(processingPollCount),
            _processingLabelForPoll(processingPollCount),
            processingStatus: 'processing',
          );
          continue;
        }

        if (status == 'embedding') {
          embeddingPollCount += 1;
          _setProgress(
            _embeddingProgressForPoll(embeddingPollCount),
            _embeddingLabelForPoll(embeddingPollCount),
            processingStatus: 'embedding',
          );
          continue;
        }

        if (status == 'ready') {
          if (!_cancelled) {
            _ref.invalidate(materialsProvider);
            state = MaterialUploadState(
              isUploading: false,
              isSuccess: true,
              materialId: materialId,
              progress: 1.0,
              statusLabel: 'Done!',
              processingStatus: 'ready',
            );
          }
          return;
        }

        if (status == 'error') {
          _fail(
            (errorMessage != null && errorMessage.trim().isNotEmpty)
                ? errorMessage.trim()
                : 'Processing failed. Try uploading the file again.',
          );
          return;
        }
      }
    } catch (e) {
      _fail('Error: $e\nEnsure the backend is running.');
    }
  }

  void reset() {
    _cancelled = true;
    state = const MaterialUploadState();
  }

  void _setProgress(double progress, String label, {String? processingStatus}) {
    if (!_cancelled) {
      state = state.copyWith(
        progress: progress,
        statusLabel: label,
        processingStatus: processingStatus,
      );
    }
  }

  void _fail(String message) {
    if (!_cancelled) {
      state = state.copyWith(error: message, isUploading: false);
    }
  }

  double _processingProgressForPoll(int pollCount) {
    final progress = 0.6 + (pollCount * 0.015);
    return progress > 0.78 ? 0.78 : progress;
  }

  String _processingLabelForPoll(int pollCount) {
    if (pollCount >= 12) {
      return 'Still extracting text — scanned documents can take a few minutes…';
    }
    if (pollCount >= 4) {
      return 'Reading scanned pages…';
    }
    return 'Extracting text…';
  }

  double _embeddingProgressForPoll(int pollCount) {
    final progress = 0.8 + (pollCount * 0.02);
    return progress > 0.95 ? 0.95 : progress;
  }

  String _embeddingLabelForPoll(int pollCount) {
    if (pollCount >= 6) {
      return 'Building search index… Almost there.';
    }
    return 'Building search index…';
  }

  /// Parse a 402 response body into the detail map.
  static Map<String, dynamic> _parse402(String body) {
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map<String, dynamic>) {
        final detail = decoded['detail'];
        if (detail is Map<String, dynamic>) return detail;
      }
    } catch (_) {}
    return {'reason': 'generic', 'message': 'Upgrade required.'};
  }
}

final materialUploadProvider =
    StateNotifierProvider<MaterialUploadNotifier, MaterialUploadState>(
        (ref) => MaterialUploadNotifier(ref));
