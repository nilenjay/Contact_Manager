import 'package:dio/dio.dart';

import 'package:contact_manager/core/errors/api_exception.dart';

class SyncRemoteDataSource {
  SyncRemoteDataSource(this._dio);

  final Dio _dio;

  Future<int> createContact(Map<String, dynamic> payload) async {
    final response = await _send(
      () => _dio.post<dynamic>('/users/add', data: payload),
    );
    return _validateMutationResponse(response, operation: 'create');
  }

  Future<void> updateContact(int remoteId, Map<String, dynamic> payload) async {
    final response = await _send(
      () => _dio.put<dynamic>('/users/$remoteId', data: payload),
    );
    _validateMutationResponse(
      response,
      operation: 'update',
      expectedId: remoteId,
    );
  }

  Future<void> deleteContact(int remoteId) async {
    final response = await _send(
      () => _dio.delete<dynamic>('/users/$remoteId'),
    );
    _validateMutationResponse(
      response,
      operation: 'delete',
      expectedId: remoteId,
      requireDeletionMarker: true,
    );
  }

  Future<Response<dynamic>> _send(
    Future<Response<dynamic>> Function() request,
  ) async {
    try {
      return await request();
    } on DioException catch (exception) {
      final mappedError = exception.error;
      if (mappedError is ApiException) throw mappedError;
      throw ApiException.fromDioException(exception);
    }
  }

  int _validateMutationResponse(
    Response<dynamic> response, {
    required String operation,
    int? expectedId,
    bool requireDeletionMarker = false,
  }) {
    final statusCode = response.statusCode;
    if (statusCode == null || statusCode < 200 || statusCode >= 300) {
      throw ApiException(
        message:
            'Failed to $operation contact: request failed with status '
            '$statusCode.',
        type: ApiErrorType.badResponse,
        statusCode: statusCode,
      );
    }

    final data = _asJsonMap(response.data);
    final responseId = data == null ? null : _parseRemoteId(data['id']);
    if (responseId == null) {
      throw _invalidResponse(operation);
    }
    if (expectedId != null && responseId != expectedId) {
      throw _invalidResponse(operation);
    }
    if (requireDeletionMarker && data!['isDeleted'] != true) {
      throw _invalidResponse(operation);
    }

    return responseId;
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

  int? _parseRemoteId(Object? value) {
    if (value is int && value > 0) return value;
    return null;
  }

  ApiException _invalidResponse(String operation) {
    return ApiException(
      message: 'Received an invalid $operation sync response.',
      type: ApiErrorType.unknown,
    );
  }
}
