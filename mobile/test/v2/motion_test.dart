import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sure_mobile/theme/sure_theme.dart';
import 'package:sure_mobile/v2/ui.dart';

Widget app(Widget child, {bool reduceMotion = false}) => MaterialApp(
      theme: SureTheme.dark,
      home: MediaQuery(data: MediaQueryData(size: const Size(400, 800), disableAnimations: reduceMotion), child: Scaffold(body: Center(child: child))),
    );

void main() {
  testWidgets('letting go early drains the hold; holding through confirms once', (tester) async {
    var confirmed = 0;
    await tester.pumpWidget(app(V2HoldButton(label: 'Delete', onConfirmed: () => confirmed++)));

    var finger = await tester.startGesture(tester.getCenter(find.byType(V2HoldButton)));
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump(const Duration(milliseconds: 500));
    await finger.up();
    await tester.pumpAndSettle();
    expect(confirmed, 0);

    finger = await tester.startGesture(tester.getCenter(find.byType(V2HoldButton)));
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump(const Duration(milliseconds: 1200));
    expect(confirmed, 1);
    await finger.up();
    await tester.pumpAndSettle();
    expect(confirmed, 1);
  });

  testWidgets('scrolling that starts on a hold button cancels it', (tester) async {
    var confirmed = 0;
    await tester.pumpWidget(app(ListView(children: [
      const SizedBox(height: 300),
      V2HoldButton(label: 'Delete', onConfirmed: () => confirmed++),
      const SizedBox(height: 1200),
    ])));
    final finger = await tester.startGesture(tester.getCenter(find.byType(V2HoldButton)));
    await tester.pump(const Duration(milliseconds: 200));
    await finger.moveBy(const Offset(0, -60));
    await tester.pump(const Duration(milliseconds: 1500));
    await finger.up();
    await tester.pumpAndSettle();
    expect(confirmed, 0);
  });

  testWidgets('VoiceOver can confirm without holding', (tester) async {
    final semantics = tester.ensureSemantics();
    var confirmed = 0;
    await tester.pumpWidget(app(V2HoldButton(label: 'Delete', onConfirmed: () => confirmed++)));
    tester.semantics.tap(find.semantics.byLabel('Delete'));
    await tester.pump();
    expect(confirmed, 1);
    semantics.dispose();
  });

  testWidgets('the switch reports its state and toggles', (tester) async {
    final semantics = tester.ensureSemantics();
    var on = false;
    await tester.pumpWidget(app(StatefulBuilder(builder: (_, set) => V2Switch(value: on, onChanged: (v) => set(() => on = v)))));
    expect(tester.getSize(find.byType(V2Switch)).height, greaterThanOrEqualTo(44));
    await tester.tap(find.byType(V2Switch));
    await tester.pumpAndSettle();
    expect(on, isTrue);
    expect(tester.getSemantics(find.byType(V2Switch)), matchesSemantics(hasToggledState: true, isToggled: true, hasEnabledState: true, isEnabled: true, hasTapAction: true));
    semantics.dispose();
  });

  testWidgets('the pill glides to the chosen chip, and jumps under Reduce Motion', (tester) async {
    for (final reduce in [false, true]) {
      var selected = 1;
      await tester.pumpWidget(app(StatefulBuilder(
        key: ValueKey(reduce),
        builder: (_, set) => V2Chips<int>(options: const [(1, 'One'), (2, 'A longer one'), (3, 'Three')], selected: selected, onSelected: (v) => set(() => selected = v)),
      ), reduceMotion: reduce));
      await tester.pumpAndSettle();
      final pill = find.descendant(of: find.byType(AnimatedPositioned), matching: find.byType(DecoratedBox)).first;
      final from = tester.getRect(pill);
      await tester.tap(find.text('A longer one'));
      await tester.pump(); // selection
      await tester.pump(); // measured target
      await tester.pump(const Duration(milliseconds: 90));
      final mid = tester.getRect(pill);
      await tester.pumpAndSettle();
      final to = tester.getRect(pill);
      expect(to.left, greaterThan(from.left));
      expect(to.width, greaterThan(from.width));
      reduce ? expect(mid, to) : expect(mid.left, inExclusiveRange(from.left, to.left));
      expect(to.contains(tester.getCenter(find.text('A longer one'))), isTrue);
    }
  });

  testWidgets('a progress button works, shows it is done, then comes back', (tester) async {
    var runs = 0;
    await tester.pumpWidget(app(V2ProgressButton(label: 'Sync', onPressed: () async {
      runs++;
      await Future<void>.delayed(const Duration(milliseconds: 500));
      return true;
    })));
    await tester.tap(find.text('Sync'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Sync'), findsNothing);
    await tester.tap(find.byType(V2ProgressButton)); // ignored while busy
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Done'), findsOneWidget);
    await tester.pumpAndSettle(const Duration(milliseconds: 200));
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(find.text('Sync'), findsOneWidget);
    expect(runs, 1);
  });

  testWidgets('a menu opens beside its button and returns the choice', (tester) async {
    String? picked;
    await tester.pumpWidget(MaterialApp(
      theme: SureTheme.dark,
      home: Scaffold(appBar: AppBar(actions: [V2MenuButton<String>(items: const [V2MenuItem('a', 'First'), V2MenuItem('b', 'Second')], onSelected: (v) => picked = v)])),
    ));
    await tester.tap(find.byTooltip('More'));
    await tester.pumpAndSettle();
    final button = tester.getRect(find.byTooltip('More')), item = tester.getRect(find.text('First'));
    expect(item.top, greaterThan(button.bottom - 1));
    expect(item.top - button.bottom, lessThan(40));
    await tester.tap(find.text('Second'));
    await tester.pumpAndSettle();
    expect(picked, 'b');
  });

  testWidgets('search widens from its icon and clears when closed', (tester) async {
    final queries = <String>[];
    await tester.pumpWidget(app(V2ExpandingSearch(title: const Text('Title'), hint: 'Search', onChanged: queries.add)));
    expect(find.byType(TextField), findsNothing);
    await tester.tap(find.byTooltip('Search'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'costco');
    await tester.tap(find.byTooltip('Close search'));
    await tester.pumpAndSettle();
    expect(queries, ['costco', '']);
    expect(find.byType(TextField), findsNothing);
  });
}
