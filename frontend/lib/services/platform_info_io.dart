// Native desktop implementation using dart:io
import 'dart:io';

String getNativeMachineSeed() {
  final computerName = Platform.environment['COMPUTERNAME'] ?? Platform.localHostname;
  final cpuId = Platform.environment['PROCESSOR_IDENTIFIER'] ?? 'GENERIC_CPU';
  final cpuArch = Platform.environment['PROCESSOR_ARCHITECTURE'] ?? Platform.operatingSystem;
  final numCpus = Platform.environment['NUMBER_OF_PROCESSORS'] ?? '1';
  final os = Platform.operatingSystem;

  return 'HW_SEED:V2:$computerName:$cpuId:$cpuArch:$numCpus:$os';
}
