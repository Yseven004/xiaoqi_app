import 'dart:async';
import 'package:xiaoqi_app/services/account_storage.dart';

Future<void> testExecutable(FutureOr<void> Function() main) async {
  AccountStorage.allowFixtureStorage();
  await main();
}
