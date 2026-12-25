import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../providers/auth_provider.dart';
import '../providers/privacy_provider.dart';
import '../services/native_bridge.dart';
import '../services/push_service.dart';
import '../v2/alerts_screen.dart';
import '../v2/api.dart';
import 'chat_list_screen.dart';
import '../v2/home_screen.dart';
import '../v2/transactions_screen.dart';
import 'amazon_screen.dart';
import 'budgets_screen.dart';
import 'intro_screen.dart';
import 'more_screen.dart';
import 'settings_screen.dart';
import '../l10n/app_localizations.dart';

class MainNavigationScreen extends StatefulWidget {
  const MainNavigationScreen({super.key});

  @override
  State<MainNavigationScreen> createState() => _MainNavigationScreenState();
}

class _MainNavigationScreenState extends State<MainNavigationScreen> {
  int _currentIndex = 0;

  /// The AI Assistant tab. Hidden in Auditor (not used); set to true to bring
  /// it back. The intro layout always shows it, as that layout is built around chat.
  static const bool _showAssistant = false;

  final _homeKey = GlobalKey<V2HomeScreenState>();
  final _transactionsKey = GlobalKey<V2TransactionsScreenState>();

  @override
  void initState() {
    super.initState();
    if (NativeBridge.isSupported) WidgetsBinding.instance.addPostFrameCallback((_) => _listenForAlerts());
  }

  /// Opens what a tapped notification is about, and keeps this phone
  /// registered for more.
  Future<void> _listenForAlerts() async {
    final auth = context.read<AuthProvider>();
    Future<AuditorApi?> api() async {
      final token = await auth.getValidAccessToken();
      return token == null ? null : AuditorApi(token: token);
    }

    await NativeBridge.instance.onAlertTapped((data) async {
      final client = await api();
      if (client != null && mounted) await openAlertTarget(context, data, client);
    });
    final client = await api();
    if (client != null) await PushService.instance.refresh(client);
  }

  // Main layout tabs, in order. Settings follows the tabs (opened from the gear).
  static const int _transactionsTab = 1;
  static const int _amazonTab = 3;

  List<Widget> _buildScreens(bool introLayout, VoidCallback? onStartChat) {
    if (introLayout) {
      return [IntroScreen(onStartChat: onStartChat), const ChatListScreen(), const SettingsScreen()];
    }
    return [
      V2HomeScreen(
        key: _homeKey,
        onSeeAllTransactions: () => setState(() => _currentIndex = _transactionsTab),
        onReviewUncategorized: () {
          setState(() => _currentIndex = _transactionsTab);
          _transactionsKey.currentState?.showUncategorized();
        },
        onOpenAmazon: () => setState(() => _currentIndex = _amazonTab),
      ),
      V2TransactionsScreen(key: _transactionsKey),
      const BudgetsScreen(),
      const AmazonScreen(),
      const MoreScreen(),
      if (_showAssistant) const ChatListScreen(),
      const SettingsScreen(),
    ];
  }

  Future<void> _handleDestinationSelected(
    int index,
    AuthProvider authProvider,
    bool introLayout,
  ) async {
    // Tapping the tab you're on scrolls it back to the top.
    if (!introLayout && index == _currentIndex) {
      if (index == 0) _homeKey.currentState?.scrollToTop();
      if (index == _transactionsTab) _transactionsKey.currentState?.scrollToTop();
      return;
    }

    final chatIndex = introLayout ? 1 : 5;

    if ((introLayout || _showAssistant) && index == chatIndex && !authProvider.aiEnabled) {
      final enabled = await _showEnableAiPrompt();
      if (!enabled) {
        return;
      }
    }

    if (mounted) {
      setState(() {
        _currentIndex = index;
      });


    }
  }

  Future<void> _handleSelectSettings(AuthProvider authProvider, bool introLayout) async {
    final settingsIndex = introLayout ? 2 : (_showAssistant ? 6 : 5);
    await _handleDestinationSelected(settingsIndex, authProvider, introLayout);
  }

  List<NavigationDestination> _buildDestinations(bool introLayout, AppLocalizations l) {
    if (introLayout) {
      return [
        NavigationDestination(icon: const Icon(Icons.auto_awesome_outlined), selectedIcon: const Icon(Icons.auto_awesome), label: l.navIntro),
        NavigationDestination(icon: const Icon(Icons.chat_bubble_outline), selectedIcon: const Icon(Icons.chat_bubble), label: l.navAssistant),
      ];
    }
    return [
      NavigationDestination(icon: const Icon(Icons.home_outlined), selectedIcon: const Icon(Icons.home), label: l.navHome),
      const NavigationDestination(icon: Icon(Icons.format_list_bulleted), selectedIcon: Icon(Icons.format_list_bulleted), label: 'Transactions'),
      const NavigationDestination(icon: Icon(Icons.pie_chart_outline), selectedIcon: Icon(Icons.pie_chart), label: 'Budgets'),
      const NavigationDestination(icon: Icon(Icons.inventory_2_outlined), selectedIcon: Icon(Icons.inventory_2), label: 'Amazon'),
      NavigationDestination(icon: const Icon(Icons.more_horiz), selectedIcon: const Icon(Icons.more_horiz), label: l.navMore),
      if (_showAssistant)
        NavigationDestination(icon: const Icon(Icons.chat_bubble_outline), selectedIcon: const Icon(Icons.chat_bubble), label: l.navAssistant),
    ];
  }

  PreferredSizeWidget _buildTopBar(AuthProvider authProvider, bool introLayout) {
    return AppBar(
      automaticallyImplyLeading: false,
      toolbarHeight: 48,
      elevation: 0,
      titleSpacing: 0,
      centerTitle: false,
      actionsPadding: EdgeInsets.zero,

      actions: [
        Padding(
          padding: const EdgeInsets.only(right: 12),
          child: Center(
            child: Tooltip(
              message: 'Toggle privacy',
              child: InkWell(
                onTap: () => context.read<PrivacyProvider>().toggle(),
                child: SizedBox(
                  width: 36,
                  height: 36,
                  child: Icon(
                    context.watch<PrivacyProvider>().hidden
                        ? Icons.visibility_off_outlined
                        : Icons.visibility_outlined,
                    semanticLabel: 'Toggle privacy',
                  ),
                ),
              ),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(right: 12),
          child: Center(
            child: InkWell(
              onTap: () {
                _handleSelectSettings(authProvider, introLayout);
              },
              child: const SizedBox(
                width: 36,
                height: 36,
                child: Icon(Icons.settings_outlined),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Future<bool> _showEnableAiPrompt() async {
    final l = AppLocalizations.of(context);
    final authProvider = Provider.of<AuthProvider>(context, listen: false);

    final shouldEnable = await showDialog<bool>(
      context: context,
      builder: (context) {
        final dl = AppLocalizations.of(context);
        return AlertDialog(
          title: Text(dl.navEnableAiChatTitle),
          content: Text(dl.navEnableAiChatContent),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: Text(dl.navEnableAiChatNotNow),
            ),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: Text(dl.navEnableAiChatConfirm),
            ),
          ],
        );
      },
    );

    if (shouldEnable != true) {
      return false;
    }

    final enabled = await authProvider.enableAi();

    if (!enabled && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(authProvider.errorMessage ?? l.navEnableAiChatFailed),
          backgroundColor: Colors.red,
        ),
      );
    }

    return enabled;
  }

  int _resolveBottomSelectedIndex(List<NavigationDestination> destinations) {
    if (destinations.isEmpty) {
      return 0;
    }

    if (_currentIndex < 0) {
      return 0;
    }

    if (_currentIndex >= destinations.length) {
      return destinations.length - 1;
    }

    return _currentIndex;
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return Consumer<AuthProvider>(
      builder: (context, authProvider, _) {
        final introLayout = authProvider.isIntroLayout;
        const chatIndex = 1;
        final screens = _buildScreens(
          introLayout,
          () => _handleDestinationSelected(chatIndex, authProvider, introLayout),
        );
        final destinations = _buildDestinations(introLayout, l);
        final bottomNavIndex = _resolveBottomSelectedIndex(destinations);

        if (_currentIndex >= screens.length) {
          _currentIndex = 0;
        }

        return Scaffold(
          appBar: _buildTopBar(authProvider, introLayout),
          body: IndexedStack(
            index: _currentIndex,
            children: screens,
          ),
          bottomNavigationBar: NavigationBar(
            selectedIndex: bottomNavIndex,
            onDestinationSelected: (index) {
              _handleDestinationSelected(index, authProvider, introLayout);
            },
            destinations: destinations,
          ),
        );
      },
    );
  }
}
