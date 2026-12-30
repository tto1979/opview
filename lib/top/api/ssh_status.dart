// this phone's SSH key on the device (/api/ssh, top/system/opview_api/ssh.py)

enum SshKeyState { none, waiting, allowed }

class SshStatus {
  final bool enabled; // SSH is on
  final SshKeyState state;
  final String user;
  final int port;

  const SshStatus({this.enabled = false, this.state = SshKeyState.none, this.user = 'comma', this.port = 22});

  factory SshStatus.fromJson(Object? json) {
    final j = json is Map ? json : const {};
    final user = j['user'], port = j['port'];
    return SshStatus(
      enabled: j['enabled'] == true,
      state: switch (j['state']) { 'allowed' => SshKeyState.allowed, 'waiting' => SshKeyState.waiting, _ => SshKeyState.none },
      user: user is String && RegExp(r'^[a-z_][a-z0-9_-]{0,31}$').hasMatch(user) ? user : 'comma',
      port: port is int && port > 0 && port < 65536 ? port : 22,
    );
  }

  bool get allowed => enabled && state == SshKeyState.allowed;
}
