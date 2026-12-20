import 'package:freezed_annotation/freezed_annotation.dart';

import 'package:contact_manager/features/contacts/data/models/contact_model.dart';

part 'contact_page_model.freezed.dart';

@freezed
abstract class ContactPageModel with _$ContactPageModel {
  const factory ContactPageModel({
    required List<ContactModel> users,
    required int total,
    required int skip,
    required int limit,
  }) = _ContactPageModel;

  factory ContactPageModel.fromJson(Map<String, dynamic> json) {
    final usersJson = json['users'];
    final total = json['total'];
    final skip = json['skip'];
    final limit = json['limit'];

    if (usersJson is! List || total is! int || skip is! int || limit is! int) {
      throw const FormatException('Invalid contacts page response.');
    }

    final users = <ContactModel>[];
    for (final userJson in usersJson) {
      if (userJson is! Map) {
        throw const FormatException(
          'Invalid contact in contacts page response.',
        );
      }

      final user = _asJsonMap(userJson);
      if (user == null) {
        throw const FormatException(
          'Invalid contact in contacts page response.',
        );
      }

      users.add(ContactModel.fromJson(user));
    }

    return ContactPageModel(
      users: List.unmodifiable(users),
      total: total,
      skip: skip,
      limit: limit,
    );
  }
}

Map<String, dynamic>? _asJsonMap(Map<dynamic, dynamic> json) {
  final result = <String, dynamic>{};

  for (final entry in json.entries) {
    final key = entry.key;
    if (key is! String) return null;
    result[key] = entry.value;
  }

  return result;
}
