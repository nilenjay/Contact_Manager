import 'package:dio/dio.dart';

import 'package:contact_manager/core/errors/api_exception.dart';

class ApiErrorInterceptor extends Interceptor {
  const ApiErrorInterceptor();

  @override
  void onError(DioException err, ErrorInterceptorHandler handler) {
    final apiException = ApiException.fromDioException(err);
    handler.reject(
      DioException(
        requestOptions: err.requestOptions,
        response: err.response,
        type: err.type,
        error: apiException,
        stackTrace: err.stackTrace,
        message: apiException.message,
      ),
    );
  }
}
