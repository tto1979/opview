// this phone's SSH key (Ed25519), made here the first time it's needed. The private half stays on this phone (secrets.dart): only the
// public one is sent to a device, and it opens nothing there until somebody allows it on the device's own screen

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';
import 'package:crypto/crypto.dart' show sha256;
import 'package:dartssh2/dartssh2.dart';
import 'package:opview/top/services/secrets.dart';
import 'package:pinenacl/ed25519.dart' show ByteListExtension, SigningKey;

const _store = 'opview_ssh_seed';

class PhoneKey {
  final SSHKeyPair pair;

  PhoneKey._(this.pair);

  factory PhoneKey.fromSeed(Uint8List seed) {
    final key = SigningKey.fromSeed(seed);
    return PhoneKey._(OpenSSHEd25519KeyPair(Uint8List.fromList(key.verifyKey.asTypedList), Uint8List.fromList(key.asTypedList), 'topview'));
  }

  static Future<PhoneKey>? _loading;

  /// the same one each time, for every device
  static Future<PhoneKey> load() => _loading ??= _load();

  static Future<PhoneKey> _load() async {
    try {
      final kept = await Secrets.read(_store);
      if (kept != null) {
        final seed = base64Decode(kept);
        if (seed.length == 32) return PhoneKey.fromSeed(seed);
      }
      final random = Random.secure();
      final seed = Uint8List.fromList([for (var i = 0; i < 32; i++) random.nextInt(256)]);
      await Secrets.write(_store, base64Encode(seed));
      return PhoneKey.fromSeed(seed);
    } catch (_) {
      _loading = null; // tried again the next time
      rethrow;
    }
  }

  /// as sshd's list of keys has it
  String get publicKey => 'ssh-ed25519 ${base64Encode(pair.toPublicKey().encode())}';

  /// what the device shows for the same key, to be compared. Made of the key here, not taken from what the device answers: with another key
  /// put in between on the network, the two aren't the same
  String get code => checkCode(publicKey);

  /// as if the app were opened anew (tests)
  static void close() => _loading = null;
}

/// the first 60 bits of the key's SHA-256, in base32: "MZAC-ZFDI-YWEU" (check_code in top/system/opview_api/ssh.py)
String checkCode(String publicKey) {
  const letters = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567';
  final hash = sha256.convert(base64Decode(publicKey.split(' ')[1])).bytes;
  final bits = [for (final byte in hash.take(8)) byte.toRadixString(2).padLeft(8, '0')].join();
  final code = [for (var i = 0; i < 60; i += 5) letters[int.parse(bits.substring(i, i + 5), radix: 2)]].join();
  return [for (var i = 0; i < 12; i += 4) code.substring(i, i + 4)].join('-');
}
