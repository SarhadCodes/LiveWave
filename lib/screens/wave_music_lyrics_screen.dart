import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../models/wave_music_lyrics.dart';
import '../models/wave_music_track.dart';
import '../providers/settings_provider.dart';
import '../providers/wave_music_provider.dart';
import '../services/wave_music_lyrics_service.dart';
import '../widgets/wave_music_format.dart';
import '../widgets/wave_music_scrubber.dart';

class WaveMusicLyricsScreen extends StatefulWidget {
  const WaveMusicLyricsScreen({super.key});

  @override
  State<WaveMusicLyricsScreen> createState() => _WaveMusicLyricsScreenState();
}

class _WaveMusicLyricsScreenState extends State<WaveMusicLyricsScreen> {
  String _layoutMode = 'mobile';
  String? _lyricsTrackId;
  Future<WaveMusicLyrics>? _lyricsFuture;

  Future<WaveMusicLyrics> _lyricsFor(WaveMusicTrack track) {
    if (_lyricsTrackId == track.id && _lyricsFuture != null) return _lyricsFuture!;
    _lyricsTrackId = track.id;
    _lyricsFuture = WaveMusicLyricsService.instance.getLyrics(track);
    return _lyricsFuture!;
  }

  @override
  void initState() {
    super.initState();
    SystemChrome.setPreferredOrientations(const [
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _layoutMode = context.read<SettingsProvider>().layoutMode;
  }

  @override
  void dispose() {
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    if (_layoutMode == 'tv') {
      SystemChrome.setPreferredOrientations(const [
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);
    } else {
      SystemChrome.setPreferredOrientations(const [
        DeviceOrientation.portraitUp,
        DeviceOrientation.portraitDown,
      ]);
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final track = context.watch<WaveMusicProvider>().currentTrack;
    return Scaffold(
      backgroundColor: const Color(0xFF070707),
      body: track == null
          ? const _EmptyLyrics()
          : FutureBuilder<WaveMusicLyrics>(
              future: _lyricsFor(track),
              builder: (context, snapshot) {
                if (snapshot.connectionState != ConnectionState.done) {
                  return _LyricsStage(
                    track: track,
                    child: const Center(child: CircularProgressIndicator(color: Colors.white, strokeWidth: 1.5)),
                  );
                }
                final lyrics = snapshot.data;
                if (lyrics == null || lyrics.isEmpty) {
                  return _LyricsStage(
                    track: track,
                    child: const _LyricsMessage('Lyrics unavailable'),
                  );
                }
                if (lyrics.isSynced) {
                  return _LyricsStage(
                    track: track,
                    child: _AnimatedLyric(lines: lyrics.synced),
                  );
                }
                return _LyricsStage(
                  track: track,
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: Text(
                      lyrics.plain!,
                      style: const TextStyle(color: Color(0xFFD8D8D8), height: 1.7, fontSize: 18),
                    ),
                  ),
                );
              },
            ),
    );
  }
}

class _LyricsStage extends StatelessWidget {
  final WaveMusicTrack track;
  final Widget child;

  const _LyricsStage({required this.track, required this.child});

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        Positioned.fill(
          child: ImageFiltered(
            imageFilter: ImageFilter.blur(sigmaX: 28, sigmaY: 28),
            child: MusicArtwork(url: track.artworkUrl, logicalSize: 900),
          ),
        ),
        const ColoredBox(color: Color(0xB3070707)),
        const DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.centerLeft,
              end: Alignment.centerRight,
              colors: [
                Color(0xE6070707),
                Color(0x99070707),
                Color(0xCC070707),
              ],
            ),
          ),
        ),
        SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 28, 12),
            child: Column(
              children: [
                Align(
                  alignment: Alignment.centerLeft,
                  child: IconButton(
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.arrow_back_rounded, color: Colors.white),
                  ),
                ),
                Expanded(
                  child: Row(
                    children: [
                      SizedBox(
                        width: 220,
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            ClipRRect(
                              borderRadius: BorderRadius.circular(16),
                              child: SizedBox(
                                width: 168,
                                height: 168,
                                child: MusicArtwork(url: track.artworkUrl, logicalSize: 168),
                              ),
                            ),
                            const SizedBox(height: 16),
                            Text(
                              track.title,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 18,
                                fontWeight: FontWeight.w600,
                                height: 1.2,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              track.artist,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              textAlign: TextAlign.center,
                              style: const TextStyle(color: Color(0xFFB0B0B0), fontSize: 13),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 28),
                      Expanded(child: child),
                    ],
                  ),
                ),
                const _MusicTimeline(),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _AnimatedLyric extends StatelessWidget {
  final List<WaveMusicLyricLine> lines;

  const _AnimatedLyric({required this.lines});

  @override
  Widget build(BuildContext context) {
    final position = context.read<WaveMusicProvider>().player.position;
    return ValueListenableBuilder<Duration>(
      valueListenable: position,
      builder: (context, pos, _) {
        var active = 0;
        for (var i = 0; i < lines.length; i++) {
          if (lines[i].at <= pos) active = i;
        }
        final previous = active > 0 ? lines[active - 1].text : '';
        final current = lines[active].text;
        final next = active + 1 < lines.length ? lines[active + 1].text : '';
        return Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _GhostLine(previous),
            const SizedBox(height: 14),
            AnimatedSwitcher(
              duration: const Duration(milliseconds: 420),
              switchInCurve: Curves.easeOutCubic,
              switchOutCurve: Curves.easeInCubic,
              transitionBuilder: (child, animation) {
                final slide = Tween<Offset>(
                  begin: const Offset(0, 0.35),
                  end: Offset.zero,
                ).animate(animation);
                return FadeTransition(
                  opacity: animation,
                  child: SlideTransition(position: slide, child: child),
                );
              },
              child: Text(
                current.isEmpty ? '…' : current,
                key: ValueKey('$active|$current'),
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 32,
                  fontWeight: FontWeight.w600,
                  height: 1.25,
                ),
              ),
            ),
            const SizedBox(height: 14),
            _GhostLine(next),
          ],
        );
      },
    );
  }
}

class _GhostLine extends StatelessWidget {
  final String text;
  const _GhostLine(this.text);

  @override
  Widget build(BuildContext context) {
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 300),
      child: Text(
        text,
        key: ValueKey(text),
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(color: Color(0xFF8A8A8A), fontSize: 16, height: 1.3),
      ),
    );
  }
}

class _MusicTimeline extends StatelessWidget {
  const _MusicTimeline();

  @override
  Widget build(BuildContext context) {
    final player = context.read<WaveMusicProvider>().player;
    return ValueListenableBuilder<Duration>(
      valueListenable: player.duration,
      builder: (context, duration, _) {
        return ValueListenableBuilder<Duration>(
          valueListenable: player.position,
          builder: (context, position, _) {
            return Row(
              children: [
                ValueListenableBuilder<bool>(
                  valueListenable: player.playing,
                  builder: (context, playing, _) {
                    return IconButton(
                      onPressed: () => context.read<WaveMusicProvider>().togglePlayPause(),
                      icon: Icon(
                        playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                        color: Colors.white,
                      ),
                    );
                  },
                ),
                Expanded(
                  child: WaveMusicScrubber(
                    position: position,
                    duration: duration,
                    timesBelow: false,
                    onSeek: (to) => context.read<WaveMusicProvider>().seek(to),
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }
}

class _EmptyLyrics extends StatelessWidget {
  const _EmptyLyrics();

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        const _LyricsMessage('Nothing playing'),
        SafeArea(
          child: Align(
            alignment: Alignment.topLeft,
            child: IconButton(
              onPressed: () => Navigator.pop(context),
              icon: const Icon(Icons.arrow_back_rounded, color: Colors.white),
            ),
          ),
        ),
      ],
    );
  }
}

class _LyricsMessage extends StatelessWidget {
  final String message;
  const _LyricsMessage(this.message);

  @override
  Widget build(BuildContext context) {
    return Center(child: Text(message, style: const TextStyle(color: Color(0xFFB0B0B0), fontSize: 16)));
  }
}
