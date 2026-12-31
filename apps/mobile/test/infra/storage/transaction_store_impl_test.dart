import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_mobile/domain/entities/chain.dart';
import 'package:mooze_mobile/domain/entities/transaction.dart';
import 'package:mooze_mobile/infra/db/transaction_database.dart';
import 'package:mooze_mobile/infra/storage/transaction_store_impl.dart';
import 'package:sqlite3/sqlite3.dart';

const _paths = MethodChannel('plugins.flutter.io/path_provider');

Transaction _tx(String id, {int confirmations = 0, String? label}) =>
    Transaction(
      id: id,
      chain: ChainId.liquid,
      direction: TransactionDirection.incoming,
      status: TransactionStatus.confirmed,
      amountSat: 1000,
      feeSat: 40,
      timestamp: DateTime(2026),
      confirmations: confirmations,
      label: label,
    );

void main() {
  final messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  late Directory dir;
  late TransactionDatabase database;
  late SqliteTransactionStore store;

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('transaction_store');
    messenger.setMockMethodCallHandler(_paths, (_) async => dir.path);
    database = await TransactionDatabase.open();
    store = SqliteTransactionStore(database);
  });

  tearDown(() async {
    messenger.setMockMethodCallHandler(_paths, null);
    await store.dispose();
    database.db.dispose();
    dir.deleteSync(recursive: true);
  });

  Future<Map<String, Transaction>> stored() async => {
    for (final tx in (await store.list()).getOrElse((f) => throw f)) tx.id: tx,
  };

  test('a batch is stored in one commit', () async {
    var commits = 0;
    database.db.commitFilter = () {
      commits++;
      return true;
    };

    final result = await store.upsertAll([
      for (var i = 0; i < 20; i++) _tx('tx-$i'),
    ]);

    expect(result.isRight(), isTrue);
    expect(commits, 1);
    // Another connection sees it: the batch is not left open.
    final other = sqlite3.open(database.path, mode: OpenMode.readOnly);
    addTearDown(other.dispose);
    expect(
      other.select('SELECT COUNT(*) AS n FROM transactions').first['n'],
      20,
    );
  });

  test('the same row twice in a batch merges as in two writes', () async {
    await store.upsertAll([
      _tx('tx', label: 'rent'),
      _tx('tx', confirmations: 2),
    ]);

    final tx = (await stored()).values.single;
    expect((tx.confirmations, tx.label), (2, 'rent'));
  });

  test(
    'a batch that fails leaves nothing, and the next one is stored',
    () async {
      database.db.execute(
        "CREATE TRIGGER refuse BEFORE INSERT ON transactions "
        "WHEN NEW.id = 'bad' BEGIN SELECT RAISE(ABORT, 'refused'); END",
      );

      final failed = await store.upsertAll([_tx('good'), _tx('bad')]);
      expect(failed.isLeft(), isTrue);
      expect(await stored(), isEmpty);

      final next = await store.upsertAll([_tx('later')]);
      expect(next.isRight(), isTrue);
      expect((await stored()).keys, ['later']);
    },
  );
}
