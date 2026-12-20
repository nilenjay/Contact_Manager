import 'package:flutter/foundation.dart';

@immutable
class Contact {
  const Contact({
    required this.id,
    this.remoteId,
    this.firstName = '',
    this.lastName = '',
    this.email,
    this.phone,
    this.imageUrl,
    this.isLocallyCreated = false,
    this.createdAt,
    this.updatedAt,
  });

  final String id;
  final int? remoteId;
  final String firstName;
  final String lastName;
  final String? email;
  final String? phone;
  final String? imageUrl;
  final bool isLocallyCreated;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  String get fullName {
    final first = firstName.trim();
    final last = lastName.trim();

    if (first.isEmpty) return last;
    if (last.isEmpty) return first;
    return '$first $last';
  }
}
