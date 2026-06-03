import 'package:flutter/material.dart';

class SubjectModel {
  final String id;
  final String name;
  final String colorHex;
  final DateTime createdAt;

  const SubjectModel({
    required this.id,
    required this.name,
    required this.colorHex,
    required this.createdAt,
  });

  factory SubjectModel.fromJson(Map<String, dynamic> json) {
    return SubjectModel(
      id: json['id'] as String,
      name: json['name'] as String,
      colorHex: (json['color_hex'] as String?) ?? '#4B50C8',
      createdAt: DateTime.parse(json['created_at'] as String),
    );
  }

  Color get color {
    final hex = colorHex.replaceFirst('#', '');
    return Color(int.parse('FF$hex', radix: 16));
  }
}
