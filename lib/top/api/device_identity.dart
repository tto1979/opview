// whether the device that answers is the one the app was paired with, before it's sent the pairing code: the first one found on the
// network is asked, and any other can say it has this one's dongle id. Once paired, the device hands out its key (/api/device_key), and
// proves with it from then on that it's the same one (/api/init?nonce=, device_proof in top/system/opview_api/pairing.py)

import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;

final _random = Random.secure();
final _keyFormat = RegExp(r'^[0-9a-f]{64}$');

/// sent with the question, another one each time: an answer heard before is no good
String newNonce() => [for (var i = 0; i < 16; i++) _random.nextInt(256).toRadixString(16).padLeft(2, '0')].join();

bool isDeviceKey(Object? key) => key is String && _keyFormat.hasMatch(key);

/// what the device with this [key] answers [nonce] with, asked at [address]. The address is in it because another device can pass the
/// question on to the real one: what that answers is for its own address, not for the other's
String deviceProof(String key, String nonce, String address) => _proof(key, 'opview $nonce $address');

/// what it answers [nonce] with about its SSH server's key (host in top/system/opview_api/ssh.py)
String sshHostProof(String key, String nonce, String hostKey) => _proof(key, 'opview ssh $nonce $hostKey');

String _proof(String key, String text) {
  final bytes = [for (var i = 0; i < key.length; i += 2) int.parse(key.substring(i, i + 2), radix: 16)];
  return Hmac(sha256, bytes).convert(utf8.encode(text)).toString();
}

/// who answered /api/init
class Answerer {
  final String address; // where it was asked
  final String nonce;
  final String? proof; // null: a TOP version without it, or not the device

  const Answerer({required this.address, required this.nonce, this.proof});

  /// whether it proved there to be the device with [key]
  bool provenWith(String key) {
    final proof = this.proof;
    if (proof == null || !isDeviceKey(key)) return false;
    return proof == deviceProof(key, nonce, InternetAddress.tryParse(address)?.address ?? address);
  }
}

// a device's name on its own network: alone, or with a domain that routers and mDNS put after it (LOCAL_DOMAINS in
// top/system/local_host.py: the device takes no other)
final _localName = RegExp(r'^(?=.*[a-z])[a-z0-9_-]+(\.(local|lan|home|home\.arpa|localdomain|internal))?\.?$', caseSensitive: false);

typedef Lookup = Future<List<String>> Function(String host);

/// who's asked by lookUp(): the phone, tests have one of their own
@visibleForTesting
Lookup resolver = _resolve;

/// the addresses of a name, none when it isn't known. IPv4, as everything of the device's
Future<List<String>> lookUp(String host) => resolver(host);

Future<List<String>> _resolve(String host) async {
  try {
    final found = await InternetAddress.lookup(host, type: InternetAddressType.IPv4).timeout(const Duration(seconds: 4));
    return [for (final a in found) a.address];
  } catch (_) {
    return const [];
  }
}

/// where [host] is on the phone's own network. It's asked there from then on, not by its name: that could be another's address the next time.
/// Empty: a name nobody knows. Null: it's somewhere else, or one of its addresses is
Future<List<String>?> addressesOf(String host, Lookup lookup) async {
  if (!isLocalHost(host)) return null;
  if (InternetAddress.tryParse(host) != null) return [host];
  final found = await lookup(host);
  return found.every((a) => InternetAddress.tryParse(a) != null && isLocalHost(a)) ? found : null;
}

/// an address or a name of the phone's own network. The device is reached without encryption: not over the internet
bool isLocalHost(String host) {
  final address = InternetAddress.tryParse(host);
  if (address == null) return _localName.hasMatch(host);
  if (address.isLoopback || address.isLinkLocal) return true;
  final b = address.rawAddress;
  if (b.length != 4) return b[0] & 0xfe == 0xfc; // unique local addresses
  return b[0] == 10 ||
      b[0] == 172 && b[1] & 0xf0 == 16 ||
      b[0] == 192 && b[1] == 168 ||
      b[0] == 100 && b[1] & 0xc0 == 64; // shared address space: Tailscale
}
