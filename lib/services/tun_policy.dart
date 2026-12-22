import 'dart:io';
import 'dart:typed_data';

import '../state/app_state.dart' show AppsMode;

typedef ProcessOwner = String? Function(
  bool udp,
  bool ipv6,
  Uint8List endpoints,
);

/// The extended address is used only by our private, authenticated hev socket.
/// Byte layout is source IP, source port, destination IP, destination port.
class TunPolicy {
  const TunPolicy({
    required this.mode,
    required this.apps,
    required this.owner,
    this.ipv4,
    this.ipv6,
  });

  final AppsMode mode;
  final Set<String> apps;
  final ProcessOwner owner;
  final InternetAddress? ipv4, ipv6;

  bool get split => mode != AppsMode.all;

  bool throughProxy({
    required bool udp,
    required bool v6,
    required Uint8List endpoints,
  }) {
    if (endpoints.length != (v6 ? 36 : 12)) {
      throw const FormatException('Bad endpoints');
    }
    if (!split) return true;
    final path = owner(udp, v6, endpoints);
    final exe = path?.split(RegExp(r'[\\/]')).last.toLowerCase();
    final selected = exe != null && apps.contains(exe);
    return mode == AppsMode.only ? selected : !selected;
  }

  /// Use the pre-tunnel uplink. On Windows strong-host interfaces this
  /// constrains the routing decision to the adapter owning this address.
  InternetAddress source(InternetAddress target) {
    final v6 = target.type == InternetAddressType.IPv6;
    if (target.isLoopback) {
      return v6 ? InternetAddress.loopbackIPv6 : InternetAddress.loopbackIPv4;
    }
    final chosen = v6 ? ipv6 : ipv4;
    if (chosen == null) {
      throw const SocketException('Недоступен исходный сетевой интерфейс');
    }
    return chosen;
  }
}
