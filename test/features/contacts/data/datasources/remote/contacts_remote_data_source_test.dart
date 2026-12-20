import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import 'package:contact_manager/core/errors/api_exception.dart';
import 'package:contact_manager/features/contacts/data/datasources/remote/contacts_remote_data_source.dart';

class MockDio extends Mock implements Dio {}

void main() {
  late MockDio dio;
  late ContactsRemoteDataSource dataSource;

  setUp(() {
    dio = MockDio();
    dataSource = ContactsRemoteDataSource(dio);
  });

  Response<dynamic> response(Object? data, {int statusCode = 200}) {
    return Response<dynamic>(
      requestOptions: RequestOptions(path: '/users'),
      statusCode: statusCode,
      data: data,
    );
  }

  test('fetches and maps a paginated response', () async {
    when(
      () => dio.get<dynamic>(
        '/users',
        queryParameters: any(named: 'queryParameters'),
      ),
    ).thenAnswer(
      (_) async => response({
        'users': [
          {
            'id': 1,
            'firstName': 'Ada',
            'lastName': 'Lovelace',
            'email': 'ada@example.com',
            'phone': '+1 555 0100',
            'image': 'https://example.com/ada.png',
          },
          {
            'id': 2,
            'firstName': 'Grace',
            'lastName': 'Hopper',
            'email': 'grace@example.com',
            'phone': '+1 555 0101',
            'image': 'https://example.com/grace.png',
          },
        ],
        'total': 100,
        'skip': 20,
        'limit': 10,
      }),
    );

    final page = await dataSource.getContacts(limit: 10, skip: 20);

    expect(page.users, hasLength(2));
    expect(page.users.first.id, 1);
    expect(page.users.first.firstName, 'Ada');
    expect(page.users.last.id, 2);
    expect(page.users.last.firstName, 'Grace');
    expect(page.total, 100);
    expect(page.skip, 20);
    expect(page.limit, 10);

    final queryParameters =
        verify(
              () => dio.get<dynamic>(
                '/users',
                queryParameters: captureAny(named: 'queryParameters'),
              ),
            ).captured.single
            as Map<String, dynamic>;

    expect(queryParameters, {'limit': 10, 'skip': 20});
  });

  test('handles an empty users response', () async {
    when(
      () => dio.get<dynamic>(
        '/users',
        queryParameters: any(named: 'queryParameters'),
      ),
    ).thenAnswer(
      (_) async =>
          response({'users': <Object?>[], 'total': 0, 'skip': 0, 'limit': 10}),
    );

    final page = await dataSource.getContacts(limit: 10, skip: 0);

    expect(page.users, isEmpty);
    expect(page.total, 0);
    expect(page.skip, 0);
    expect(page.limit, 10);
  });

  test('rejects a malformed page response', () async {
    when(
      () => dio.get<dynamic>(
        '/users',
        queryParameters: any(named: 'queryParameters'),
      ),
    ).thenAnswer(
      (_) async =>
          response({'users': 'not-a-list', 'total': 0, 'skip': 0, 'limit': 10}),
    );

    await expectLater(
      dataSource.getContacts(limit: 10, skip: 0),
      throwsA(
        isA<ApiException>()
            .having((exception) => exception.type, 'type', ApiErrorType.unknown)
            .having(
              (exception) => exception.message,
              'message',
              contains('invalid contacts response'),
            ),
      ),
    );
  });

  test('maps HTTP errors to ApiException', () async {
    final requestOptions = RequestOptions(path: '/users');

    when(
      () => dio.get<dynamic>(
        '/users',
        queryParameters: any(named: 'queryParameters'),
      ),
    ).thenThrow(
      DioException(
        requestOptions: requestOptions,
        type: DioExceptionType.badResponse,
        response: Response<dynamic>(
          requestOptions: requestOptions,
          statusCode: 500,
        ),
      ),
    );

    await expectLater(
      dataSource.getContacts(limit: 10, skip: 0),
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

  test('fetches an individual contact', () async {
    when(
      () => dio.get<dynamic>(
        '/users/7',
        queryParameters: any(named: 'queryParameters'),
      ),
    ).thenAnswer(
      (_) async => response({
        'id': 7,
        'firstName': 'Grace',
        'lastName': 'Hopper',
        'email': 'grace@example.com',
        'phone': '+1 555 0101',
        'image': 'https://example.com/grace.png',
      }),
    );

    final contact = await dataSource.getContact(7);

    expect(contact.id, 7);
    expect(contact.firstName, 'Grace');
    expect(contact.lastName, 'Hopper');
    expect(contact.email, 'grace@example.com');
    expect(contact.phone, '+1 555 0101');
    expect(contact.image, 'https://example.com/grace.png');

    verify(
      () => dio.get<dynamic>(
        '/users/7',
        queryParameters: any(named: 'queryParameters'),
      ),
    ).called(1);
  });

  test('rejects an invalid contact response', () async {
    when(
      () => dio.get<dynamic>(
        '/users/7',
        queryParameters: any(named: 'queryParameters'),
      ),
    ).thenAnswer((_) async => response({'id': 'not-an-integer'}));

    await expectLater(
      dataSource.getContact(7),
      throwsA(
        isA<ApiException>()
            .having((exception) => exception.type, 'type', ApiErrorType.unknown)
            .having(
              (exception) => exception.message,
              'message',
              contains('invalid contact response'),
            ),
      ),
    );
  });
}
