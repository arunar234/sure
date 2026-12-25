import 'package:flutter/material.dart';
import '../l10n/app_localizations.dart';
import '../theme/sure_colors.dart';
import '../theme/sure_tokens.dart';
import '../v2/bills_screen.dart';
import '../v2/goals_screen.dart';
import '../v2/spending_screen.dart';
import '../v2/tax_year_screen.dart';
import '../v2/vesting_screen.dart';
import '../widgets/sure_list_group.dart';
import 'amazon_screen.dart';
import 'budgets_screen.dart';
import 'calendar_screen.dart';
import 'cash_flow_screen.dart';
import 'recent_transactions_screen.dart';

class MoreScreen extends StatelessWidget {
  const MoreScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return Scaffold(
      // Setting an explicit ListView padding opts out of the scroll view's
      // automatic safe-area inset, so restore it with SafeArea (keeps the group
      // clear of the status bar / home indicator).
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            SureListGroup(
              children: [
                SureListRow(
                  leading: _iconBadge(context, Icons.event_repeat),
                  title: 'Bills',
                  subtitle: 'Card payments and what repeats, by due date',
                  showChevron: true,
                  onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const BillsScreen())),
                ),
                SureListRow(
                  leading: _iconBadge(context, Icons.bar_chart),
                  title: 'Spending',
                  subtitle: 'Each category against what’s usual',
                  showChevron: true,
                  onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const SpendingScreen())),
                ),
                SureListRow(
                  leading: _iconBadge(context, Icons.flag_outlined),
                  title: 'Goals',
                  subtitle: 'What you are saving toward',
                  showChevron: true,
                  onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const GoalsScreen())),
                ),
                SureListRow(
                  leading: _iconBadge(context, Icons.pie_chart_outline),
                  title: l.moreBudgets,
                  subtitle: l.moreBudgetsSubtitle,
                  showChevron: true,
                  onTap: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (context) => const BudgetsScreen(),
                      ),
                    );
                  },
                ),
                SureListRow(
                  leading: _iconBadge(context, Icons.calendar_month),
                  title: l.moreCalendar,
                  subtitle: l.moreCalendarSubtitle,
                  showChevron: true,
                  onTap: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (context) => const CalendarScreen(),
                      ),
                    );
                  },
                ),
                SureListRow(
                  leading: _iconBadge(context, Icons.insights),
                  title: l.moreCashFlow,
                  subtitle: l.moreCashFlowSubtitle,
                  showChevron: true,
                  onTap: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (context) => const CashFlowScreen(),
                      ),
                    );
                  },
                ),
                SureListRow(
                  leading: _iconBadge(context, Icons.event_available),
                  title: 'Stock vesting',
                  subtitle: 'Coming vests and what they leave after tax',
                  showChevron: true,
                  onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const VestingScreen())),
                ),
                SureListRow(
                  leading: _iconBadge(context, Icons.request_quote_outlined),
                  title: 'Tax year',
                  subtitle: 'Sales, income and an export for your return',
                  showChevron: true,
                  onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const TaxYearScreen())),
                ),
                SureListRow(
                  leading: _iconBadge(context, Icons.receipt_long),
                  title: l.moreRecentTransactions,
                  subtitle: l.moreRecentTransactionsSubtitle,
                  showChevron: true,
                  onTap: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (context) => const RecentTransactionsScreen(),
                      ),
                    );
                  },
                ),
                SureListRow(
                  leading: _iconBadge(context, Icons.local_shipping_outlined),
                  title: l.moreAmazon,
                  subtitle: l.moreAmazonSubtitle,
                  showChevron: true,
                  onTap: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (context) => const AmazonScreen(),
                      ),
                    );
                  },
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _iconBadge(BuildContext context, IconData icon) {
    final palette = SureColors.of(context).palette;
    return Container(
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: palette.surfaceInset,
        borderRadius: BorderRadius.circular(SureTokens.radiusMd),
      ),
      child: Icon(icon, color: palette.textPrimary),
    );
  }
}
