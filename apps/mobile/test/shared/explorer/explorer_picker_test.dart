import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mooze_mobile/shared/explorer/explorer_page.dart';
import 'package:mooze_mobile/shared/explorer/explorer_picker.dart';

import '../../support/fake_clock.dart';

ExplorerPage _explorer(
  String host, {
  List<ExplorerPage> alternatives = const [],
}) => ExplorerPage(
  name: 'Bitcoin',
  url: Uri.https(host, '/tx/abc'),
  check: Uri.https(host, '/api/height'),
  alternatives: alternatives,
);

final _page = _explorer(
  'first.example',
  alternatives: [_explorer('second.example'), _explorer('third.example')],
);

void main() {
  late FakeClock clock;
  late List<Uri> asked;

  /// What each host answers; a host not here does not answer at all.
  late Map<String, FutureOr<http.Response> Function()> hosts;
  late ExplorerPicker picker;

  http.Response status(int code) => http.Response('4211898', code);

  setUp(() {
    clock = FakeClock();
    asked = [];
    hosts = {};
    picker = ExplorerPicker(
      clock: clock,
      client: MockClient((request) async {
        asked.add(request.url);
        final answer = hosts[request.url.host];
        return answer == null
            ? Completer<http.Response>().future
            : await answer();
      }),
    );
  });

  Future<String?> pick() async => (await picker.pick(_page))?.url.host;

  test('the preferred explorer opens while it answers', () async {
    hosts['first.example'] = () => status(200);
    expect(await pick(), 'first.example');
  });

  test('the next in order opens when one refuses or fails', () async {
    hosts['first.example'] = () => status(403);
    hosts['second.example'] = () => throw http.ClientException('no route');
    hosts['third.example'] = () => status(200);
    expect(await pick(), 'third.example');
  });

  test('an explorer with too many questions still works', () async {
    hosts['first.example'] = () => status(429);
    hosts['second.example'] = () => status(200);
    expect(await pick(), 'first.example');
  });

  test('only the check is asked: nothing of the transaction', () async {
    hosts['first.example'] = () => status(500);
    hosts['second.example'] = () => status(200);
    await pick();
    expect(asked, [
      for (final page in [_page, ..._page.alternatives]) page.check,
    ]);
  });

  testWidgets('one that hangs costs the limit once, and none that answers '
      'leaves the preferred', (tester) async {
    hosts['second.example'] = () => status(200);
    String? picked;
    unawaited(pick().then((host) => picked = host));
    await tester.pump(ExplorerPicker.answerLimit ~/ 2);
    expect(picked, isNull);
    await tester.pump(ExplorerPicker.answerLimit);
    expect(picked, 'second.example');

    clock.advance(ExplorerPicker.freshFor);
    hosts.clear();
    unawaited(pick().then((host) => picked = host));
    await tester.pump(ExplorerPicker.answerLimit);
    expect(picked, 'first.example');
  });

  test('an answer counts for a while; no answer does not', () async {
    for (final host in ['first.example', 'second.example', 'third.example']) {
      hosts[host] = () => status(503);
    }
    expect(await pick(), 'first.example');

    // The phone is online again: the next link asks at once.
    hosts['second.example'] = () => status(200);
    expect(await pick(), 'second.example');

    asked.clear();
    hosts['first.example'] = () => status(200);
    expect(await pick(), 'second.example');
    expect(asked, isEmpty);

    clock.advance(ExplorerPicker.freshFor);
    expect(await pick(), 'first.example');
  });

  test('a second tap while the explorers answer opens nothing', () async {
    final answer = Completer<http.Response>();
    hosts['first.example'] = () => answer.future;
    final first = pick();
    expect(await pick(), isNull);
    answer.complete(status(200));
    expect(await first, 'first.example');
    expect(await pick(), 'first.example');
  });

  test('a page with no alternative opens without a question', () async {
    final page = _explorer('only.example');
    expect(await picker.pick(page), same(page));
    expect(asked, isEmpty);
  });
}
