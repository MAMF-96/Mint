// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'hr_dao.dart';

// ignore_for_file: type=lint
mixin _$HrDaoMixin on DatabaseAccessor<MintDatabase> {
  $WorkspacesTable get workspaces => attachedDatabase.workspaces;
  $EmployeesTable get employees => attachedDatabase.employees;
  $StaffEntriesTable get staffEntries => attachedDatabase.staffEntries;
  $SettlementsTable get settlements => attachedDatabase.settlements;
  HrDaoManager get managers => HrDaoManager(this);
}

class HrDaoManager {
  final _$HrDaoMixin _db;
  HrDaoManager(this._db);
  $$WorkspacesTableTableManager get workspaces =>
      $$WorkspacesTableTableManager(_db.attachedDatabase, _db.workspaces);
  $$EmployeesTableTableManager get employees =>
      $$EmployeesTableTableManager(_db.attachedDatabase, _db.employees);
  $$StaffEntriesTableTableManager get staffEntries =>
      $$StaffEntriesTableTableManager(_db.attachedDatabase, _db.staffEntries);
  $$SettlementsTableTableManager get settlements =>
      $$SettlementsTableTableManager(_db.attachedDatabase, _db.settlements);
}
