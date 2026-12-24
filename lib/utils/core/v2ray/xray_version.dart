import 'dart:io';

import '../../logger.dart';

/// first xray version used with flat outbound settings here.
///
/// Xray removed the nested "vnext" / "servers" after 26.11.9. Older versions
/// and v2ray only know the nested ones.
const xrayFlatSettingsMinVersion = [25, 10, 15];

/// parses the output of `xray version`, null if it is not from xray
List<int>? parseXrayVersion(String output) {
  final match =
      RegExp(r'^Xray (\d+)\.(\d+)\.(\d+)', multiLine: true).firstMatch(output);
  if (match == null) return null;
  return [for (int i = 1; i <= 3; ++i) int.parse(match.group(i)!)];
}

bool isXrayVersionAtLeast(List<int>? version, List<int> minVersion) {
  if (version == null) return false;
  for (int i = 0; i < minVersion.length; ++i) {
    if (version[i] != minVersion[i]) return version[i] > minVersion[i];
  }
  return true;
}

/// null if [corePath] can not be run or is not xray
Future<List<int>?> getXrayVersion(String corePath) async {
  try {
    final res = await Process.run(corePath, ["version"]);
    return parseXrayVersion(res.stdout.toString());
  } catch (e) {
    logger.w("getXrayVersion: $e");
    return null;
  }
}

/// Whether generated outbounds should use flat settings for the selected core
Future<bool> shouldUseFlatSettings({
  required String coreTypeName,
  required bool isExec,
  required String? corePath,
}) async {
  /// the embedded core is always a recent enough xray
  if (!isExec) return true;
  if (coreTypeName != "xray" || corePath == null) return false;
  return isXrayVersionAtLeast(
    await getXrayVersion(corePath),
    xrayFlatSettingsMinVersion,
  );
}
