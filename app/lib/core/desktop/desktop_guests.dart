/// Pass the aux on a PC: which of its networks guests can reach.
library;

import 'dart:io';

import '../guests/guest_server.dart' show isPrivateIpv4;

/// Networks inside the PC itself (virtual machines, VPNs, Bluetooth) and mobile data.
final _inside = RegExp(r'vethernet|virtual|vmware|vbox|docker|wsl|hyper-v|vpn|tap|tun|wireguard|tailscale|zerotier|hamachi|loopback|bluetooth|cellular|mobile|wwan');

/// The PC's own hotspot first, then Wi-Fi, then the cable. Windows names them in
/// its own language, so a name that isn't known still counts, last.
InternetAddress? pickPcGuestAddress(List<(String name, List<InternetAddress> addresses)> interfaces) {
  int rank(String n, InternetAddress a) {
    // Windows always gives its hotspot this address.
    if (a.address == '192.168.137.1') return 0;
    if (RegExp(r'^(wi-?fi|wlan|wireless)').hasMatch(n)) return 1;
    if (n.startsWith('eth')) return 2;
    return 3;
  }

  final found = [
    for (final (name, addresses) in interfaces)
      for (final a in addresses)
        if (isPrivateIpv4(a) && (a.address == '192.168.137.1' || !_inside.hasMatch(name.toLowerCase()))) (rank(name.toLowerCase(), a), a),
  ]..sort((a, b) => a.$1.compareTo(b.$1));
  return found.firstOrNull?.$2;
}
