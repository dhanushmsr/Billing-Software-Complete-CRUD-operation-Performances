import '../models/local_backup.dart';

abstract class IBackupRepository {
  Future<LocalBackup> exportBackup();
  Future<void> restoreBackup(LocalBackup backup);
  Future<String> exportToFile(String targetFilePath);
  Future<void> restoreFromFile(String sourceFilePath);
}
