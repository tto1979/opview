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
String deviceProof(String key, String nonce, String address) {
  final bytes = [for (var i = 0; i < key.length; i += 2) int.parse(key.substring(i, i + 2), radix: 16)];
  return Hmac(sha256, bytes).convert(utf8.encode('opview $nonce $address')).toString();
}

typedef Lookup = Future<List<String>> Function(String host);

/// who's asked by lookUp(): the phone, tests have one of their own
@visibleForTesting
Lookup resolver = _resolve;

/// the addresses of a name, none when it isn't known
Future<List<String>> lookUp(String host) => resolver(host);

Future<List<String>> _resolve(String host) async {
  try {
    final found = await InternetAddress.lookup(host, type: InternetAddressType.IPv4).timeout(const Duration(seconds: 2));
    return [for (final a in found) a.address];
  } catch (_) {
    return const [];
  }
}

/// who answered /api/init
class Answerer {
  final String host; // as it was asked
  final String nonce;
  final String? proof; // null: a TOP version without it, or not the device

  const Answerer({required this.host, required this.nonce, this.proof});

  /// the address at which it proved to be the device with [key], null when it didn't. What's for the device goes there, not to a name that
  /// could be another's the next time
  Future<String?> provenWith(String key, {Lookup lookup = lookUp}) async {
    final proof = this.proof;
    if (proof == null || !isDeviceKey(key)) return null;
    final address = InternetAddress.tryParse(host)?.address;
    for (final a in address != null ? [address] : await lookup(host)) {
      if (proof == deviceProof(key, nonce, a)) return a;
    }
    return null;
  }
}

// a device's name on its own network: alone, or with a domain that routers and mDNS put after it (LOCAL_DOMAINS in
// top/system/local_host.py: the device takes no other)
final _localName = RegExp(r'^(?=.*[a-z])[a-z0-9_-]+(\.(local|lan|home|home\.arpa|localdomain|internal))?\.?$', caseSensitive: false);

/// whether a [host] that isLocalHost is there: a name can be of an address elsewhere. One that isn't known here isn't found either
Future<bool> staysLocal(String host, Lookup lookup) async =>
    InternetAddress.tryParse(host) != null || (await lookup(host)).every(isLocalHost);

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
