import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mooze_mobile/features/cross_chain/presentation/providers/history/cross_chain_history_provider.dart';
import 'package:mooze_mobile/features/cross_chain/presentation/providers/history/sideshift_swap_history_provider.dart';
import 'package:mooze_mobile/features/cross_chain/presentation/widgets/history/cross_chain_history_section.dart';
import 'package:mooze_mobile/features/transaction_history/presentation/providers/transaction_history_view_provider.dart';
import 'package:mooze_mobile/features/transaction_history/presentation/widgets/unknown_asset_activity_tile.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/v2_legacy_transactions_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/visibility_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/home/transaction_list.dart';
import 'package:mooze_mobile/features/transaction_history/widgets/transaction_filter.dart';
import 'package:mooze_mobile/features/transaction_history/widgets/asset_filter_entity.dart';
import 'package:mooze_mobile/features/transaction_history/widgets/filter_glass_widgets.dart';
import 'package:mooze_mobile/shared/widgets/backdrop_page_scaffold.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';
import 'package:mooze_mobile/shared/connectivity/widgets/offline_indicator.dart';
import 'package:mooze_mobile/shared/connectivity/widgets/offline_price_info_overlay.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';

class TransactionHistoryScreen extends ConsumerStatefulWidget {
  const TransactionHistoryScreen({super.key});

  @override
  ConsumerState<TransactionHistoryScreen> createState() =>
      _TransactionHistoryScreenState();
}

class _TransactionHistoryScreenState
    extends ConsumerState<TransactionHistoryScreen> {
  TransactionFiltersEntity _filters = TransactionFiltersEntity();
  List<AssetEntity> _allAssets = [];

  @override
  void initState() {
    super.initState();
    _allAssets =
        Asset.values
            .map(
              (asset) => AssetEntity(
                id: asset.id,
                name: asset.name,
                iconPath: asset.iconPath,
              ),
            )
            .toList();
  }

  void _openFilterSheet() async {
    final result = await showTransactionFilterDraggableSheet(
      contextFlow: context,
      start: _filters.startDate,
      end: _filters.endDate,
      assets: _allAssets,
      filters: _filters,
    );
    if (result != null) {
      setState(() {
        _filters = result;
      });
    }
  }

  void _clearFilters() {
    setState(() {
      _filters = TransactionFiltersEntity();
    });
  }

  bool get _hasActiveFilters {
    return _filters.filter != null && _filters.filter!.isNotEmpty ||
        _filters.startDate != null ||
        _filters.endDate != null ||
        (_filters.orderByMostRecent != null && !_filters.orderByMostRecent!);
  }

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    return BackdropPageScaffold(
      title: t.tx_history_title,
      leading: BackButton(
        onPressed: () {
          context.pop();
        },
      ),
      actions: [
        OfflineIndicator(onTap: () => OfflinePriceInfoOverlay.show(context)),
        HistoryFilterButton(
          active: _hasActiveFilters,
          onPressed: _openFilterSheet,
          tooltip: t.tx_filter_title,
        ),
        const SizedBox(width: 8),
      ],
      body: RefreshIndicator(
        onRefresh: () async {
          ref.invalidate(v2LegacyTransactionsProvider);
          try {
            await ref.read(v2LegacyTransactionsProvider.future);
          } catch (_) {}
        },
        // A lazy list: only the rows on screen are built, so a long history
        // opens and scrolls without building every row.
        child: CustomScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(
                BackdropPageScaffold.gutter,
                8,
                BackdropPageScaffold.gutter,
                0,
              ),
              sliver: Consumer(
                builder: (context, ref, _) {
                  final transactionHistory = ref.watch(
                    v2LegacyTransactionsProvider,
                  );
                  final isVisible = ref.watch(isVisibleProvider);
                  // The cross-chain transfers and the swaps through
                  // SideShift above the rows, as on the home list. The
                  // filters are about the wallet's own transactions, so a
                  // filtered list leaves them out.
                  final crossChain = _hasActiveFilters
                      ? const <Never>[]
                      : ref.watch(crossChainHistoryProvider);
                  final sideshiftSwaps = _hasActiveFilters
                      ? const <Never>[]
                      : ref.watch(sideshiftSwapHistoryProvider);
                  return transactionHistory.when(
                    data: (transactions) {
                          // Filtered and sorted once per filter state, not
                          // on every build.
                          final view = ref.watch(
                            transactionHistoryViewProvider(_filters),
                          );
                          final filteredTransactions = view.transactions;

                            if (filteredTransactions.isEmpty) {
                              return SliverToBoxAdapter(
                                child: Column(
                                  children: [
                                    if (_hasActiveFilters)
                                      ActiveFiltersBar(
                                        icon: Icons.info_outline_rounded,
                                        text: t.tx_history_filters_active(
                                          _getActiveFiltersDescription(),
                                        ),
                                        clearLabel: t.tx_history_clear,
                                        onClear: _clearFilters,
                                      ),
                                    if (crossChain.isEmpty &&
                                        sideshiftSwaps.isEmpty)
                                      const EmptyTransactionList(glass: true)
                                    else
                                      CrossChainHistorySection(
                                        transfers: crossChain,
                                        swaps: sideshiftSwaps,
                                      ),
                                    // Transfers of assets Mooze does not
                                    // know: never money rows, shown apart.
                                    const UnknownAssetActivitySection(),
                                    SizedBox(height: _listBottomSpace(context)),
                                  ],
                                ),
                              );
                            }

                            return SliverTransactionList(
                              items: view.items,
                              isVisible: isVisible,
                              leading: [
                                CrossChainHistorySection(
                                  transfers: crossChain,
                                  swaps: sideshiftSwaps,
                                ),
                                if (_hasActiveFilters)
                                  ActiveFiltersBar(
                                    text: t.tx_history_filter_count(
                                      filteredTransactions.length,
                                      transactions.length,
                                      _getActiveFiltersDescription().isNotEmpty
                                          ? _getActiveFiltersDescription()
                                          : t.tx_history_filter_default,
                                    ),
                                    clearLabel: t.tx_history_clear,
                                    onClear: _clearFilters,
                                  ),
                              ],
                              trailing: [
                                const UnknownAssetActivitySection(),
                                SizedBox(height: _listBottomSpace(context)),
                              ],
                            );
                          },
                    error: (err, stackTrace) =>
                        SliverToBoxAdapter(child: ErrorTransactionList()),
                    loading: () => const SliverToBoxAdapter(
                      child: LoadingTransactionList(glass: true),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  String _getActiveFiltersDescription() {
    final t = AppLocalizations.of(context);
    List<String> descriptions = [];

    final type = _filters.filter?['type'] as String?;
    if (type != null && type != 'all') {
      switch (type) {
        case 'send':
          descriptions.add(t.tx_type_send);
          break;
        case 'receive':
          descriptions.add(t.tx_type_receive);
          break;
        case 'swap':
          descriptions.add(t.tx_type_swap);
          break;
        case 'refund':
          descriptions.add(t.tx_history_filter_refunds);
          break;
      }
    }

    final assetIds = _filters.filter?['assets'] as List<String>?;
    if (assetIds != null && assetIds.isNotEmpty) {
      final assetNames = assetIds
          .map((id) => Asset.tryFromId(id)?.ticker)
          .nonNulls
          .join(', ');
      descriptions.add(assetNames);
    }

    if (_filters.startDate != null || _filters.endDate != null) {
      if (_filters.startDate != null && _filters.endDate != null) {
        descriptions.add(
          '${_formatDate(_filters.startDate!)} - ${_formatDate(_filters.endDate!)}',
        );
      } else if (_filters.startDate != null) {
        descriptions.add(
          t.tx_history_filter_from(_formatDate(_filters.startDate!)),
        );
      } else if (_filters.endDate != null) {
        descriptions.add(
          t.tx_history_filter_until(_formatDate(_filters.endDate!)),
        );
      }
    }

    if (_filters.orderByMostRecent != null && !_filters.orderByMostRecent!) {
      descriptions.add(t.tx_history_filter_oldest_first);
    }

    return descriptions.join(' • ');
  }

  /// Space under the list, so its end clears the floating navigation
  /// capsule that overlaps the page.
  double _listBottomSpace(BuildContext context) =>
      MediaQuery.paddingOf(context).bottom + 24;

  String _formatDate(DateTime date) {
    return "${date.day.toString().padLeft(2, '0')}/${date.month.toString().padLeft(2, '0')}/${date.year}";
  }
}
