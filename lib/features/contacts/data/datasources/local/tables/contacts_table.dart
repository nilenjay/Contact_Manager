import 'package:drift/drift.dart';

@DataClassName('ContactRow')
class Contacts extends Table {
  TextColumn get id => text()();
  IntColumn get remoteId => integer().nullable()();
  TextColumn get firstName => text().withDefault(const Constant(''))();
  TextColumn get lastName => text().withDefault(const Constant(''))();
  TextColumn get email => text().nullable()();
  TextColumn get phone => text().nullable()();
  TextColumn get imageUrl => text().nullable()();
  BoolColumn get isLocallyCreated =>
      boolean().withDefault(const Constant(false))();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  DateTimeColumn get updatedAt => dateTime().withDefault(currentDateAndTime)();

  @override
  Set<Column> get primaryKey => {id};

  @override
  List<Set<Column>> get uniqueKeys => [
    {remoteId},
  ];
}
