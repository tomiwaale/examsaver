class MaterialModel {
  final String id;
  final String title;
  final String status;
  final String? fileName;
  final String? errorMessage;
  final String? rawText;
  final DateTime createdAt;

  const MaterialModel({
    required this.id,
    required this.title,
    required this.status,
    this.fileName,
    this.errorMessage,
    this.rawText,
    required this.createdAt,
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
    );
  }

  String get fileExtension {
    final name = fileName ?? title;
    final parts = name.split('.');
    return parts.length > 1 ? parts.last.toLowerCase() : '';
  }

  bool get isPdf => fileExtension == 'pdf';
  bool get isImage => ['png', 'jpg', 'jpeg'].contains(fileExtension);
  bool get isReady => status == 'ready';
  bool get isProcessing => status == 'processing' || status == 'embedding';
  bool get hasError => status == 'error';
  String get displayErrorMessage => errorMessage?.trim().isNotEmpty == true
      ? errorMessage!.trim()
      : 'Processing failed. Try uploading the file again.';
}
