import 'package:drift/drift.dart';

import '../database.dart';
import '../tables.dart';

part 'hr_dao.g.dart';

@DriftAccessor(tables: [Employees, StaffEntries, Settlements])
class HrDao extends DatabaseAccessor<MintDatabase> with _$HrDaoMixin {
  HrDao(super.db);

  Stream<List<Employee>> watchEmployees(int ws) => (select(employees)
        ..where((e) => e.workspaceId.equals(ws))
        ..orderBy([(e) => OrderingTerm(expression: e.archived), (e) => OrderingTerm(expression: e.name)]))
      .watch();

  Stream<List<StaffEntry>> watchEntries(int ws) {
    final q = select(staffEntries).join([innerJoin(employees, employees.id.equalsExp(staffEntries.employeeId))])
      ..where(employees.workspaceId.equals(ws))
      ..orderBy([OrderingTerm.desc(staffEntries.date), OrderingTerm.desc(staffEntries.id)]);
    return q.watch().map((rows) => [for (final r in rows) r.readTable(staffEntries)]);
  }

  Stream<List<Settlement>> watchSettlements(int ws) {
    final q = select(settlements).join([
      innerJoin(staffEntries, staffEntries.id.equalsExp(settlements.entryId)),
      innerJoin(employees, employees.id.equalsExp(staffEntries.employeeId)),
    ])
      ..where(employees.workspaceId.equals(ws))
      ..orderBy([OrderingTerm.desc(settlements.date), OrderingTerm.desc(settlements.id)]);
    return q.watch().map((rows) => [for (final r in rows) r.readTable(settlements)]);
  }

  Future<int> settledAmount(int entryId) async {
    final sum = settlements.amount.sum();
    final row = await (selectOnly(settlements)
          ..addColumns([sum])
          ..where(settlements.entryId.equals(entryId)))
        .getSingle();
    return row.read(sum) ?? 0;
  }
}
