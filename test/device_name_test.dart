// the device goes by its model (T.device), 裝置 while it isn't known

import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:opview/top/api/device_api.dart';
import 'package:opview/top/l10n.dart';

void main() {
  setUp(() {
    T.zh = true;
    T.device = '';
  });
  tearDown(() => T.device = '');

  test('its model, with a space between it and Chinese', () {
    expect(T.updateFrom('TOP 1.0.0.1'), '裝置目前是 TOP 1.0.0.1');
    T.device = 'C3X';
    expect(T.updateFrom('TOP 1.0.0.1'), 'C3X 目前是 TOP 1.0.0.1');
    expect(T.updateHow, startsWith('C3X 會下載新版，'));
    expect(T.updateNextBootHow, 'C3X 會在背景下載新版，並於下載完成後的下一次重新開機進行系統更新。');
    expect(T.updateDisabled, '這台 C3X 關閉了更新（DisableUpdates）。');
    expect(T.deviceTop, 'C3X 上的 TOP');
    expect(T.sshNoAnswer, '連不到 C3X 的 SSH。請確認手機和 C3X 在同一個網路，C3X 的 SSH 有打開。');
    expect(T.updateFailed('update_no_answer', ''), 'C3X 的更新程式沒有回應。請確認 C3X 有網路，重開機後再試。');
    // any device, or one that may not be the driver's
    expect(T.connecting, '連線到裝置…');
    expect(T.unprovenDevice, '無法確認是你的裝置');
  });

  test('in English', () {
    T.zh = false;
    expect(T.updateFrom('TOP 1.0.0.1'), 'The device has TOP 1.0.0.1');
    T.device = 'C4';
    expect(T.updateFrom('TOP 1.0.0.1'), 'The C4 has TOP 1.0.0.1');
    expect(T.networkError, 'Can\'t reach the C4');
  });

  test('as the device says', () {
    for (final (type, name) in [('tici', 'C3'), ('tizi', 'C3X'), ('mici', 'C4'), ('', '裝置')]) {
      DeviceApi('10.0.0.2').info = DeviceInfo.fromInit({
        'top': {'api': 1, 'device_type': type},
      });
      expect(T.networkError, type.isEmpty ? '連不到裝置' : '連不到 $name');
    }
  });

  test('車機 is only written where it becomes that', () {
    for (final file in Directory('lib').listSync(recursive: true).whereType<File>()) {
      if (!file.path.endsWith('.dart') || file.path.endsWith('l10n.dart')) continue;
      expect(file.readAsStringSync().contains('車機'), isFalse, reason: file.path);
    }
  });
}
