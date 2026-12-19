import 'package:dio/dio.dart';

enum ApiErrorType { timeout, network, badResponse, cancelled, unknown }

class ApiException implements Exception {
  const ApiException({
    required this.message,
    required this.type,
    this.statusCode,
  });

  factory ApiException.fromDioException(DioException exception) {
    switch (exception.type) {
      case DioExceptionType.connectionTimeout:
      case DioExceptionType.sendTimeout:
      case DioExceptionType.receiveTimeout:
      case DioExceptionType.transformTimeout:
        return const ApiException(
          message: 'The request timed out. Please try again.',
          type: ApiErrorType.timeout,
        );
      case DioExceptionType.connectionError:
        return const ApiException(
          message: 'Unable to reach the server. Check your connection.',
          type: ApiErrorType.network,
        );
      case DioExceptionType.badResponse:
        final statusCode = exception.response?.statusCode;
        return ApiException(
          message: 'Request failed with status $statusCode.',
          type: ApiErrorType.badResponse,
          statusCode: statusCode,
        );
      case DioExceptionType.cancel:
        return const ApiException(
          message: 'The request was cancelled.',
          type: ApiErrorType.cancelled,
        );
      case DioExceptionType.badCertificate:
      case DioExceptionType.unknown:
        return ApiException(
          message: exception.message ?? 'An unexpected network error occurred.',
          type: ApiErrorType.unknown,
        );
    }
  }

  final String message;
  final ApiErrorType type;
  final int? statusCode;

  @override
  String toString() =>
      'ApiException(type: $type, statusCode: $statusCode, message: $message)';
}
