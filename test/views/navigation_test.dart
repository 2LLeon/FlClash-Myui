import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/views/navigation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('no navigation view carries a global key of its own', (
    tester,
  ) async {
    late BuildContext context;
    await tester.pumpWidget(
      Builder(
        builder: (value) {
          context = value;
          return const SizedBox();
        },
      ),
    );

    final items = navigation.getItems(openLogs: true, hasProxies: true);

    for (final item in items) {
      expect(item.builder(context).key, isNot(isA<GlobalKey>()));
    }
  });

  List<PageLabel> labelsFor(
    NavigationItemMode mode, {
    bool capturing = false,
    bool trafficStatistics = true,
  }) => [
    for (final item in navigation.getItems(
      openLogs: true,
      hasProxies: true,
      capturing: capturing,
      trafficStatistics: trafficStatistics,
    ))
      if (item.modes.contains(mode)) item.label,
  ];

  test('the desktop sidebar lists requests before proxies while HTTP is '
      'captured, and after profiles otherwise', () {
    expect(labelsFor(NavigationItemMode.desktop), [
      PageLabel.dashboard,
      PageLabel.proxies,
      PageLabel.profiles,
      PageLabel.requests,
      PageLabel.logs,
      PageLabel.usage,
      PageLabel.speedTest,
      PageLabel.ipQuery,
      PageLabel.tools,
    ]);
    expect(labelsFor(NavigationItemMode.desktop, capturing: true), [
      PageLabel.dashboard,
      PageLabel.requests,
      PageLabel.proxies,
      PageLabel.profiles,
      PageLabel.logs,
      PageLabel.usage,
      PageLabel.speedTest,
      PageLabel.ipQuery,
      PageLabel.tools,
    ]);
  });

  test('logs sit in the desktop sidebar and the mobile tools list', () {
    for (final mode in NavigationItemMode.values) {
      expect(
        labelsFor(mode).contains(PageLabel.logs),
        mode == NavigationItemMode.desktop || mode == NavigationItemMode.more,
        reason: '$mode',
      );
    }
  });

  test('traffic stats sits in the desktop sidebar while enabled and stays in tools', () {
    for (final mode in NavigationItemMode.values) {
      expect(
        labelsFor(mode).contains(PageLabel.usage),
        mode == NavigationItemMode.desktop ||
            mode == NavigationItemMode.moreFull,
        reason: 'recording, $mode',
      );
      expect(
        labelsFor(mode, trafficStatistics: false).contains(PageLabel.usage),
        mode == NavigationItemMode.moreFull,
        reason: 'not recording, $mode',
      );
    }
  });

  test('speed test sits in the desktop sidebar and mobile tools list', () {
    for (final mode in NavigationItemMode.values) {
      expect(
        labelsFor(mode).contains(PageLabel.speedTest),
        mode == NavigationItemMode.desktop ||
            mode == NavigationItemMode.moreFull,
        reason: '$mode',
      );
    }
  });

  test('ip query sits in the desktop sidebar and mobile tools list', () {
    for (final mode in NavigationItemMode.values) {
      expect(
        labelsFor(mode).contains(PageLabel.ipQuery),
        mode == NavigationItemMode.desktop ||
            mode == NavigationItemMode.moreFull,
        reason: '$mode',
      );
    }
  });

  test('requests leaves the tools list for the mobile bar only while HTTP '
      'is captured', () {
    expect(labelsFor(NavigationItemMode.mobile), [
      PageLabel.dashboard,
      PageLabel.proxies,
      PageLabel.profiles,
      PageLabel.tools,
    ]);
    expect(
      labelsFor(NavigationItemMode.moreFull),
      contains(PageLabel.requests),
    );

    expect(labelsFor(NavigationItemMode.mobile, capturing: true), [
      PageLabel.dashboard,
      PageLabel.requests,
      PageLabel.proxies,
      PageLabel.profiles,
      PageLabel.tools,
    ]);
    expect(
      labelsFor(NavigationItemMode.moreFull, capturing: true),
      isNot(contains(PageLabel.requests)),
    );
  });
}
