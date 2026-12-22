import 'dart:io';

import '../../logger.dart';
import '../../prefs.dart';
import '../../runtime_platform.dart';

/// first xray version whose tun inbound is considered usable here
const xrayTunMinVersion = [26, 11, 9];

const xrayTunInboundTag = "anyportal_in_tun";
const _blockOutboundTag = "anyportal_ot_block";

/// parses the output of `xray version`, null if it is not from xray
List<int>? parseXrayVersion(String output) {
  final match =
      RegExp(r'^Xray (\d+)\.(\d+)\.(\d+)', multiLine: true).firstMatch(output);
  if (match == null) return null;
  return [for (int i = 1; i <= 3; ++i) int.parse(match.group(i)!)];
}

bool isXrayTunSupported(List<int>? version) {
  if (version == null) return false;
  for (int i = 0; i < xrayTunMinVersion.length; ++i) {
    if (version[i] != xrayTunMinVersion[i]) {
      return version[i] > xrayTunMinVersion[i];
    }
  }
  return true;
}

/// Adds a tun inbound to an xray config whose other injections are done.
///
/// The gateways have 172.19.0.2 / fdfe:dcba:9876::2 as their next address,
/// which the dns hijack rule of [ConfigInjectorV2Ray] already covers.
void injectTunXray(
  Map<String, dynamic> cfg, {
  required bool ipv4,
  required bool ipv6,
  required bool hostHasIpv6,
  required bool hasSystemdResolved,
  required bool isWindows,
  required bool isLinux,
  required bool isMacOS,
}) {
  /// ipv6 would bypass a tun that only routes ipv4, so take it in and block it.
  /// windows blocks it with "misconfigtun" instead
  final blockIpv6 = ipv4 && !ipv6 && hostHasIpv6 && !isWindows;

  final settings = <String, dynamic>{
    /// macos only accepts utunN, xray picks a free one by itself
    if (!isMacOS) "name": "anyportal_tun",
    "gateway": [
      if (ipv4) "172.19.0.1/30",
      if (ipv6) "fdfe:dcba:9876::1/126",
    ],
    "autoSystemRoutingTable": [
      if (ipv4) "0.0.0.0/0",
      if (ipv6 || blockIpv6) "::/0",
    ],
    "autoOutboundsInterface": "auto",
  };

  if (isWindows) {
    settings["dns"] = [
      if (ipv4) "172.19.0.2",
      if (ipv6) "fdfe:dcba:9876::2",
    ];
    settings["autoSystemWfpBlockLeak"] = ["dns", "misconfigtun"];
  }

  /// xray refuses to start if this is on while it can not be applied
  if (isLinux && hasSystemdResolved && !_mayUseSystemDns(cfg)) {
    settings["autoSystemDnsToGateway"] = true;
  }

  (cfg["inbounds"] as List).insert(0, {
    "protocol": "tun",
    "tag": xrayTunInboundTag,
    "settings": settings,
    "sniffing": {
      "destOverride": ["fakedns+others"],
      "enabled": true,
      "metadataOnly": false,
    },
  });

  if (blockIpv6) {
    (cfg["outbounds"] as List)
        .add({"protocol": "blackhole", "tag": _blockOutboundTag});
    (cfg["routing"]["rules"] as List).insert(0, {
      "type": "field",
      "inboundTag": [xrayTunInboundTag],
      "source": ["::/0"],
      "outboundTag": _blockOutboundTag,
    });
  }
}

/// whether xray would (partly) resolve through the system resolver, which must
/// not point back at the tun
bool _mayUseSystemDns(Map<String, dynamic> cfg) {
  final servers = cfg["dns"]?["servers"] as List?;
  if (servers == null || servers.isEmpty) return true;
  return servers.any((server) {
    final address = server is Map ? server["address"] : server;
    return address is! String || address.toLowerCase() == "localhost";
  });
}

/// [injectTunXray] with the state of this host
Future<void> injectTunXrayForHost(Map<String, dynamic> cfg) async {
  bool hostHasIpv6 = false;
  try {
    hostHasIpv6 = (await NetworkInterface.list(type: InternetAddressType.IPv6))
        .isNotEmpty;
  } catch (e) {
    logger.w("injectTunXrayForHost: $e");
  }

  injectTunXray(
    cfg,
    ipv4: prefs.getBool('tun.ipv4')!,
    ipv6: prefs.getBool('tun.ipv6')!,
    hostHasIpv6: hostHasIpv6,
    hasSystemdResolved:
        RuntimePlatform.isLinux && await _isSystemdResolvedActive(),
    isWindows: RuntimePlatform.isWindows,
    isLinux: RuntimePlatform.isLinux,
    isMacOS: RuntimePlatform.isMacOS,
  );
}

Future<bool> _isSystemdResolvedActive() async {
  try {
    final res = await Process.run('resolvectl', ['status']);
    return res.exitCode == 0;
  } catch (e) {
    return false;
  }
}
