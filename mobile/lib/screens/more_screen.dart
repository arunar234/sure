import 'package:flutter/material.dart';
import '../l10n/app_localizations.dart';
import '../theme/sure_colors.dart';
import '../theme/sure_tokens.dart';
import '../v2/bills_screen.dart';
import '../v2/forecast_screen.dart';
import '../v2/future_screen.dart';
import '../v2/goals_screen.dart';
import '../v2/investments_screen.dart';
import '../v2/recap_screen.dart';
import '../v2/safe_to_spend.dart';
import '../v2/sort_screen.dart';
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
    Widget row(IconData icon, String title, String subtitle, Route<void> Function() route) => SureListRow(
          leading: _iconBadge(context, icon),
          title: title,
          subtitle: subtitle,
          showChevron: true,
          onTap: () => Navigator.push(context, route()),
        );
    Route<void> to(Widget screen) => MaterialPageRoute(builder: (_) => screen);
    const gap = EdgeInsets.only(bottom: 20);
    return Scaffold(
      // Setting an explicit ListView padding opts out of the scroll view's
      // automatic safe-area inset, so restore it with SafeArea (keeps the group
      // clear of the status bar / home indicator).
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            SureListGroup(header: 'Plan', margin: gap, children: [
              row(Icons.account_balance_wallet_outlined, 'Safe to spend', 'What’s left with cards and bills paid', () => to(const SafeToSpendScreen())),
              row(Icons.show_chart, 'Cash ahead', 'Your balance with paychecks and bills to come', () => to(const ForecastScreen())),
              row(Icons.event_repeat, 'Bills', 'Card payments and what repeats, by due date', () => to(const BillsScreen())),
              row(Icons.pie_chart_outline, l.moreBudgets, l.moreBudgetsSubtitle, () => to(const BudgetsScreen())),
              row(Icons.flag_outlined, 'Goals', 'What you are saving toward', () => to(const GoalsScreen())),
              row(Icons.calendar_month, l.moreCalendar, l.moreCalendarSubtitle, () => to(const CalendarScreen())),
            ]),
            SureListGroup(header: 'Look back', margin: gap, children: [
              row(Icons.auto_stories_outlined, 'Monthly recap', 'A month told in a minute', recapRoute),
              row(Icons.bar_chart, 'Spending', 'Each category against what’s usual', () => to(const SpendingScreen())),
              row(Icons.insights, l.moreCashFlow, l.moreCashFlowSubtitle, () => to(const CashFlowScreen())),
              row(Icons.receipt_long, l.moreRecentTransactions, l.moreRecentTransactionsSubtitle, () => to(const RecentTransactionsScreen())),
              row(Icons.request_quote_outlined, 'Tax year', 'Sales, income and an export for your return', () => to(const TaxYearScreen())),
            ]),
            SureListGroup(header: 'Invest', margin: gap, children: [
              row(Icons.trending_up, 'Investments', 'Every holding added up across accounts', () => to(const InvestmentsScreen())),
              row(Icons.landscape_outlined, 'Your future', 'When you could stop working, and what if', () => to(const FutureScreen())),
              row(Icons.event_available, 'Stock vesting', 'Coming vests and what they leave after tax', () => to(const VestingScreen())),
            ]),
            SureListGroup(header: 'Tidy up', children: [
              row(Icons.style_outlined, 'Sort transactions', 'Give what has no category one, a card at a time', () => to(const SortScreen())),
              row(Icons.local_shipping_outlined, l.moreAmazon, l.moreAmazonSubtitle, () => to(const AmazonScreen())),
            ]),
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
