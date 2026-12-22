import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/features/form/selection_sheet.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/views/dashboard/style.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'client.dart';
import 'gauge.dart';
import 'history.dart';
import 'settings.dart';
import 'store.dart';
import 'widgets.dart';

Future<void> showSpeedTestSheet(BuildContext context, {String proxyName = ''}) {
  return showSheet<void>(
    context: context,
    props: nestedPagedSheetProps,
    builder: (_) => NestedPagedSheet(
      builder: (_) => SpeedTestView(initialProxy: proxyName),
    ),
  );
}

class SpeedTestView extends ConsumerStatefulWidget {
  const SpeedTestView({super.key, this.initialProxy = ''});

  final String initialProxy;

  @override
  ConsumerState<SpeedTestView> createState() => _SpeedTestViewState();
}

class _SpeedTestViewState extends ConsumerState<SpeedTestView>
    with RouteSettledMixin<SpeedTestView> {
  late final SpeedTestClient _client;
  late final StreamSubscription<SpeedTestState> _updates;
  SpeedTestSettings _settings = const SpeedTestSettings();
  SpeedTestState? _state;
  SpeedTestState? _probe;
  List<Traffic> _samples = const [];
  int _downIndex = -1;
  int _upIndex = -1;
  late String _proxy = widget.initialProxy;
  String? _request;
  Timer? _routeRefreshTimer;
  bool _loaded = false;
  bool _pendingInitialProbe = true;
  bool _probing = false;
  bool _testing = false;
  bool _confirming = false;
  String? _error;
  String _errorDetail = '';

  @override
  void initState() {
    super.initState();
    _client = ref.read(speedTestClientProvider);
    _updates = _client.updates.listen(_onUpdate);
    final cached = ref.read(speedTestStoreProvider).value;
    if (cached != null) {
      _settings = cached.settings;
      _loaded = true;
    }
  }

  @override
  void didSettleRoute() {
    if (_loaded) {
      unawaited(_detect());
    } else {
      unawaited(_load());
    }
  }

  Future<void> _load() async {
    try {
      final data = await ref.read(speedTestStoreProvider.future);
      if (!mounted) return;
      setState(() {
        _settings = data.settings;
        _loaded = true;
      });
      await _detect();
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loaded = true;
        _pendingInitialProbe = false;
        _error = 'unavailable';
        _errorDetail = '$error';
      });
    }
  }

  String _route() {
    if (_proxy.isNotEmpty) return _proxy;
    return ref.read(isStartProvider) ? '' : 'DIRECT';
  }

  String _id() => '${DateTime.now().microsecondsSinceEpoch}';

  Future<void> _detect() async {
    if (_testing || !mounted) return;
    final id = _id();
    _request = id;
    setState(() {
      _pendingInitialProbe = false;
      _probing = true;
      _error = null;
      _errorDetail = '';
    });
    try {
      final result = await _client.probe(_settings, _route(), id);
      if (!mounted || _request != id) return;
      setState(() {
        _probe = result;
        _probing = false;
        _error = result.error.isEmpty || result.error == 'cancelled'
            ? null
            : result.error;
        _errorDetail = result.error.isEmpty || result.error == 'cancelled'
            ? ''
            : result.errorDetail;
      });
    } catch (error) {
      if (!mounted || _request != id) return;
      setState(() {
        _probing = false;
        _error = 'unavailable';
        _errorDetail = '$error';
      });
    }
  }

  void _onUpdate(SpeedTestState state) {
    if (!mounted || !_testing || state.id != _request) return;
    setState(() {
      _state = state;
      if (state.phase != SpeedTestPhase.download &&
          state.phase != SpeedTestPhase.upload) {
        return;
      }
      final up = state.phase == SpeedTestPhase.upload;
      final index = (state.progress.clamp(0, 1) * 59).round();
      final previous = up ? _upIndex : _downIndex;
      final samples = [..._samples];
      for (var i = previous + 1; i <= index; i++) {
        samples[i] = up
            ? samples[i].copyWith(up: state.speed / 8)
            : samples[i].copyWith(down: state.speed / 8);
      }
      _samples = samples;
      if (up) {
        _upIndex = index;
      } else {
        _downIndex = index;
      }
    });
  }

  Future<void> _start() async {
    if (_testing || _confirming || !_loaded) return;
    setState(() => _confirming = true);
    var allowed = true;
    try {
      if (system.isAndroid) {
        final networks = await Connectivity().checkConnectivity();
        if (!mounted) return;
        if (networks.contains(ConnectivityResult.mobile) &&
            !networks.contains(ConnectivityResult.wifi)) {
          allowed =
              await dialogs.showMessage(
                message: TextSpan(
                  text: context.appLocalizations.speedTestMobileDataTip,
                ),
                confirmText: context.appLocalizations.speedTestStart,
              ) ==
              true;
        }
      }
    } catch (error) {
      commonPrint.log('Speed test network type: $error');
    } finally {
      if (mounted) setState(() => _confirming = false);
    }
    if (!mounted || !allowed) return;
    final id = _id();
    _request = id;
    final proxy = _route();
    setState(() {
      _testing = true;
      _probing = false;
      _error = null;
      _errorDetail = '';
      _state = SpeedTestState(id: id, direct: proxy == 'DIRECT');
      _samples = List.filled(60, const Traffic());
      _downIndex = -1;
      _upIndex = -1;
    });
    try {
      final result = await _client.start(_settings, proxy, id);
      if (!mounted || _request != id) return;
      setState(() {
        _state = result;
        _probe = result;
        _testing = false;
        _error = result.error.isEmpty || result.error == 'cancelled'
            ? null
            : result.error;
        _errorDetail = result.error.isEmpty || result.error == 'cancelled'
            ? ''
            : result.errorDetail;
      });
      if (result.completed) {
        try {
          await ref
              .read(speedTestStoreProvider.notifier)
              .add(
                SpeedTestRecord(
                  time: DateTime.now().millisecondsSinceEpoch,
                  proxy: proxy,
                  result: result,
                ),
              );
        } catch (error) {
          commonPrint.log('Save speed test record: $error');
        }
      }
    } catch (error) {
      if (!mounted || _request != id) return;
      setState(() {
        _testing = false;
        _state = null;
        _error = 'unavailable';
        _errorDetail = '$error';
      });
    }
  }

  Future<void> _stop() async {
    final id = _request;
    _request = null;
    setState(() {
      _testing = false;
      _probing = false;
      _state = null;
    });
    if (id != null) await _client.cancel(id);
  }

  void _resetMeasurements({bool clearProbe = true}) {
    _state = null;
    if (clearProbe) _probe = null;
    _samples = const [];
    _downIndex = -1;
    _upIndex = -1;
    _error = null;
    _errorDetail = '';
  }

  bool _containsProxy(List<Group> groups, String name) {
    for (final group in groups) {
      if (group.name == name) return true;
      for (final node in group.all) {
        if (node.name == name) return true;
      }
    }
    return false;
  }

  Future<void> _refresh({bool resetMissingProxy = false}) async {
    if (_confirming || !_loaded || !mounted) return;
    _routeRefreshTimer?.cancel();
    final id = _request;
    _request = null;
    final clearProxy =
        resetMissingProxy &&
        _proxy.isNotEmpty &&
        _proxy != 'DIRECT' &&
        !_containsProxy(ref.read(groupsProvider), _proxy);
    setState(() {
      if (clearProxy) _proxy = '';
      _testing = false;
      _probing = false;
      _resetMeasurements();
    });
    if (id != null) {
      await _client.cancel(id);
    }
    if (!mounted) return;
    await _detect();
  }

  void _scheduleRouteRefresh({bool resetMissingProxy = false}) {
    _routeRefreshTimer?.cancel();
    _routeRefreshTimer = Timer(const Duration(milliseconds: 250), () {
      if (!mounted || !_loaded || !routeSettled || _confirming) return;
      unawaited(_refresh(resetMissingProxy: resetMissingProxy));
    });
  }

  Future<void> _chooseOutbound() async {
    if (_testing || _confirming) return;
    final l = context.appLocalizations;
    final groups = ref.read(groupsProvider);
    final groupNames = {for (final group in groups) group.name};
    final names = <String>{};
    for (final group in groups) {
      for (final node in group.all) {
        if (!groupNames.contains(node.name) &&
            !const {
              'DIRECT',
              'REJECT',
              'REJECT-DROP',
              'PASS',
            }.contains(node.name) &&
            !const {
              'Reject',
              'RejectDrop',
              'Pass',
              'Compatible',
            }.contains(node.type)) {
          names.add(node.name);
        }
      }
    }
    final selected = _proxy.isEmpty
        ? ''
        : _resolveConcreteProxy(_proxy, watch: false);
    final selection = SelectionSheet<String>(
      title: l.speedTestChangeOutbound,
      sections: [
        SelectionSection(items: const ['', 'DIRECT']),
        if (names.isNotEmpty) SelectionSection(items: names.toList()),
      ],
      labelBuilder: (name) => name.isEmpty
          ? l.speedTestFollowRules
          : name == 'DIRECT'
          ? l.direct
          : name,
      selectedOf: (_) => selected,
      onSelected: (name) => Navigator.of(context).pop(name),
    );
    final value = isSheetPage(context)
        ? await Navigator.of(
            context,
          ).push(PagedSheetRoute<String>(builder: (_) => selection))
        : await showSheet<String>(context: context, builder: (_) => selection);
    if (!mounted || value == null || value == _proxy) return;
    setState(() {
      _proxy = value;
      _resetMeasurements();
    });
    await _detect();
  }

  Future<void> _openSettings() async {
    if (_testing || _confirming) return;
    var changed = false;
    Widget buildSettings(BuildContext _) => SpeedTestSettingsView(
      settings: _settings,
      proxy: _route(),
      onChanged: (settings) {
        if (!mounted) return;
        changed = true;
        setState(() {
          _settings = settings;
        });
        unawaited(ref.read(speedTestStoreProvider.notifier).settings(settings));
      },
    );
    if (isSheetPage(context)) {
      await Navigator.of(
        context,
      ).push(PagedSheetRoute<void>(builder: buildSettings));
    } else {
      await showFormSheet<SpeedTestSettings>(
        context: context,
        props: nestedPagedSheetProps,
        builder: (_) => NestedPagedSheet(builder: buildSettings),
      );
    }
    if (!mounted) return;
    if (changed) {
      await _refresh();
    } else {
      await _detect();
    }
  }

  Future<void> _openHistory() {
    if (isSheetPage(context)) {
      return Navigator.of(context).push(
        PagedSheetRoute<void>(builder: (_) => const SpeedTestHistoryView()),
      );
    }
    return showSheet<void>(
      context: context,
      props: nestedPagedSheetProps,
      builder: (_) =>
          NestedPagedSheet(builder: (_) => const SpeedTestHistoryView()),
    );
  }

  Future<void> _switchProvider(String provider) async {
    if (_testing || _confirming || provider == _settings.provider) return;
    final next = _settings.copyWith(
      provider: provider,
      automatic: provider != 'speedtest',
    );
    setState(() {
      _settings = next;
      _resetMeasurements();
    });
    unawaited(ref.read(speedTestStoreProvider.notifier).settings(next));
    await _detect();
  }

  String _providerLabel(String provider) => switch (provider) {
    'cloudflare' => 'Cloudflare',
    'speedtest' => 'Speedtest',
    _ => 'Apple',
  };

  @override
  void dispose() {
    _routeRefreshTimer?.cancel();
    unawaited(_updates.cancel());
    final id = _request;
    if (id != null) unawaited(_client.cancel(id));
    super.dispose();
  }

  Widget _hero(BuildContext context) {
    final l = context.appLocalizations;
    final phase = _state?.phase;
    final color = phase == SpeedTestPhase.upload
        ? speedUploadColor(context)
        : context.colorScheme.primary;
    final gauge = SpeedTestGauge(
      state: _state,
      standby:
          (_pendingInitialProbe || _error != null) && !_probing && !_testing,
      waiting:
          _probing ||
          (_testing &&
              (phase == SpeedTestPhase.connecting ||
                  phase == SpeedTestPhase.latency)),
      color: Color.lerp(color, const Color(0xffffffff), .14)!,
      otherColor: Color.lerp(context.colorScheme.surface, color, .28)!,
    );
    final phaseBar = SpeedTestPhaseBar(
      phase:
          _state != null &&
              _state!.error.isEmpty &&
              (_testing || _state!.completed)
          ? _state!.phase
          : null,
    );
    final panel = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        phaseBar,
        const SizedBox(height: 14),
        FilledButton(
          onPressed: _testing
              ? _stop
              : !_loaded ||
                    _pendingInitialProbe ||
                    _probing ||
                    _confirming ||
                    _error != null
              ? null
              : _start,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Text(
              _testing
                  ? l.speedTestStop
                  : _error == null && _state?.completed == true
                  ? l.speedTestAgain
                  : l.speedTestStart,
            ),
          ),
        ),
        const SizedBox(height: 24),
        SpeedTestMetrics(state: _state, speedsOnly: true),
      ],
    );
    final protocol = _state?.fallback == true
        ? '${speedProtocolLabel(_settings.protocol)} \u2192 ${speedProtocolLabel(_state!.protocol)}'
        : speedProtocolLabel(
            _state == null || phase == SpeedTestPhase.connecting
                ? _settings.protocol
                : _state!.protocol,
          );
    return Card(
      radius: AppCorner.xl,
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              DecoratedBox(
                decoration: ShapeDecoration(
                  color: color.withValues(alpha: 0.12),
                  shape: AppShape.sm,
                ),
                child: Padding(
                  padding: const EdgeInsets.all(6),
                  child: GlyphIcon(AppGlyphs.speed, size: 18, color: color),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    for (final item in const ['apple', 'cloudflare', 'speedtest'])
                      GestureDetector(
                        onTap: _testing || _confirming || !_loaded
                            ? null
                            : () => unawaited(_switchProvider(item)),
                        child: DecoratedBox(
                          decoration: ShapeDecoration(
                            color: _settings.provider == item
                                ? color.withValues(alpha: 0.14)
                                : DashboardColors.of(context).tone,
                            shape: AppShape.full,
                          ),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 4,
                            ),
                            child: Text(
                              _providerLabel(item),
                              maxLines: 1,
                              style: AppTextStyle.footnote
                                  .of(
                                    context,
                                    emphasized: _settings.provider == item,
                                  )
                                  .copyWith(
                                    color: _settings.provider == item
                                        ? color
                                        : context.colorScheme.onSurfaceVariant,
                                  ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Flexible(
                child: SizedBox(
                  height: 44 * MediaQuery.textScalerOf(context).scale(1),
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: DecoratedBox(
                      decoration: ShapeDecoration(
                        color: DashboardColors.of(context).tone,
                        shape: AppShape.full,
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 3,
                        ),
                        child: Text(
                          protocol,
                          textAlign: TextAlign.end,
                          maxLines: 2,
                          style: AppTextStyle.footnote
                              .of(context)
                              .copyWith(
                                color: context.colorScheme.onSurfaceVariant,
                              ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),
          LayoutBuilder(
            builder: (context, constraints) => constraints.maxWidth >= 640
                ? Row(
                    children: [
                      Expanded(child: gauge),
                      const SizedBox(width: 28),
                      Expanded(child: panel),
                    ],
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [gauge, const SizedBox(height: 10), panel],
                  ),
          ),
          const SizedBox(height: 16),
          Divider(height: 1, thickness: Divider.separatorThicknessOf(context)),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: Text(
                  '${l.speedTestDataUsed} \u00b7 ${speedTestBytes(_state?.bytes ?? 0)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyle.caption1
                      .of(context)
                      .toTabular
                      .copyWith(color: context.colorScheme.onSurfaceVariant),
                ),
              ),
              Padding(
                padding: const EdgeInsetsDirectional.only(start: 12),
                child: Text(
                  '${_settings.multiThread ? l.speedTestMultiThread : l.speedTestSingleThread} \u00b7 ${_settings.duration}s',
                  maxLines: 1,
                  style: AppTextStyle.caption1
                      .of(context)
                      .toTabular
                      .copyWith(color: context.colorScheme.onSurfaceVariant),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  String _resolveConcreteProxy(String proxyName, {bool watch = true}) {
    if (proxyName.isEmpty || proxyName == 'DIRECT') return proxyName;
    final outbound =
        (_testing ? _state?.outbound : null) ??
        _state?.outbound ??
        _probe?.outbound;
    final chains = outbound?.chains ?? const <String>[];
    if (chains.isNotEmpty) {
      return chains.last;
    }
    final provider = realSelectedProxyStateProvider(proxyName);
    final resolved =
        (watch ? ref.watch(provider) : ref.read(provider)).proxyName;
    return resolved.isEmpty ? proxyName : resolved;
  }

  Widget _routeCard(BuildContext context, bool running) {
    final l = context.appLocalizations;
    final resolvedNode = _resolveConcreteProxy(_proxy);
    final selected = _proxy == 'DIRECT' || (_proxy.isEmpty && !running)
        ? l.direct
        : _proxy.isEmpty
        ? l.speedTestFollowRules
        : resolvedNode == 'DIRECT'
        ? l.direct
        : resolvedNode;
    final info = (_testing ? _state : null) ?? _probe ?? _state;
    final actual = info?.server;
    final serverText = _settings.provider == 'speedtest' &&
            _settings.server?.title.isNotEmpty == true
        ? _settings.server!.title
        : actual == null
        ? l.auto
        : _settings.provider == 'speedtest'
        ? [
            actual.sponsor,
            actual.city,
          ].where((s) => s.isNotEmpty).join(' \u00b7 ')
        : [
            actual.sponsor,
            actual.country,
            actual.colo,
          ].where((s) => s.isNotEmpty).join(' \u00b7 ');
    final chains = info?.outbound?.chains ?? const <String>[];
    final hasRoute =
        info != null &&
        (info.outbound != null || !running || _proxy == 'DIRECT');
    final isDirect = !hasRoute
        ? null
        : (info.direct || !running || _proxy == 'DIRECT');
    final exitChain = !hasRoute
        ? null
        : chains.isNotEmpty
        ? chains.join(' \u2192 ')
        : (isDirect == true ? l.direct : null);
    final rawRule = info?.outbound == null
        ? ''
        : [
            info!.outbound!.rule,
            info.outbound!.rulePayload,
          ].where((s) => s.isNotEmpty).join(' \u00b7 ');
    final routeRule = !hasRoute
        ? null
        : !running
        ? l.direct
        : _proxy == 'DIRECT'
        ? l.direct
        : _proxy.isNotEmpty
        ? (rawRule.isEmpty ? l.speedTestManual : rawRule)
        : (rawRule.isEmpty ? null : rawRule);
    final serverMeta = actual == null
        ? null
        : [actual.ip, actual.host].where((s) => s.isNotEmpty).join(' \u00b7 ');
    return SpeedTestConnectionCard(
      outbound: selected,
      server: serverText.isEmpty ? l.auto : serverText,
      direct: isDirect,
      exitChain: exitChain,
      routeRule: routeRule,
      serverMeta: serverMeta == null || serverMeta.isEmpty ? null : serverMeta,
      selectable: true,
      onSelect: _testing || (_proxy.isEmpty && !running)
          ? null
          : _chooseOutbound,
    );
  }

  Widget _errorBanner(BuildContext context) {
    final l = context.appLocalizations;
    final message = switch (_error) {
      'rejected' => l.speedTestErrorRejected,
      'blocked' => l.speedTestErrorBlocked,
      'timeout' => l.speedTestErrorTimeout,
      _ => l.speedTestErrorUnavailable,
    };
    return Card(
      isError: true,
      radius: AppCorner.lg,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  message,
                  style: AppTextStyle.body
                      .of(context)
                      .copyWith(color: context.colorScheme.error),
                ),
                if (_errorDetail.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  HoverTooltip(
                    message: _errorDetail,
                    child: Text(
                      _errorDetail,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyle.caption1
                          .of(context)
                          .copyWith(
                            color: context.colorScheme.error.withValues(
                              alpha: 0.82,
                            ),
                          ),
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 12),
          TonalButton(
            size: TonalButtonSize.compact,
            label: l.retry,
            onPressed: _probing || _testing ? null : () => unawaited(_detect()),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(speedTestClientProvider);
    final l = context.appLocalizations;
    final running = ref.watch(isStartProvider);
    ref.listen(isStartProvider, (_, _) {
      if (_loaded && routeSettled) {
        unawaited(_refresh());
      }
    });
    ref.listen(currentProfileIdProvider, (previous, next) {
      if (previous != next) {
        _scheduleRouteRefresh(resetMissingProxy: true);
      }
    });
    ref.listen(
      groupsProvider.select(
        (groups) => groups.map((g) => '${g.name}=${g.now}').join('\n'),
      ),
      (previous, next) {
        if (previous == next) return;
        final groups = ref.read(groupsProvider);
        if (_proxy.isNotEmpty &&
            _proxy != 'DIRECT' &&
            !_containsProxy(groups, _proxy)) {
          _scheduleRouteRefresh(resetMissingProxy: true);
        } else if (_proxy.isEmpty || groups.any((g) => g.name == _proxy)) {
          _scheduleRouteRefresh();
        }
      },
    );
    ref.listen(patchClashConfigProvider.select((state) => state.mode), (
      previous,
      next,
    ) {
      if (previous != next && _proxy.isEmpty) {
        _scheduleRouteRefresh();
      }
    });
    return Scaffold(
      title: l.speedTest,
      iconActions: [
        IconButtonData(
          glyph: AppGlyphs.sync,
          tooltip: l.reset,
          onPressed: _confirming || !_loaded
              ? null
              : () => unawaited(_refresh()),
        ),
        IconButtonData(
          glyph: AppGlyphs.clock,
          tooltip: l.speedTestHistory,
          onPressed: _openHistory,
        ),
        IconButtonData(
          glyph: AppGlyphs.sliders,
          tooltip: l.speedTestSettings,
          onPressed: _testing || _confirming || !_loaded
              ? null
              : _openSettings,
        ),
      ],
      body: Builder(
        builder: (context) => ListView(
          padding: const EdgeInsets.symmetric(horizontal: 16).copyWith(
            top: context.contentTopPadding,
            bottom: 20 + context.bottomInset,
          ),
          children: [
            if (_error != null) ...[
              _errorBanner(context),
              const SizedBox(height: 12),
            ],
            _hero(context),
            const SizedBox(height: 12),
            SpeedTestStatGrid(state: _state, testing: _testing),
            const SizedBox(height: 12),
            _routeCard(context, running),
            if (_downIndex >= 0 || _upIndex >= 0) ...[
              const SizedBox(height: 16),
              SpeedTestWaveform(samples: _samples),
            ],
            ListFooter(
              text: switch (_settings.provider) {
                'cloudflare' =>
                  Localizations.localeOf(context).languageCode == 'zh'
                      ? '测速节点由 Cloudflare (speed.cloudflare.com) 提供。'
                      : 'Test endpoints are provided by Cloudflare.',
                'speedtest' => l.speedTestCredit,
                _ =>
                  Localizations.localeOf(context).languageCode == 'zh'
                      ? '测速节点由 Apple (mensura.cdn-apple.com) 提供。'
                      : 'Test endpoints are provided by Apple.',
              },
            ),
          ],
        ),
      ),
    );
  }
}
