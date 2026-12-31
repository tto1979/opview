// how the TOP goes that's got ready while driving: what's said, until when (lib/top/services/next_watch.dart)

import 'package:flutter_test/flutter_test.dart';
import 'package:opview/top/api/device_api.dart';
import 'package:opview/top/api/update_status.dart';
import 'package:opview/top/l10n.dart';
import 'package:opview/top/services/next_watch.dart';
import 'package:shared_preferences/shared_preferences.dart';

typedef _Said = (String, UpdateStatus);

void main() {
  setUp(() {
    T.zh = true;
    T.device = 'C3';
    SharedPreferences.setMockInitialValues({});
  });
  tearDown(() {
    T.zh = false;
    T.device = '';
  });

  NextTop next(String state, {bool ready = false, int? percent, bool ask = false, String error = '', String version = '1.0.0.3 DEV.'}) =>
      NextTop(branch: 'TOP1003', commit: '1a2b3c4', version: version, state: state, ready: ready, percent: percent, ask: ask, error: error);
  _Said says(NextTop? next, {String failed = '', String device = 'abc123'}) => (device, UpdateStatus(hasNext: true, next: next, failed: failed));

  late int now; // s
  late List<int> looks;
  late Future<_Said?> Function() device;
  late NextWatch watch;

  Future<void> pass(WidgetTester tester, int seconds) async {
    for (var i = 0; i < seconds; i++) {
      now++;
      await tester.pump(const Duration(seconds: 1));
    }
  }

  void open() {
    now = 0;
    looks = [];
    watch = NextWatch(() {
      looks.add(now);
      return device();
    })
      ..start();
    addTearDown(watch.dispose);
  }

  testWidgets('each state in the place of the one before, until it is ready. That stays', (tester) async {
    device = () async => says(next('waiting', version: ''));
    open();
    expect(watch.news, isNull);
    for (final (now, text) in [
      (next('waiting', version: ''), 'C3 正在背景下載 TOP1003，可以照常開車。'),
      (next('downloading', percent: 45), 'C3 正在背景下載 TOP 1.0.0.3（45%），可以照常開車。'),
      (next('waiting'), 'C3 正在背景下載 TOP 1.0.0.3（45%），可以照常開車。'), // between two steps
      (next('preparing', percent: 60), 'C3 正在準備 TOP 1.0.0.3（60%），可以照常開車。'),
      (next('waiting', ask: true), 'TOP 1.0.0.3 也要更新系統，請點這裡確認要不要用現在的網路下載。'),
      (next('waiting', error: 'space'), 'C3 空間不足，TOP 1.0.0.3 還不能下載。'),
      (next('waiting', ready: true), 'TOP 1.0.0.3 下載完成，C3 將於下次啟動時進行系統更新。'),
    ]) {
      device = () async => says(now);
      await pass(tester, 6);
      expect(watch.news?.text, text);
    }
    final asked = looks.length;
    await pass(tester, 300);
    expect(looks.length, asked); // nothing more to ask it
    expect(watch.news?.kind, News.ready);
    watch.stop(); // disconnected
    expect(watch.news?.kind, News.ready);
    // installed
    device = () async => says(null);
    watch.start();
    await pass(tester, 5);
    expect(watch.news, isNull);
  });

  testWidgets('without the internet for a while: said so', (tester) async {
    device = () async => says(next('waiting'));
    open();
    await pass(tester, 8);
    expect(watch.news?.kind, News.getting);
    await pass(tester, 10);
    expect(watch.news?.text, 'TOP 1.0.0.3 等待網路，連上後會自動繼續下載。');
  });

  testWidgets('tapped away: gone, also when it is opened again, until there is something else', (tester) async {
    device = () async => says(next('downloading', percent: 5));
    open();
    await pass(tester, 5);
    watch.dismiss();
    expect(watch.news, isNull);
    for (final state in ['downloading', 'preparing']) {
      device = () async => says(next(state, percent: 50));
      await pass(tester, 20);
      expect(watch.news, isNull, reason: state);
    }
    device = () async => says(next('waiting', ready: true));
    await pass(tester, 6);
    expect(watch.news?.kind, News.ready);
    watch.dismiss();
    await pass(tester, 1);
    open();
    await pass(tester, 10);
    expect(watch.news, isNull);
    // another device's own
    device = () async => says(next('waiting', ready: true), device: 'another');
    open();
    await pass(tester, 5);
    expect(watch.news?.kind, News.ready);
    // installed, and then the same one again
    device = () async => says(null);
    open();
    await pass(tester, 5);
    device = () async => says(next('waiting', ready: true));
    open();
    await pass(tester, 5);
    expect(watch.news?.kind, News.ready);
  });

  testWidgets('tapped away on another page: gone here too', (tester) async {
    device = () async => says(next('waiting', ready: true));
    open();
    await pass(tester, 5);
    final here = watch;
    open();
    await pass(tester, 5);
    watch.dismiss();
    await tester.pump();
    expect(here.news?.kind, News.ready);
    here.start();
    await tester.pump();
    expect(here.news, isNull);
  });

  testWidgets('just asked for: said at once. Refused, or failed: why, each time', (tester) async {
    device = () async => says(null);
    open();
    await watch.asked('abc123', says(next('waiting', version: '')).$2, 'TOP 1.0.0.3');
    expect(watch.news?.text, 'C3 正在背景下載 TOP 1.0.0.3，可以照常開車。');
    device = () async => says(null, failed: 'update_gone');
    await pass(tester, 5);
    expect(watch.news?.text, 'TOP 1.0.0.3：這一版已經不是最新的，請再檢查一次。');
    watch.start();
    await pass(tester, 30);
    expect(watch.news?.kind, News.failed); // until it's seen
    for (var i = 0; i < 2; i++) {
      watch.dismiss();
      await tester.pump();
      expect(watch.news, isNull);
      await watch.refused(const UpdateNews(device: 'abc123', id: 'TOP1003 1a2b3c4', name: 'TOP 1.0.0.3', kind: News.failed, why: '不行'));
      expect(watch.news?.text, 'TOP 1.0.0.3：不行');
    }
    expect(const UpdateNews(device: '', id: '', name: 'TOP 1.0.0.3', kind: News.failed).text, 'TOP 1.0.0.3 更新失敗，請到「更新」頁再試一次。');
  });

  testWidgets('it can\'t be asked yet, is away, or something else goes wrong: tried again', (tester) async {
    device = () async => looks.length < 3 ? null : says(next('waiting', ready: true));
    open();
    await pass(tester, 300);
    expect(looks, [2, 62, 122]);
    device = () async => looks.length < 3 ? throw ApiException(0, 'timeout') : says(next('downloading'));
    open();
    await pass(tester, 13);
    expect(looks, [2, 7, 12]);
    expect(watch.news?.kind, News.getting);
    watch.stop();
    await pass(tester, 60);
    expect(looks, hasLength(3));
    device = () async => looks.length < 2 ? throw StateError('x') : says(next('waiting', ready: true));
    open();
    await pass(tester, 70);
    expect(watch.news?.kind, News.ready);
  });

  testWidgets('nothing on its way, or refused: not asked again', (tester) async {
    for (final answer in [() async => says(null), () async => throw ApiException(401, 'x', code: 'unpaired')]) {
      device = answer;
      open();
      await pass(tester, 300);
      expect(looks, [2]);
      expect(watch.news, isNull);
    }
  });
}
