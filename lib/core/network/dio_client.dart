import 'package:dio/dio.dart';

import 'package:contact_manager/core/network/api_config.dart';
import 'package:contact_manager/core/network/interceptors/api_error_interceptor.dart';

Dio createDio() {
  final dio = Dio(
    BaseOptions(
      baseUrl: ApiConfig.baseUrl,
      connectTimeout: ApiConfig.connectTimeout,
      receiveTimeout: ApiConfig.receiveTimeout,
      sendTimeout: ApiConfig.sendTimeout,
      headers: const {
        'Accept': 'application/json',
        'Content-Type': 'application/json',
      },
    ),
  );

  dio.interceptors.add(const ApiErrorInterceptor());

  return dio;
}
