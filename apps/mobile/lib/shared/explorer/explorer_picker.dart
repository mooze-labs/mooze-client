import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:mooze_mobile/app/di/v2_providers.dart' show clockProvider;
import 'package:mooze_mobile/shared/clock/clock.dart';

import 'explorer_page.dart';

final explorerPickerProvider = Provider<ExplorerPicker>((ref) {
  final client = http.Client();
  ref.onDispose(client.close);
  return ExplorerPicker(client: client, clock: ref.watch(clockProvider));
});

/// Picks the explorer that opens a transaction.
///
/// Some explorers refuse the addresses of VPNs and data centers: the link
/// opens and the page does not load. So before one opens, each is asked for
/// the height of its chain, and the first in order that answers opens. The
/// question names no transaction, and is asked only when the user opens a
/// link.
class ExplorerPicker {
  ExplorerPicker({required http.Client client, required Clock clock})
    : _client = client,
      _clock = clock;

  /// How long an explorer may take to answer, and so the longest a link
  /// takes to open.
  static const answerLimit = Duration(seconds: 2);

  /// How long an answer counts for the next links.
  static const freshFor = Duration(minutes: 5);

  final http.Client _client;
  final Clock _clock;

  /// The place in order of the explorer picked, by the check of the
  /// preferred one.
  final _picks = <Uri?, ({int place, DateTime at})>{};

  bool _picking = false;

  /// The page to open for [page]: itself, or the first of its alternatives
  /// that answers. When none answers, the phone may be the one offline, and
  /// [page] opens as it did without the check. Null while an earlier link
  /// is still being picked: a second tap opens nothing.
  Future<ExplorerPage?> pick(ExplorerPage page) async {
    if (_picking) return null;
    final pages = [page, ...page.alternatives];
    if (pages.length == 1) return page;
    final last = _picks[page.check];
    if (last != null && _clock.now().difference(last.at) < freshFor) {
      return pages[last.place];
    }
    _picking = true;
    try {
      // All at once, so an explorer that hangs does not delay the next.
      final answers = [for (final p in pages) _answers(p.check)];
      for (final (place, answer) in answers.indexed) {
        if (!await answer) continue;
        _picks[page.check] = (place: place, at: _clock.now());
        return pages[place];
      }
      return page;
    } finally {
      _picking = false;
    }
  }

  Future<bool> _answers(Uri? check) async {
    if (check == null) return true;
    try {
      final response = await _client.get(check).timeout(answerLimit);
      final status = response.statusCode;
      // 429 is an explorer that works and has too many questions.
      return (status >= 200 && status < 300) || status == 429;
    } on Exception {
      return false;
    }
  }
}
