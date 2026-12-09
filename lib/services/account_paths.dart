import 'dart:io';
import 'account_storage.dart';

export 'package:path_provider/path_provider.dart'
    hide getApplicationDocumentsDirectory, getApplicationSupportDirectory;

Future<Directory> getApplicationDocumentsDirectory() =>
    AccountStorage.current.directory('documents');

Future<Directory> getApplicationSupportDirectory() =>
    AccountStorage.current.directory('support');
