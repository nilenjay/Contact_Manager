import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:contact_manager/core/errors/api_exception.dart';

void main() {
  final requestOptions = RequestOptions(path: '/contacts');

  DioException dioException(
    DioExceptionType type, {
    Response<dynamic>? response,
    String? message,
  }) {
    return DioException(
      requestOptions: requestOptions,
      type: type,
      response: response,
      message: message,
    );
  }

  group('ApiException.fromDioException', () {
    test('maps timeout errors', () {
      for (final type in const [
        DioExceptionType.connectionTimeout,
        DioExceptionType.sendTimeout,
        DioExceptionType.receiveTimeout,
        DioExceptionType.transformTimeout,
      ]) {
        final exception = ApiException.fromDioException(dioException(type));

        expect(exception.type, ApiErrorType.timeout);
        expect(exception.statusCode, isNull);
      }
    });

    test('maps connection errors to network errors', () {
      final exception = ApiException.fromDioException(
        dioException(DioExceptionType.connectionError),
      );

      expect(exception.type, ApiErrorType.network);
    });

    test('maps bad responses and keeps the status code', () {
      final exception = ApiException.fromDioException(
        dioException(
          DioExceptionType.badResponse,
          response: Response<dynamic>(
            requestOptions: requestOptions,
            statusCode: 404,
          ),
        ),
      );

      expect(exception.type, ApiErrorType.badResponse);
      expect(exception.statusCode, 404);
      expect(exception.message, contains('404'));
    });

    test('maps cancelled requests', () {
      final exception = ApiException.fromDioException(
        dioException(DioExceptionType.cancel),
      );

      expect(exception.type, ApiErrorType.cancelled);
    });

    test('maps unknown errors and uses the Dio message', () {
      final exception = ApiException.fromDioException(
        dioException(DioExceptionType.unknown, message: 'Unexpected failure'),
      );

      expect(exception.type, ApiErrorType.unknown);
      expect(exception.message, 'Unexpected failure');
    });
  });
}
