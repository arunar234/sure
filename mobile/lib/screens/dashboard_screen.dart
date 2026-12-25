import 'dart:async';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../models/account.dart';
import '../providers/auth_provider.dart';
import '../providers/accounts_provider.dart';
import '../providers/transactions_provider.dart';
import '../services/bank_sync_service.dart';
import '../services/log_service.dart';
import '../services/preferences_service.dart';
import '../widgets/account_card.dart';
import '../widgets/connectivity_banner.dart';
import '../widgets/net_worth_card.dart';
import '../widgets/currency_filter.dart';
import '../widgets/sure_button.dart';
import '../widgets/sure_icon.dart';
import '../theme/sure_colors.dart';
import '../theme/sure_spacing.dart';
import '../theme/sure_tokens.dart';
import '../theme/sure_typography.dart';
import 'transactions_list_screen.dart';
import '../l10n/app_localizations.dart';

class DashboardScreen extends StatefulWidget {
  const DashboardScreen({super.key});

  @override
  DashboardScreenState createState() => DashboardScreenState();
}

class DashboardScreenState extends State<DashboardScreen> with WidgetsBindingObserver {
  final LogService _log = LogService.instance;
  bool _showSyncSuccess = false;
  int _previousPendingCount = 0;
  Timer? _syncSuccessTimer;
  TransactionsProvider? _transactionsProvider;

  // Filter state
  AccountFilter _accountFilter = AccountFilter.all;
  Set<String> _selectedCurrencies = {};

  // Group by type state
  bool _groupByType = false;
  final Set<String> _collapsedGroups = {};

  // Fresh data on open: a server bank sync at most this often, and a balance
  // refresh on resume when the shown data is older than [_staleAfter].
  static const _bankSyncEvery = Duration(minutes: 10);
  static const _staleAfter = Duration(minutes: 1);
  final BankSyncService _bankSync = BankSyncService();
  DateTime? _lastBankSync;
  bool _bankSyncRunning = false;
  Timer? _agoTicker;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _loadPreferences();
    _refreshEverything();
    // Keeps the "Updated 2 min ago" label current.
    _agoTicker = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted) setState(() {});
    });

    // Listen for sync completion to show success indicator
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _transactionsProvider = Provider.of<TransactionsProvider>(context, listen: false);
      _previousPendingCount = _transactionsProvider?.pendingCount ?? 0;
      _transactionsProvider?.addListener(_onTransactionsChanged);
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _agoTicker?.cancel();
    _syncSuccessTimer?.cancel();
    _transactionsProvider?.removeListener(_onTransactionsChanged);
    super.dispose();
  }

  void _onTransactionsChanged() {
    final transactionsProvider = _transactionsProvider;
    if (transactionsProvider == null || !mounted) {
      return;
    }

    final currentPendingCount = transactionsProvider.pendingCount;

    // Show sync success when pending count decreased (local transactions uploaded)
    if (_previousPendingCount > 0 && currentPendingCount < _previousPendingCount) {
      _showSyncSuccessIndicator();
    }

    _previousPendingCount = currentPendingCount;
  }

  void _showSyncSuccessIndicator() {
    _syncSuccessTimer?.cancel();

    setState(() {
      _showSyncSuccess = true;
    });

    _syncSuccessTimer = Timer(const Duration(seconds: 3), () {
      if (mounted) {
        setState(() {
          _showSyncSuccess = false;
        });
      }
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    final updated = context.read<AccountsProvider>().lastUpdated;
    if (updated == null || DateTime.now().difference(updated) > _staleAfter) {
      _refreshEverything();
    }
  }

  /// Shows saved balances at once, fetches the latest from the server, then
  /// asks the server to pull from the banks and refetches when that's done.
  Future<void> _refreshEverything({bool forceBankSync = false}) async {
    await _loadAccounts();
    if (!mounted || _bankSyncRunning) return;
    final last = _lastBankSync;
    if (!forceBankSync && last != null && DateTime.now().difference(last) < _bankSyncEvery) {
      return;
    }

    final token = await context.read<AuthProvider>().getValidAccessToken();
    if (token == null || !mounted) return;
    setState(() => _bankSyncRunning = true);
    _lastBankSync = DateTime.now();
    final completed = await _bankSync.syncAndWait(accessToken: token);
    if (!mounted) return;
    setState(() => _bankSyncRunning = false);
    if (completed) await _loadAccounts();
  }

  Future<void> _loadAccounts() async {
    final authProvider = Provider.of<AuthProvider>(context, listen: false);
    final accountsProvider = Provider.of<AccountsProvider>(context, listen: false);
    
    final accessToken = await authProvider.getValidAccessToken();
    if (accessToken == null) {
      // Token is invalid, redirect to login
      await authProvider.logout();
      return;
    }

    await accountsProvider.fetchAccounts(accessToken: accessToken, forceSync: true);
    
    // Check if unauthorized
    if (accountsProvider.errorMessage == 'unauthorized') {
      await authProvider.logout();
    }
  }

  Future<void> _loadPreferences() async {
    final groupByType = await PreferencesService.instance.getGroupByType();
    if (mounted) {
      setState(() {
        _groupByType = groupByType;
      });
    }
  }

  void reloadPreferences() {
    _loadPreferences();
  }

  Future<void> _handleRefresh() async {
    await _performManualSync();
  }

  Future<void> _performManualSync() async {
    final authProvider = Provider.of<AuthProvider>(context, listen: false);
    final transactionsProvider = Provider.of<TransactionsProvider>(context, listen: false);
    final l = AppLocalizations.of(context);
    final palette = SureColors.of(context).palette;

    final accessToken = await authProvider.getValidAccessToken();
    if (accessToken == null) {
      await authProvider.logout();
      return;
    }

    // Show syncing indicator
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Row(
            children: [
              const SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  valueColor: AlwaysStoppedAnimation<Color>(Colors.white),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(child: Text(l.dashboardSyncing)),
            ],
          ),
          duration: const Duration(seconds: 30),
        ),
      );
    }

    try {
      // Perform full sync: upload pending, download from server, sync accounts
      await transactionsProvider.syncTransactions(accessToken: accessToken);

      // Reload accounts, then pull the latest from the banks.
      await _refreshEverything(forceBankSync: true);

      if (mounted) {
        ScaffoldMessenger.of(context).clearSnackBars();
        if (transactionsProvider.error != null) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Row(
                children: [
                  SureIcon(SureIcons.circleAlert, color: palette.textInverse),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      l.dashboardSyncFailed,
                      style: TextStyle(color: palette.textInverse),
                    ),
                  ),
                ],
              ),
              backgroundColor: palette.destructive,
              duration: const Duration(seconds: 3),
            ),
          );
        } else {
          _showSyncSuccessIndicator();
        }
      }
    } catch (e) {
      _log.error('DashboardScreen', 'Error in _performManualSync: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).clearSnackBars();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Row(
              children: [
                SureIcon(SureIcons.circleAlert, color: palette.textInverse),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    l.dashboardSyncError,
                    style: TextStyle(color: palette.textInverse),
                  ),
                ),
              ],
            ),
            backgroundColor: palette.destructive,
            duration: const Duration(seconds: 3),
          ),
        );
      }
    }
  }

  String _formatAmount(String currency, double amount) {
    final symbol = _getCurrencySymbol(currency);
    final isSmallAmount = amount.abs() < 1 && amount != 0;
    final formattedAmount = amount.toStringAsFixed(isSmallAmount ? 4 : 0);

    // Split into integer and decimal parts
    final parts = formattedAmount.split('.');
    final integerPart = parts[0].replaceAllMapped(
      RegExp(r'(\d{1,3})(?=(\d{3})+(?!\d))'),
      (Match m) => '${m[1]},',
    );

    final finalAmount = parts.length > 1 ? '$integerPart.${parts[1]}' : integerPart;
    return '$symbol$finalAmount $currency';
  }

  Set<String> _getAllCurrencies(AccountsProvider accountsProvider) {
    final currencies = <String>{};
    for (var account in accountsProvider.accounts) {
      currencies.add(account.currency);
    }
    return currencies;
  }

  List<Account> _getFilteredAccounts(AccountsProvider accountsProvider) {
    var accounts = accountsProvider.accounts.toList();

    // Filter by account type
    switch (_accountFilter) {
      case AccountFilter.assets:
        accounts = accounts.where((a) => a.isAsset).toList();
        break;
      case AccountFilter.liabilities:
        accounts = accounts.where((a) => a.isLiability).toList();
        break;
      case AccountFilter.all:
        // Show all accounts (assets and liabilities)
        accounts = accounts.where((a) => a.isAsset || a.isLiability).toList();
        break;
    }

    // Filter by currency if any selected
    if (_selectedCurrencies.isNotEmpty) {
      accounts = accounts.where((a) => _selectedCurrencies.contains(a.currency)).toList();
    }

    return accounts;
  }

  String _getCurrencySymbol(String currency) {
    switch (currency.toUpperCase()) {
      case 'USD':
        return '\$';
      case 'TWD':
        return '\$';
      case 'BTC':
        return '₿';
      case 'ETH':
        return 'Ξ';
      case 'EUR':
        return '€';
      case 'GBP':
        return '£';
      case 'JPY':
        return '¥';
      case 'CNY':
        return '¥';
      default:
        return ' ';
    }
  }

  /// Opens the account's transactions (new ones are added from there).
  Future<void> _openAccount(Account account) async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => TransactionsListScreen(account: account),
      ),
    );

    // Refresh accounts when returning from transaction list
    if (mounted) {
      await _loadAccounts();
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final palette = SureColors.of(context).palette;

    return Scaffold(
      body: Column(
        children: [
          const ConnectivityBanner(),
          if (_showSyncSuccess)
            AnimatedOpacity(
              opacity: _showSyncSuccess ? 1.0 : 0.0,
              duration: const Duration(milliseconds: 300),
              child: Container(
                padding: const EdgeInsets.symmetric(
                    horizontal: SureSpacing.xl, vertical: SureSpacing.sm),
                color: palette.success.withValues(alpha: 0.1),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    SureIcon(
                      SureIcons.cloudCheck,
                      color: palette.success,
                      size: 18,
                    ),
                    const SizedBox(width: SureSpacing.md),
                    Text(
                      l.dashboardSynced,
                      style: TextStyle(
                          color: palette.success, fontSize: SureTypography.sm),
                    ),
                  ],
                ),
              ),
            ),
          Expanded(
            child: Consumer2<AuthProvider, AccountsProvider>(
              builder: (context, authProvider, accountsProvider, _) {
                // Show loading state during initialization or when loading
                if (accountsProvider.isInitializing || accountsProvider.isLoading) {
                  return const Center(
                    child: CircularProgressIndicator(),
                  );
                }

          // Show error state
          if (accountsProvider.errorMessage != null && 
              accountsProvider.errorMessage != 'unauthorized') {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    SureIcon(
                      SureIcons.circleAlert,
                      size: 64,
                      color: palette.destructive,
                    ),
                    const SizedBox(height: SureSpacing.xl),
                    Text(
                      l.dashboardErrorLoadingAccounts,
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                    const SizedBox(height: SureSpacing.md),
                    Text(
                      accountsProvider.errorMessage!,
                      style: TextStyle(color: palette.textSecondary),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: SureSpacing.xxxl),
                    SureButton(
                      label: l.commonTryAgain,
                      onPressed: _handleRefresh,
                      leading: const SureIcon(SureIcons.refresh, size: 18),
                    ),
                  ],
                ),
              ),
            );
          }

          // Show empty state
          if (accountsProvider.accounts.isEmpty) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    SureIcon(
                      SureIcons.wallet,
                      size: 64,
                      color: palette.textSubdued,
                    ),
                    const SizedBox(height: SureSpacing.xl),
                    Text(
                      l.dashboardNoAccounts,
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                    const SizedBox(height: SureSpacing.md),
                    Text(
                      l.dashboardNoAccountsSubtitle,
                      style: TextStyle(color: palette.textSecondary),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: SureSpacing.xxxl),
                    SureButton(
                      label: l.commonRefresh,
                      onPressed: _handleRefresh,
                      leading: const SureIcon(SureIcons.refresh, size: 18),
                    ),
                  ],
                ),
              ),
            );
          }

          // Show accounts list
          return RefreshIndicator.adaptive(
            onRefresh: _handleRefresh,
            child: CustomScrollView(
              slivers: [
                // Net Worth Card with Asset/Liability filter
                SliverToBoxAdapter(
                  child: NetWorthCard(
                    assetTotalsByCurrency: accountsProvider.assetTotalsByCurrency,
                    liabilityTotalsByCurrency: accountsProvider.liabilityTotalsByCurrency,
                    currentFilter: _accountFilter,
                    onFilterChanged: (filter) {
                      setState(() {
                        _accountFilter = filter;
                      });
                    },
                    formatAmount: _formatAmount,
                    netWorthFormatted: accountsProvider.netWorthFormatted,
                    isStale: accountsProvider.isBalanceSheetStale,
                  ),
                ),

                SliverToBoxAdapter(
                  child: _FreshnessLine(
                    lastUpdated: accountsProvider.lastUpdated,
                    refreshing: accountsProvider.isRefreshing,
                    bankSyncing: _bankSyncRunning,
                  ),
                ),

                // Currency filter
                SliverToBoxAdapter(
                  child: CurrencyFilter(
                    availableCurrencies: _getAllCurrencies(accountsProvider),
                    selectedCurrencies: _selectedCurrencies,
                    onSelectionChanged: (currencies) {
                      setState(() {
                        _selectedCurrencies = currencies;
                      });
                    },
                  ),
                ),

                // Spacing
                const SliverToBoxAdapter(
                  child: SizedBox(height: 8),
                ),

                // Filtered accounts section
                ..._buildFilteredAccountsSection(accountsProvider),

                // Bottom padding
                const SliverToBoxAdapter(
                  child: SizedBox(height: 24),
                ),
              ],
            ),
          );
              },
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _buildFilteredAccountsSection(AccountsProvider accountsProvider) {
    final filteredAccounts = _getFilteredAccounts(accountsProvider);
    final l = AppLocalizations.of(context);

    final palette = SureColors.of(context).palette;

    if (filteredAccounts.isEmpty) {
      return [
        SliverToBoxAdapter(
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(SureSpacing.huge),
              child: Column(
                children: [
                  SureIcon(
                    SureIcons.wallet,
                    size: 48,
                    color: palette.textSubdued,
                  ),
                  const SizedBox(height: SureSpacing.xl),
                  Text(
                    l.dashboardFilterEmpty,
                    style: TextStyle(
                      color: palette.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ];
    }

    // Sort accounts: by type, then currency, then balance
    filteredAccounts.sort((a, b) {
      if (a.isAsset && !b.isAsset) return -1;
      if (!a.isAsset && b.isAsset) return 1;
      int typeComparison = a.accountType.compareTo(b.accountType);
      if (typeComparison != 0) return typeComparison;
      int currencyComparison = a.currency.compareTo(b.currency);
      if (currencyComparison != 0) return currencyComparison;
      return b.balanceAsDouble.compareTo(a.balanceAsDouble);
    });

    if (_groupByType) {
      return _buildGroupedAccountsList(filteredAccounts);
    }

    return _buildFlatAccountsList(filteredAccounts);
  }

  List<Widget> _buildFlatAccountsList(List<Account> accounts) {
    return [
      SliverPadding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        sliver: SliverList(
          delegate: SliverChildBuilderDelegate(
            (context, index) {
              final account = accounts[index];
              return AccountCard(
                account: account,
                onTap: () => _openAccount(account),
              );
            },
            childCount: accounts.length,
          ),
        ),
      ),
    ];
  }

  /// The group's net-worth total in its currency (accounts excluded from net
  /// worth left out), or null when it mixes currencies.
  String? _groupSubtotal(List<Account> accounts) {
    final counted = accounts.where((a) => !a.excludeFromNetWorth).toList();
    final currencies = counted.map((a) => a.currency).toSet();
    if (currencies.length != 1) return null;
    final total = counted.fold<double>(0, (sum, a) => sum + a.balanceAsDouble);
    return _formatAmount(currencies.first, total);
  }

  List<Widget> _buildGroupedAccountsList(List<Account> accounts) {
    // Group accounts by accountType
    final groups = <String, List<Account>>{};
    for (final account in accounts) {
      groups.putIfAbsent(account.accountType, () => []).add(account);
    }

    final slivers = <Widget>[];
    for (final entry in groups.entries) {
      final accountType = entry.key;
      final groupAccounts = entry.value;
      final isCollapsed = _collapsedGroups.contains(accountType);

      // Use first account to get display name and icon
      final displayName = groupAccounts.first.displayAccountType;

      slivers.add(
        SliverToBoxAdapter(
          child: _CollapsibleTypeHeader(
            title: displayName,
            count: groupAccounts.length,
            subtotal: _groupSubtotal(groupAccounts),
            accountType: accountType,
            isCollapsed: isCollapsed,
            onToggle: () {
              setState(() {
                if (isCollapsed) {
                  _collapsedGroups.remove(accountType);
                } else {
                  _collapsedGroups.add(accountType);
                }
              });
            },
          ),
        ),
      );

      if (!isCollapsed) {
        slivers.add(
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            sliver: SliverList(
              delegate: SliverChildBuilderDelegate(
                (context, index) {
                  final account = groupAccounts[index];
                  return AccountCard(
                    account: account,
                    onTap: () => _openAccount(account),
                  );
                },
                childCount: groupAccounts.length,
              ),
            ),
          ),
        );
      }
    }

    return slivers;
  }
}

class _CollapsibleTypeHeader extends StatelessWidget {
  final String title;
  final int count;
  final String? subtotal;
  final String accountType;
  final bool isCollapsed;
  final VoidCallback onToggle;

  const _CollapsibleTypeHeader({
    required this.title,
    required this.count,
    this.subtotal,
    required this.accountType,
    required this.isCollapsed,
    required this.onToggle,
  });

  String _getTypeIconName() {
    switch (accountType) {
      case 'depository':
        return SureIcons.landmark;
      case 'credit_card':
        return SureIcons.creditCard;
      case 'investment':
        return SureIcons.trendingUp;
      case 'loan':
        return SureIcons.receipt;
      case 'property':
        return SureIcons.house;
      case 'vehicle':
        return SureIcons.car;
      case 'crypto':
        return SureIcons.bitcoin;
      case 'other_asset':
        return SureIcons.shapes;
      case 'other_liability':
        return SureIcons.handCoins;
      default:
        return SureIcons.wallet;
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = SureColors.of(context).palette;

    return InkWell(
      onTap: onToggle,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
            SureSpacing.xl, SureSpacing.xl, SureSpacing.xl, SureSpacing.md),
        child: Row(
          children: [
            SureIcon(
              _getTypeIconName(),
              size: 18,
              color: palette.textSubdued,
            ),
            const SizedBox(width: SureSpacing.lg),
            Text(
              title,
              style: Theme.of(context).textTheme.titleSmall?.copyWith(
                    fontWeight: SureTokens.weightMedium,
                  ),
            ),
            const SizedBox(width: SureSpacing.md),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
              decoration: BoxDecoration(
                color: palette.surfaceInset,
                borderRadius: BorderRadius.circular(SureTokens.radiusLg),
              ),
              child: Text(
                count.toString(),
                style: TextStyle(
                  color: palette.textSecondary,
                  fontWeight: SureTokens.weightMedium,
                  fontSize: SureTypography.xs,
                ),
              ),
            ),
            const Spacer(),
            if (subtotal != null) ...[
              Text(
                subtotal!,
                style: TextStyle(
                  color: palette.textSecondary,
                  fontWeight: SureTokens.weightMedium,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              const SizedBox(width: SureSpacing.md),
            ],
            SureIcon(
              isCollapsed ? SureIcons.chevronDown : SureIcons.chevronUp,
              size: SureIconSize.md,
              color: palette.textSubdued,
            ),
          ],
        ),
      ),
    );
  }
}

/// "Updated 2 min ago" under the net worth, or what is refreshing right now.
class _FreshnessLine extends StatelessWidget {
  const _FreshnessLine({required this.lastUpdated, required this.refreshing, required this.bankSyncing});

  final DateTime? lastUpdated;
  final bool refreshing;
  final bool bankSyncing;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final palette = SureColors.of(context).palette;
    final String text;
    if (bankSyncing) {
      text = l.dashboardCheckingBanks;
    } else if (refreshing) {
      text = l.dashboardUpdating;
    } else if (lastUpdated == null) {
      text = l.dashboardShowingSaved;
    } else {
      final minutes = DateTime.now().difference(lastUpdated!).inMinutes;
      text = minutes < 1
          ? l.dashboardUpdatedJustNow
          : minutes < 60
              ? l.dashboardUpdatedMinutesAgo(minutes)
              : l.dashboardUpdatedHoursAgo(minutes ~/ 60);
    }
    final busy = bankSyncing || refreshing;
    return Padding(
      padding: const EdgeInsets.fromLTRB(SureSpacing.xl, 0, SureSpacing.xl, SureSpacing.sm),
      child: Row(
        children: [
          if (busy)
            SizedBox(
              width: 12,
              height: 12,
              child: CircularProgressIndicator(strokeWidth: 1.5, color: palette.textSubdued),
            )
          else
            Icon(Icons.check_circle_outline, size: 14, color: palette.textSubdued),
          const SizedBox(width: SureSpacing.sm),
          Text(text, style: TextStyle(fontSize: SureTypography.xs, color: palette.textSubdued)),
        ],
      ),
    );
  }
}
