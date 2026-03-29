class MaterialModel {
  final String id;
  final String title;
  final String status;
  final String? fileName;
  final DateTime createdAt;

  const MaterialModel({
    required this.id,
    required this.title,
    required this.status,
    this.fileName,
    required this.createdAt,
  });

  factory MaterialModel.fromJson(Map<String, dynamic> json) {
    return MaterialModel(
      id: json['id'] as String,
      title: json['title'] as String,
      status: json['status'] as String,
      fileName: json['file_name'] as String?,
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
}
