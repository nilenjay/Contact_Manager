import 'package:dio/dio.dart';

import 'package:contact_manager/core/errors/api_exception.dart';
import 'package:contact_manager/features/contacts/data/models/contact_model.dart';
import 'package:contact_manager/features/contacts/data/models/contact_page_model.dart';

class ContactsRemoteDataSource {
  ContactsRemoteDataSource(this._dio);

  final Dio _dio;

  Future<ContactPageModel> getContacts({int limit = 20, int skip = 0}) async {
    final response = await _get(
      '/users',
      queryParameters: {'limit': limit, 'skip': skip},
    );

    final data = _asJsonMap(response.data);
    if (data == null) {
      throw _invalidResponse('Received an invalid contacts response.');
    }

    try {
      return ContactPageModel.fromJson(data);
    } on FormatException {
      throw _invalidResponse('Received an invalid contacts response.');
    }
  }

  Future<ContactModel> getContact(int id) async {
    final response = await _get('/users/$id');

    final data = _asJsonMap(response.data);
    if (data == null) {
      throw _invalidResponse('Received an invalid contact response.');
    }

    try {
      return ContactModel.fromJson(data);
    } on FormatException {
      throw _invalidResponse('Received an invalid contact response.');
    }
  }

  Future<Response<dynamic>> _get(
    String path, {
    Map<String, dynamic>? queryParameters,
  }) async {
    try {
      return await _dio.get<dynamic>(path, queryParameters: queryParameters);
    } on DioException catch (exception) {
      final mappedError = exception.error;
      if (mappedError is ApiException) throw mappedError;
      throw ApiException.fromDioException(exception);
    }
  }

  Map<String, dynamic>? _asJsonMap(Object? data) {
    if (data is! Map) return null;

    final result = <String, dynamic>{};
    for (final entry in data.entries) {
      final key = entry.key;
      if (key is! String) return null;
      result[key] = entry.value;
    }

    return result;
  }

  ApiException _invalidResponse(String message) {
    return ApiException(message: message, type: ApiErrorType.unknown);
  }
}
