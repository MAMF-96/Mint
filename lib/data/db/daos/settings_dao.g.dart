// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'settings_dao.dart';

// ignore_for_file: type=lint
mixin _$SettingsDaoMixin on DatabaseAccessor<MintDatabase> {
  $SettingsTable get settings => attachedDatabase.settings;
  $ExchangeRatesTable get exchangeRates => attachedDatabase.exchangeRates;
  $SmsItemsTable get smsItems => attachedDatabase.smsItems;
  SettingsDaoManager get managers => SettingsDaoManager(this);
}

class SettingsDaoManager {
  final _$SettingsDaoMixin _db;
  SettingsDaoManager(this._db);
  $$SettingsTableTableManager get settings =>
      $$SettingsTableTableManager(_db.attachedDatabase, _db.settings);
  $$ExchangeRatesTableTableManager get exchangeRates =>
      $$ExchangeRatesTableTableManager(_db.attachedDatabase, _db.exchangeRates);
  $$SmsItemsTableTableManager get smsItems =>
      $$SmsItemsTableTableManager(_db.attachedDatabase, _db.smsItems);
}
