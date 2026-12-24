import 'package:flutter_test/flutter_test.dart';

import 'package:anyportal/utils/core/v2ray/xray_version.dart';
import 'package:anyportal/utils/tun/xray/config_injector.dart';

Map<String, dynamic> _cfg({List<dynamic> dns = const ["1.1.1.1"]}) => {
      "inbounds": <dynamic>[],
      "outbounds": <dynamic>[
        {"protocol": "freedom", "tag": "direct"}
      ],
      "routing": {"rules": <dynamic>[]},
      "dns": {"servers": dns},
    };

Map<String, dynamic> _inject(
  Map<String, dynamic> cfg, {
  bool ipv6 = false,
  bool hostHasIpv6 = true,
  bool resolved = true,
  String os = "linux",
}) {
  injectTunXray(
    cfg,
    ipv4: true,
    ipv6: ipv6,
    hostHasIpv6: hostHasIpv6,
    hasSystemdResolved: resolved,
    isWindows: os == "windows",
    isLinux: os == "linux",
    isMacOS: os == "macos",
  );
  return cfg["inbounds"][0]["settings"];
}

void main() {
  test('version gate', () {
    expect(parseXrayVersion("Xray 26.3.27 (Xray) d2758a0 (go1.26.1)"),
        [26, 3, 27]);
    expect(parseXrayVersion("V2Ray 5.16.1 (V2Fly)"), null);
    expect(isXrayTunSupported(null), false);
    expect(isXrayTunSupported([26, 3, 27]), false);
    expect(isXrayTunSupported([26, 11, 8]), false);
    expect(isXrayTunSupported([26, 11, 9]), true);
    expect(isXrayTunSupported([26, 12, 1]), true);
    expect(isXrayTunSupported([27, 1, 1]), true);
  });

  test('ipv6 is blocked instead of leaked when disabled', () {
    final cfg = _cfg();
    final settings = _inject(cfg);
    expect(settings["autoSystemRoutingTable"], ["0.0.0.0/0", "::/0"]);
    final rule = cfg["routing"]["rules"][0];
    expect(rule["source"], ["::/0"]);
    expect((cfg["outbounds"] as List).last["tag"], rule["outboundTag"]);
    expect((cfg["outbounds"] as List).first["tag"], "direct");
  });

  test('no ipv6 route on hosts without ipv6', () {
    final cfg = _cfg();
    expect(_inject(cfg, hostHasIpv6: false)["autoSystemRoutingTable"],
        ["0.0.0.0/0"]);
    expect(cfg["routing"]["rules"], isEmpty);
  });

  test('ipv6 enabled is not blocked', () {
    final cfg = _cfg();
    expect(_inject(cfg, ipv6: true)["autoSystemRoutingTable"],
        ["0.0.0.0/0", "::/0"]);
    expect(cfg["routing"]["rules"], isEmpty);
  });

  test('system dns takeover only where xray accepts it', () {
    bool takesOver(List<dynamic> dns, {bool resolved = true}) =>
        _inject(_cfg(dns: dns), resolved: resolved)
            .containsKey("autoSystemDnsToGateway");
    expect(takesOver(["1.1.1.1"]), true);
    expect(takesOver(["1.1.1.1"], resolved: false), false);
    expect(takesOver([]), false);
    expect(takesOver(["1.1.1.1", "localhost"]), false);
    expect(
        takesOver([
          "1.1.1.1",
          {"address": "localhost"}
        ]),
        false);
  });

  test('platform specifics', () {
    final windows = _inject(_cfg(), os: "windows");
    expect(windows["dns"], ["172.19.0.2"]);
    expect(windows["autoSystemRoutingTable"], ["0.0.0.0/0"]);
    expect(windows["autoSystemWfpBlockLeak"], ["dns", "misconfigtun"]);
    expect(_inject(_cfg(), os: "macos").containsKey("name"), false);
  });
}
