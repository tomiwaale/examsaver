class MaterialModel {
  final String id;
  final String title;
  final String status;
  final String? fileName;
  final String? errorMessage;
  final String? rawText;
  final DateTime createdAt;
  final DateTime? examDate;
  final String? subjectId;

  /// 'upload' (file, pasted text, voice note) or 'topic' (typed into the
  /// quick-quiz sheet, with no source document behind it).
  final String source;

  const MaterialModel({
    required this.id,
    required this.title,
    required this.status,
    this.fileName,
    this.errorMessage,
    this.rawText,
    required this.createdAt,
    this.examDate,
    this.subjectId,
    this.source = 'upload',
  });

  factory MaterialModel.fromJson(Map<String, dynamic> json) {
    return MaterialModel(
      id: json['id'] as String,
      title: json['title'] as String,
      status: json['status'] as String,
      fileName: json['file_name'] as String?,
      errorMessage: json['error_message'] as String?,
      rawText: json['raw_text'] as String?,
      createdAt: DateTime.parse(json['created_at'] as String),
      examDate: json['exam_date'] == null
          ? null
          : DateTime.parse(json['exam_date'] as String).toLocal(),
      subjectId: json['subject_id'] as String?,
      // Rows created before migration 075 have no source column.
      source: json['source'] as String? ?? 'upload',
    );
  }

  MaterialModel copyWith({
    DateTime? examDate,
    bool clearExamDate = false,
    String? subjectId,
    bool clearSubjectId = false,
  }) {
    return MaterialModel(
      id: id,
      title: title,
      status: status,
      fileName: fileName,
      errorMessage: errorMessage,
      rawText: rawText,
      createdAt: createdAt,
      examDate: clearExamDate ? null : (examDate ?? this.examDate),
      subjectId: clearSubjectId ? null : (subjectId ?? this.subjectId),
      source: source,
    );
  }

  String get fileExtension {
    final name = fileName ?? title;
    final parts = name.split('.');
    return parts.length > 1 ? parts.last.toLowerCase() : '';
  }

  bool get isPdf => fileExtension == 'pdf';
  bool get isImage => ['png', 'jpg', 'jpeg'].contains(fileExtension);
  bool get isTopic => source == 'topic';
  bool get isReady => status == 'ready';
  bool get isProcessing => status == 'processing' || status == 'embedding';
  bool get hasError => status == 'error';
  String get displayErrorMessage => errorMessage?.trim().isNotEmpty == true
      ? errorMessage!.trim()
      : 'Processing failed. Try uploading the file again.';
}
