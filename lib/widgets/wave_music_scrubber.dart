import 'package:flutter/material.dart';

import 'wave_music_format.dart';

/// A music timeline whose thumb follows the finger, then seeks once.
class WaveMusicScrubber extends StatefulWidget {
  const WaveMusicScrubber({
    super.key,
    required this.position,
    required this.duration,
    required this.onSeek,
    this.timesBelow = true,
  });

  final Duration position;
  final Duration duration;
  final ValueChanged<Duration> onSeek;
  final bool timesBelow;

  @override
  State<WaveMusicScrubber> createState() => _WaveMusicScrubberState();
}

class _WaveMusicScrubberState extends State<WaveMusicScrubber> {
  bool _scrubbing = false;
  double _scrubMs = 0;

  double get _max {
    final ms = widget.duration.inMilliseconds;
    return ms <= 0 ? 1.0 : ms.toDouble();
  }

  double get _shown {
    final raw = _scrubbing ? _scrubMs : widget.position.inMilliseconds.toDouble();
    return raw.clamp(0.0, _max);
  }

  @override
  Widget build(BuildContext context) {
    final shown = Duration(milliseconds: _shown.round());
    final slider = SliderTheme(
      data: SliderTheme.of(context).copyWith(
        trackHeight: _scrubbing ? 4 : 3,
        activeTrackColor: Colors.white,
        inactiveTrackColor: Colors.white.withValues(alpha: 0.22),
        thumbColor: Colors.white,
        overlayColor: Colors.white.withValues(alpha: 0.1),
        overlayShape: const RoundSliderOverlayShape(overlayRadius: 24),
        thumbShape: RoundSliderThumbShape(enabledThumbRadius: _scrubbing ? 9 : 7),
        padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 2),
      ),
      child: Slider(
        value: _shown,
        max: _max,
        allowedInteraction: SliderInteraction.tapAndSlide,
        onChangeStart: (value) {
          setState(() {
            _scrubbing = true;
            _scrubMs = value;
          });
        },
        onChanged: (value) => setState(() => _scrubMs = value),
        onChangeEnd: (value) {
          setState(() => _scrubbing = false);
          widget.onSeek(Duration(milliseconds: value.round()));
        },
      ),
    );

    final current = Text(
      formatMusicDuration(shown),
      style: _timeStyle,
    );
    final total = Text(
      formatMusicDuration(widget.duration),
      textAlign: widget.timesBelow ? TextAlign.right : TextAlign.right,
      style: _timeStyle,
    );

    if (!widget.timesBelow) {
      return Row(
        children: [
          SizedBox(width: 44, child: current),
          Expanded(child: slider),
          SizedBox(width: 44, child: total),
        ],
      );
    }

    return Column(
      children: [
        slider,
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Row(
            children: [
              current,
              const Spacer(),
              total,
            ],
          ),
        ),
      ],
    );
  }
}

const _timeStyle = TextStyle(
  color: Colors.white54,
  fontSize: 12,
  fontWeight: FontWeight.w500,
  fontFeatures: [FontFeature.tabularFigures()],
);
