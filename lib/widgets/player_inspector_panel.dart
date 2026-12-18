import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../config/app_theme.dart';
import '../diagnostics/player_inspector.dart';

/// Hidden developer panel. It is not mounted while closed, so playback stays clear.
class PlayerInspectorPanel extends StatefulWidget {
  const PlayerInspectorPanel({
    super.key,
    required this.onClose,
    required this.onSample,
  });

  final VoidCallback onClose;
  final Future<void> Function({required bool readEngine}) onSample;

  @override
  State<PlayerInspectorPanel> createState() => PlayerInspectorPanelState();
}

class PlayerInspectorPanelState extends State<PlayerInspectorPanel> {
  static const _tabs = ['Overview', 'Decoder', 'Logs'];
  static const _utils = MethodChannel('com.livewave.player/utils');

  final ScrollController _scroll = ScrollController();
  Timer? _timer;
  int _tab = 0;
  int _action = -1;
  String _status = '';

  @override
  void initState() {
    super.initState();
    PlayerInspector.instance.addListener(_onData);
    unawaited(widget.onSample(readEngine: true));
    _timer = Timer.periodic(PlayerInspector.sampleInterval, (_) {
      unawaited(widget.onSample(readEngine: false));
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    PlayerInspector.instance.removeListener(_onData);
    _scroll.dispose();
    super.dispose();
  }

  void _onData() {
    if (mounted) setState(() {});
  }

  void onRemoteKey(LogicalKeyboardKey key) {
    if (key == LogicalKeyboardKey.arrowLeft) {
      _moveHorizontal(-1);
    } else if (key == LogicalKeyboardKey.arrowRight) {
      _moveHorizontal(1);
    } else if (key == LogicalKeyboardKey.arrowUp) {
      _moveVertical(-1);
    } else if (key == LogicalKeyboardKey.arrowDown) {
      _moveVertical(1);
    } else if (key == LogicalKeyboardKey.select ||
        key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter ||
        key == LogicalKeyboardKey.space ||
        key == LogicalKeyboardKey.gameButtonA) {
      if (_tab == 2 && _action >= 0) {
        unawaited(_runAction(_action));
      }
    }
  }

  void _moveHorizontal(int delta) {
    setState(() {
      if (_tab == 2 && _action >= 0) {
        _action = (_action + delta).clamp(0, 2);
        return;
      }
      _tab = (_tab + delta).clamp(0, _tabs.length - 1);
      _action = -1;
    });
    _jumpScroll(0);
  }

  void _moveVertical(int delta) {
    if (_tab == 2 && delta > 0 && _action < 0 && _atScrollEnd) {
      setState(() => _action = 0);
      return;
    }
    if (_tab == 2 && delta < 0 && _action >= 0) {
      setState(() => _action = -1);
      return;
    }
    if (!_scroll.hasClients) return;
    final position = _scroll.position;
    final target = (position.pixels + (delta * 160)).clamp(
      0.0,
      position.maxScrollExtent,
    );
    _scroll.animateTo(
      target,
      duration: const Duration(milliseconds: 160),
      curve: Curves.easeOut,
    );
  }

  bool get _atScrollEnd {
    if (!_scroll.hasClients) return true;
    return _scroll.position.pixels >= _scroll.position.maxScrollExtent - 24;
  }

  void _jumpScroll(double offset) {
    if (!_scroll.hasClients) return;
    _scroll.jumpTo(offset.clamp(0.0, _scroll.position.maxScrollExtent));
  }

  Future<void> _runAction(int action) async {
    final inspector = PlayerInspector.instance;
    try {
      if (action == 0) {
        inspector.clearLogs();
        setState(() => _status = 'Logs cleared');
        return;
      }
      if (action == 1) {
        await Clipboard.setData(ClipboardData(text: inspector.buildTextReport()));
        setState(() => _status = 'Report copied');
        return;
      }
      final files = await inspector.writeReportFiles();
      await _utils.invokeMethod<void>('shareInspectorReports', {
        'jsonPath': files.jsonPath,
        'textPath': files.textPath,
      });
      setState(() => _status = 'Share sheet opened');
    } catch (error) {
      setState(() => _status = 'Export failed');
      inspector.log('error', 'Report export failed');
    }
  }

  @override
  Widget build(BuildContext context) {
    final inspector = PlayerInspector.instance;
    final width = MediaQuery.sizeOf(context).width;
    final panelWidth = width >= 1400 ? 760.0 : (width * 0.46).clamp(420.0, 760.0);

    return Positioned.fill(
      child: Row(
        children: [
          Expanded(
            child: GestureDetector(
              onTap: widget.onClose,
              behavior: HitTestBehavior.opaque,
              child: const ColoredBox(color: Color(0x99000000)),
            ),
          ),
          SizedBox(
            width: panelWidth,
            child: DecoratedBox(
              decoration: const BoxDecoration(
                color: Color(0xF2101216),
                border: Border(
                  left: BorderSide(color: Color(0x33FFFFFF)),
                ),
              ),
              child: SafeArea(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(28, 22, 28, 18),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              'PLAYER INSPECTOR',
                              style: TextStyle(
                                color: AppTheme.accentRed,
                                fontSize: 22,
                                fontWeight: FontWeight.w800,
                                letterSpacing: 1.4,
                              ),
                            ),
                          ),
                          Text(
                            'BACK',
                            style: TextStyle(
                              color: Colors.white.withValues(alpha: 0.55),
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 1.1,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        inspector.engine,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 18,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 18),
                      Row(
                        children: [
                          for (var i = 0; i < _tabs.length; i++) ...[
                            if (i > 0) const SizedBox(width: 10),
                            Expanded(child: _tabButton(i)),
                          ],
                        ],
                      ),
                      const SizedBox(height: 16),
                      Expanded(
                        child: Scrollbar(
                          controller: _scroll,
                          thumbVisibility: true,
                          child: ListView(
                            controller: _scroll,
                            padding: const EdgeInsets.only(right: 12, bottom: 12),
                            children: _tab == 2
                                ? _logChildren(inspector)
                                : _metricChildren(
                                    _tab == 0
                                        ? <MapEntry<String, Map<String, String>>>[
                                            MapEntry('Playback', inspector.overview),
                                            MapEntry('Performance', inspector.performance),
                                          ]
                                        : <MapEntry<String, Map<String, String>>>[
                                            MapEntry('Decoder', inspector.decoder),
                                            MapEntry(
                                              'Audio / video synchronization',
                                              inspector.sync,
                                            ),
                                          ],
                                  ),
                          ),
                        ),
                      ),
                      if (_tab == 2) ...[
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            _actionButton(0, 'Clear'),
                            const SizedBox(width: 10),
                            _actionButton(1, 'Copy'),
                            const SizedBox(width: 10),
                            _actionButton(2, 'Export'),
                          ],
                        ),
                      ],
                      if (_status.isNotEmpty) ...[
                        const SizedBox(height: 10),
                        Text(
                          _status,
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.7),
                            fontSize: 16,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _tabButton(int index) {
    final selected = _tab == index && _action < 0;
    return GestureDetector(
      onTap: () {
        setState(() {
          _tab = index;
          _action = -1;
        });
        _jumpScroll(0);
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        height: 52,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: selected ? AppTheme.accentRed : const Color(0xFF1A1C22),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: selected ? AppTheme.accentRed : const Color(0x33FFFFFF),
          ),
        ),
        child: Text(
          _tabs[index].toUpperCase(),
          style: TextStyle(
            color: Colors.white,
            fontSize: 16,
            fontWeight: FontWeight.w800,
            letterSpacing: 0.8,
          ),
        ),
      ),
    );
  }

  Widget _actionButton(int index, String label) {
    final selected = _action == index;
    return Expanded(
      child: GestureDetector(
        onTap: () {
          setState(() => _action = index);
          unawaited(_runAction(index));
        },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          height: 52,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: selected ? Colors.white : const Color(0xFF1A1C22),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: selected ? Colors.white : const Color(0x33FFFFFF),
              width: selected ? 2 : 1,
            ),
          ),
          child: Text(
            label.toUpperCase(),
            style: TextStyle(
              color: selected ? Colors.black : Colors.white,
              fontSize: 16,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.6,
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _metricChildren(List<MapEntry<String, Map<String, String>>> sections) {
    final children = <Widget>[];
    for (final section in sections) {
      children.add(
        Padding(
          padding: const EdgeInsets.only(bottom: 8, top: 6),
          child: Text(
            section.key.toUpperCase(),
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.45),
              fontSize: 14,
              fontWeight: FontWeight.w800,
              letterSpacing: 1.2,
            ),
          ),
        ),
      );
      if (section.value.isEmpty) {
        children.add(const _MetricRow(label: 'Status', value: 'Waiting for a sample'));
        continue;
      }
      for (final row in section.value.entries) {
        children.add(_MetricRow(label: row.key, value: row.value));
      }
    }
    return children;
  }

  List<Widget> _logChildren(PlayerInspector inspector) {
    if (inspector.events.isEmpty) {
      return const [
        _MetricRow(label: 'Log', value: 'No events yet'),
      ];
    }
    return [
      for (final event in inspector.events)
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Text(
            '${_clock(event.at)}  ${event.category}  ${event.message}',
            style: const TextStyle(
              color: Colors.white,
              fontSize: 16,
              height: 1.35,
            ),
          ),
        ),
    ];
  }

  String _clock(DateTime time) {
    final local = time.toLocal();
    String two(int value) => value.toString().padLeft(2, '0');
    return '${two(local.hour)}:${two(local.minute)}:${two(local.second)}';
  }
}

class _MetricRow extends StatelessWidget {
  const _MetricRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final missing = value == PlayerInspector.unavailable || value == 'unavailable';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            flex: 5,
            child: Text(
              label,
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.62),
                fontSize: 17,
                height: 1.3,
              ),
            ),
          ),
          const SizedBox(width: 16),
          Expanded(
            flex: 6,
            child: Text(
              value,
              style: TextStyle(
                color: missing ? const Color(0xFF8D93A0) : Colors.white,
                fontSize: 18,
                fontWeight: FontWeight.w700,
                height: 1.3,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
