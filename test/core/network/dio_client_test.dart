import 'package:flutter_test/flutter_test.dart';

import 'package:contact_manager/core/network/api_config.dart';
import 'package:contact_manager/core/network/dio_client.dart';
import 'package:contact_manager/core/network/interceptors/api_error_interceptor.dart';

void main() {
  test('createDio applies API configuration', () {
    final dio = createDio();

    expect(dio.options.baseUrl, ApiConfig.baseUrl);
    expect(dio.options.connectTimeout, ApiConfig.connectTimeout);
    expect(dio.options.receiveTimeout, ApiConfig.receiveTimeout);
    expect(dio.options.sendTimeout, ApiConfig.sendTimeout);
    expect(dio.options.headers['Accept'], 'application/json');
    expect(dio.options.headers['Content-Type'], 'application/json');
  });

  test('createDio registers the API error interceptor', () {
    final dio = createDio();

    expect(dio.interceptors.whereType<ApiErrorInterceptor>(), hasLength(1));
  });
}
