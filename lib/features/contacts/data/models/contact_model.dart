import 'package:freezed_annotation/freezed_annotation.dart';

import 'package:contact_manager/features/contacts/domain/entities/contact.dart';

part 'contact_model.freezed.dart';
part 'contact_model.g.dart';

@freezed
abstract class ContactModel with _$ContactModel {
  const ContactModel._();

  const factory ContactModel({
    @JsonKey(fromJson: _contactIdFromJson) required int id,
    @JsonKey(fromJson: _stringFromJson) @Default('') String firstName,
    @JsonKey(fromJson: _stringFromJson) @Default('') String lastName,
    @JsonKey(fromJson: _stringFromJson) @Default('') String email,
    @JsonKey(fromJson: _stringFromJson) @Default('') String phone,
    @JsonKey(fromJson: _stringFromJson) @Default('') String image,
  }) = _ContactModel;

  factory ContactModel.fromJson(Map<String, dynamic> json) =>
      _$ContactModelFromJson(json);

  Contact toEntity() {
    return Contact(
      id: 'remote_$id',
      remoteId: id,
      firstName: firstName,
      lastName: lastName,
      email: _nullableText(email),
      phone: _nullableText(phone),
      imageUrl: _nullableText(image),
      isLocallyCreated: false,
    );
  }
}

int _contactIdFromJson(Object? value) {
  if (value is int) return value;
  if (value is double && value.isFinite && value == value.truncateToDouble()) {
    return value.toInt();
  }
  if (value is String) {
    final parsed = int.tryParse(value.trim());
    if (parsed != null) return parsed;
  }
  throw FormatException('Contact id must be an integer.', value);
}

String _stringFromJson(Object? value) => value is String ? value : '';

String? _nullableText(String value) {
  final trimmed = value.trim();
  return trimmed.isEmpty ? null : trimmed;
}
