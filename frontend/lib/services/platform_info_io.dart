// Native desktop implementation using dart:io
import 'dart:io';

String getNativeMachineSeed() {
  final envKey = Platform.environment['COMPUTERNAME'] ??
      Platform.environment['USERDOMAIN'] ??
      Platform.environment['USERNAME'] ??
      Platform.localHostname;
  final osKey = '${Platform.operatingSystem}-${Platform.operatingSystemVersion}';
  return 'MACHINE_SEED:$envKey:$osKey';
}
