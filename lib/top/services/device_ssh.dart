// SSH to the device, with this phone's key (phone_key.dart): for the terminal and the files. Only to the server whose key the paired device
// proved to be its own (DeviceApi.sshHostKey)

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:dartssh2/dartssh2.dart';
import 'package:opview/top/api/device_api.dart';
import 'package:opview/top/api/ssh_status.dart';
import 'package:opview/top/l10n.dart';
import 'package:opview/top/services/device_files.dart' show ProtectedPath;
import 'package:opview/top/services/downloader.dart';
import 'package:opview/top/services/phone_key.dart';

const _timeout = Duration(seconds: 10);

/// an ApiException's: nothing answers there (SSH is off, or only starts)
const sshNoAnswerCode = 'ssh_no_answer';

/// whether [server], as SSH sends it, is [hostKey] (its type, and the same in base64)
bool isHostKey(Uint8List server, String hostKey) {
  final parts = hostKey.split(' ');
  return parts.length == 2 && base64Encode(server) == parts[1];
}

Future<SSHClient> connectSsh(DeviceApi api, PhoneKey key, SshStatus status) async {
  final hostKey = await api.sshHostKey();
  SSHClient? client;
  try {
    final socket = await SSHSocket.connect(api.address, status.port, timeout: _timeout);
    client = SSHClient(
      socket,
      username: status.user,
      identities: [key.pair],
      algorithms: const SSHAlgorithms(hostkey: [SSHHostkeyType.ed25519]),
      onVerifyHostKeyBlob: (type, fingerprint, server) => isHostKey(server, hostKey),
      handshakeTimeout: _timeout,
      authTimeout: _timeout,
    );
    client.done.ignore(); // whoever has it asks
    await client.authenticated;
    return client;
  } catch (e) {
    unawaited(client?.close());
    final why = sshError(e);
    throw ApiException(0, why, code: why == T.sshNoAnswer ? sshNoAnswerCode : 'ssh');
  }
}

/// what went wrong, in a sentence
String sshError(Object e) => switch (e) {
      ApiException e => e.message,
      SSHHostkeyError() || SSHAuthAbortError(reason: SSHHostkeyError()) => T.sshUnproven,
      SSHAuthFailError() => T.sshRefused,
      SSHAuthError() || SSHHandshakeError() || SocketException() || SSHSocketError() || TimeoutException() => T.sshNoAnswer,
      SftpStatusError(code: SftpStatusCode.permissionDenied) => T.filesDenied,
      SftpStatusError(code: SftpStatusCode.noSuchFile) => T.filesGone,
      SftpStatusError e => T.filesFailed(e.message),
      ProtectedPath e => T.cannotDelete(e.path),
      DownloadException(timedOut: true) => T.downloadTimedOut,
      DownloadException(noRoom: true) => T.downloadNoRoom,
      DownloadException(tooBig: true) => T.downloadTooBig,
      DownloadException e => e.message,
      _ => T.sshLost,
    };
