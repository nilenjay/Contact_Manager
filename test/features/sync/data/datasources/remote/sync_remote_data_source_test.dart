import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import 'package:contact_manager/core/errors/api_exception.dart';
import 'package:contact_manager/features/sync/data/datasources/remote/sync_remote_data_source.dart';

class MockDio extends Mock implements Dio {}

void main() {
  late MockDio dio;
  late SyncRemoteDataSource dataSource;

  setUp(() {
    dio = MockDio();
    dataSource = SyncRemoteDataSource(dio);
  });

  Response<dynamic> response(
    Object? data, {
    int? statusCode = 200,
    String path = '/users',
  }) {
    return Response<dynamic>(
      requestOptions: RequestOptions(path: path),
      statusCode: statusCode,
      data: data,
    );
  }

  DioException requestFailure(
    String path,
    DioExceptionType type, {
    int? statusCode,
  }) {
    final requestOptions = RequestOptions(path: path);
    return DioException(
      requestOptions: requestOptions,
      type: type,
      response: statusCode == null
          ? null
          : Response<dynamic>(
              requestOptions: requestOptions,
              statusCode: statusCode,
            ),
    );
  }

  test('creates a contact and returns the acknowledged remote id', () async {
    final payload = <String, dynamic>{
      'firstName': 'Ada',
      'lastName': 'Lovelace',
      'email': 'ada@example.com',
      'phone': '+1 555 0100',
      'image': null,
    };
    when(() => dio.post<dynamic>('/users/add', data: payload)).thenAnswer(
      (_) async => response(
        {'id': 209, 'firstName': 'Ada', 'lastName': 'Lovelace'},
        statusCode: 201,
        path: '/users/add',
      ),
    );

    final remoteId = await dataSource.createContact(payload);

    expect(remoteId, 209);
    verify(() => dio.post<dynamic>('/users/add', data: payload)).called(1);
  });

  test('updates a contact using the remote id and payload', () async {
    final payload = <String, dynamic>{
      'id': 42,
      'firstName': 'Grace',
      'lastName': 'Hopper',
      'email': 'grace@example.com',
      'phone': '+1 555 0101',
      'image': null,
    };
    when(() => dio.put<dynamic>('/users/42', data: payload)).thenAnswer(
      (_) async => response({
        'id': 42,
        'firstName': 'Grace',
        'lastName': 'Hopper',
      }, path: '/users/42'),
    );

    await dataSource.updateContact(42, payload);

    verify(() => dio.put<dynamic>('/users/42', data: payload)).called(1);
  });

  test('deletes a contact using the remote id', () async {
    when(() => dio.delete<dynamic>('/users/42')).thenAnswer(
      (_) async => response({
        'id': 42,
        'isDeleted': true,
        'deletedOn': '2026-01-01T00:00:00Z',
      }, path: '/users/42'),
    );

    await dataSource.deleteContact(42);

    verify(() => dio.delete<dynamic>('/users/42')).called(1);
  });

  test('maps HTTP failures to ApiException', () async {
    when(
      () => dio.post<dynamic>('/users/add', data: any(named: 'data')),
    ).thenThrow(
      requestFailure(
        '/users/add',
        DioExceptionType.badResponse,
        statusCode: 500,
      ),
    );

    await expectLater(
      dataSource.createContact({'firstName': 'Ada'}),
      throwsA(
        isA<ApiException>()
            .having(
              (exception) => exception.type,
              'type',
              ApiErrorType.badResponse,
            )
            .having((exception) => exception.statusCode, 'statusCode', 500),
      ),
    );
  });

  test('maps network failures to ApiException', () async {
    when(
      () => dio.put<dynamic>('/users/42', data: any(named: 'data')),
    ).thenThrow(requestFailure('/users/42', DioExceptionType.connectionError));

    await expectLater(
      dataSource.updateContact(42, {'id': 42}),
      throwsA(
        isA<ApiException>().having(
          (exception) => exception.type,
          'type',
          ApiErrorType.network,
        ),
      ),
    );
  });

  test('maps timeout failures to ApiException', () async {
    when(
      () => dio.delete<dynamic>('/users/42'),
    ).thenThrow(requestFailure('/users/42', DioExceptionType.receiveTimeout));

    await expectLater(
      dataSource.deleteContact(42),
      throwsA(
        isA<ApiException>().having(
          (exception) => exception.type,
          'type',
          ApiErrorType.timeout,
        ),
      ),
    );
  });

  test('rejects a malformed create response', () async {
    when(
      () => dio.post<dynamic>('/users/add', data: any(named: 'data')),
    ).thenAnswer((_) async => response('not-json', path: '/users/add'));

    await expectLater(
      dataSource.createContact({'firstName': 'Ada'}),
      throwsA(
        isA<ApiException>()
            .having((exception) => exception.type, 'type', ApiErrorType.unknown)
            .having(
              (exception) => exception.message,
              'message',
              contains('invalid create sync response'),
            ),
      ),
    );
  });

  test('rejects an update response whose id does not match', () async {
    when(
      () => dio.put<dynamic>('/users/42', data: any(named: 'data')),
    ).thenAnswer((_) async => response({'id': 43}, path: '/users/42'));

    await expectLater(
      dataSource.updateContact(42, {'id': 42}),
      throwsA(
        isA<ApiException>()
            .having((exception) => exception.type, 'type', ApiErrorType.unknown)
            .having(
              (exception) => exception.message,
              'message',
              contains('invalid update sync response'),
            ),
      ),
    );
  });

  test(
    'rejects a delete response without a deletion acknowledgement',
    () async {
      when(() => dio.delete<dynamic>('/users/42')).thenAnswer(
        (_) async =>
            response({'id': 42, 'isDeleted': false}, path: '/users/42'),
      );

      await expectLater(
        dataSource.deleteContact(42),
        throwsA(
          isA<ApiException>()
              .having(
                (exception) => exception.type,
                'type',
                ApiErrorType.unknown,
              )
              .having(
                (exception) => exception.message,
                'message',
                contains('invalid delete sync response'),
              ),
        ),
      );
    },
  );
}
