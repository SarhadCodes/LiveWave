import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'dart:ui';
import 'package:flutter/rendering.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:http/http.dart' as http;
import 'dart:async';
import 'dart:convert';
import 'package:live_wave/config/app_theme.dart';
import 'package:provider/provider.dart';
import 'dart:io';

import 'package:live_wave/models/playback_subtitle.dart';
import 'package:live_wave/iptv_exo_player.dart';
import 'package:live_wave/vod_player.dart';
import 'package:live_wave/providers/watch_history_provider.dart';
import 'package:live_wave/services/subtitle_service.dart';
import 'package:live_wave/services/firestore_service.dart';
import 'package:live_wave/utils/platform_detector.dart';
import 'package:shared_preferences/shared_preferences.dart';

class MediaCustomPlayerScreen extends StatefulWidget {
  final int? contentId;
  final int? tmdbId;
  final bool isMovie;
  final String title;
  final String? seriesTitle;
  final int? season;
  final int? episode;
  final int? releaseYear;
  final String? customUrl;
  final String? customSubtitleUrl;
  final List<PlaybackSubtitle> customSubtitles;
  /// KurdFilm catalogue id. Progress is stored against this, not an expiring URL.
  final String? kurdFilmId;
  /// Beenar playback ref. Progress is stored as beenar:// so resume can resolve a fresh stream.
  final String? beenarPlaybackRef;
  /// Optional HTTP headers for [customUrl] (e.g. KurdFilm Referer/UA).
  final Map<String, String>? customHeaders;
  final String? posterPath;
  final String? backdropPath;
  final int? xtreamSeriesId;

  const MediaCustomPlayerScreen({
    super.key,
    this.contentId,
    this.tmdbId,
    required this.isMovie,
    required this.title,
    this.seriesTitle,
    this.season,
    this.episode,
    this.releaseYear,
    this.customUrl,
    this.customSubtitleUrl,
    this.customSubtitles = const [],
    this.kurdFilmId,
    this.beenarPlaybackRef,
    this.customHeaders,
    this.posterPath,
    this.backdropPath,
    this.xtreamSeriesId,
  });

  @override
  State<MediaCustomPlayerScreen> createState() => _MediaCustomPlayerScreenState();
}

class _MediaCustomPlayerScreenState extends State<MediaCustomPlayerScreen>
    with WidgetsBindingObserver {
  VodPlayerHandle? _exoPlayer;
  static const _utilsChannel = MethodChannel('com.livewave.player/utils');
  // State
  bool _isLoading = true;
  bool _searchCancelled = false;
  bool _leavingSearch = false;
  bool _playbackOpened = false;
  final Stopwatch _vodClock = Stopwatch();
  String _statusMessage = 'INITIALIZING...';
  bool _showControls = true;
  Timer? _hideTimer;
  
  // Playback State
  bool _isPlaying = true;
  int _positionMs = 0;
  int _durationMs = 0;
  bool _scrubbing = false;
  int? _scrubMs;
  String? _videoUrl;
  String? _subtitleUrl;

  // Subtitle Engine
  List<SubtitleLine> _allSubtitles = [];
  SubtitleLine? _currentSubtitle;
  String _nextSubCountdown = '';
  bool _subtitleEnabled = true;
  int _subtitleIndex = -1;
  double _subtitleSize = 22.0;
  double _subtitleBgOpacity = 0.0; 
  String _decoderMode = 'hardware';
  String _surfaceType = 'surface';
  double _subtitleDelay = 0.0;
  bool _hardwareAcceleration = true;
  Timer? _positionTimer;
  bool _isExiting = false;
  bool _didSeekResume = false;
  WatchHistoryProvider? _watchHistory;
  
  // Settings UI State
  bool _showSettings = false;
  bool _showSyncSettings = false;
  int _selectedSettingIndex = 0;
  
  // Temporary staging variables
  double _tempDelay = 0.0;
  double _tempSize = 22.0;
  double _tempBg = 0.0;
  String _tempDecoder = 'hardware';
  String _tempSurface = 'surface';
  bool _tempHW = true;
  
  final List<String> _sizeLabels = ['Small', 'Normal', 'Large', 'Extra'];
  final List<double> _sizeValues = [16.0, 22.0, 28.0, 36.0];
  
  final List<String> _bgLabels = ['OFF', 'Low', 'Med', 'High'];
  final List<double> _bgValues = [0.0, 0.3, 0.6, 0.9];

  final List<String> _decoderLabels = ['Hardware', 'Software'];
  final List<String> _decoderValues = ['hardware', 'software'];

  final List<String> _surfaceLabels = ['Surface', 'Texture'];
  final List<String> _surfaceValues = ['surface', 'texture'];

  int _aspectRatioIndex = 0;
  int _tempAspectRatioIndex = 0;
  final List<String> _aspectLabels = ['Auto', '16:9', '4:3', 'Stretch', 'Zoom'];
  final List<String> _aspectValues = ['FIT', '16_9', '4_3', 'FILL', 'ZOOM'];

  // Extractor
  WebViewController? _extractorController;
  final FirestoreService _firestoreService = FirestoreService();
  
  // Smart Search State
  final List<String> _servers = [
    'https://www.vidking.net',
    'https://vidsrc.me',
    'https://vidsrc.to',
    'https://autoembed.co',
  ];
  int _currentServerIndex = 0;
  Timer? _serverTimeoutTimer;

  // Focus Management for TV
  final FocusNode _mainUIFocusNode = FocusNode(debugLabel: 'mainUI');
  final FocusScopeNode _settingsFocusNode = FocusScopeNode(debugLabel: 'settings');
  final FocusNode _playButtonFocusNode = FocusNode(debugLabel: 'playBtn');
  final FocusNode _sliderFocusNode = FocusNode(debugLabel: 'slider');
  final FocusNode _firstRowFocusNode = FocusNode(debugLabel: 'firstRow');
  final FocusNode _firstSyncRowFocusNode = FocusNode(debugLabel: 'firstSyncRow');

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WakelockPlus.enable();
    _lockToLandscape();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _lockToLandscape();
    });

    _loadSavedSettings();

    // Request initial focus for TV navigation
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _mainUIFocusNode.requestFocus();
    });

    _startPlaybackSequence();
  }

  int? get _historyContentId => widget.contentId ?? widget.tmdbId;

  VodPlayerHandle _newVodPlayer() {
    if (Platform.isIOS) return IosVodPlayerController();
    return IptvExoPlayerController();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _watchHistory ??= Provider.of<WatchHistoryProvider>(context, listen: false);
  }

  void _lockToLandscape() {
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    SystemChrome.setPreferredOrientations(const [
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted) {
      _lockToLandscape();
    } else if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused) {
      unawaited(_saveWatchProgress(notify: false));
    }
  }

  @override
  void didChangeMetrics() {
    if (!mounted) return;
    final views = WidgetsBinding.instance.platformDispatcher.views;
    if (views.isEmpty) return;
    final view = views.first;
    if (view.physicalSize.height > view.physicalSize.width) {
      _lockToLandscape();
    }
  }

  Future<void> _loadSavedSettings() async {
    final prefs = await SharedPreferences.getInstance();
    setState(() {
      _subtitleSize = prefs.getDouble('player_subtitleSize') ?? 22.0;
      _subtitleBgOpacity = prefs.getDouble('player_subtitleBg') ?? 0.0;
      _decoderMode = prefs.getString('player_decoder') ?? 'hardware';
      _surfaceType = prefs.getString('player_surface') ?? 'surface';
      _aspectRatioIndex = prefs.getInt('player_aspectRatio') ?? 0;
    });
  }

  Future<void> _saveSettings() async {
    final prefs = await SharedPreferences.getInstance();
    prefs.setDouble('player_subtitleSize', _subtitleSize);
    prefs.setDouble('player_subtitleBg', _subtitleBgOpacity);
    prefs.setString('player_decoder', _decoderMode);
    prefs.setString('player_surface', _surfaceType);
    prefs.setInt('player_aspectRatio', _aspectRatioIndex);
  }

  bool get _searchStopped => _searchCancelled || !mounted;

  void _markVod(String step) {
    debugPrint('[WAVE_VOD] ${_vodClock.elapsedMilliseconds}ms $step');
  }

  void _cancelSearchAndLeave() {
    if (_leavingSearch) return;
    _leavingSearch = true;
    _searchCancelled = true;
    _serverTimeoutTimer?.cancel();
    if (mounted) Navigator.of(context).pop();
  }

  Future<void> _startPlaybackSequence() async {
    if (_searchStopped) return;
    _vodClock
      ..reset()
      ..start();
    _markVod('tap ${widget.isMovie ? 'movie' : 'series'} ${widget.title}');
    if (widget.customUrl != null && widget.customUrl!.isNotEmpty) {
      _videoUrl = widget.customUrl;
      _subtitleUrl = widget.customSubtitles.isEmpty ? widget.customSubtitleUrl : null;
      _markVod('custom url');
      _onMediaFound();
      return;
    }

    if (widget.tmdbId == null) return;

    setState(() => _statusMessage = 'PROBING FAST SERVERS...');
    final baseServers = [
      '154.48.204.98/Flussonic251',
      '130.193.165.194/Flussonic247',
      '130.193.166.197/nasstore',
      '130.193.166.118/sss'
    ];

    final rawTitle = (widget.isMovie ? widget.title : (widget.seriesTitle ?? widget.title));
    final variations = <String>{
      rawTitle.trim(),
      rawTitle.replaceAll(RegExp(r'[^a-zA-Z0-9 ]'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim()
    };
    
    final cleanAlpha = variations.last;
    if (cleanAlpha.isNotEmpty) {
      variations.add(cleanAlpha.replaceAll(' ', ''));
      variations.add(cleanAlpha.replaceAll(' ', '.'));
      variations.add(cleanAlpha.replaceAll(' ', '-'));
      variations.add(cleanAlpha.replaceAll(' ', '_'));
      variations.add(cleanAlpha.split(' ').map((w) => w.isNotEmpty ? w[0].toUpperCase() + w.substring(1).toLowerCase() : '').join(''));
      
      if (widget.releaseYear != null) {
        variations.add('$cleanAlpha ${widget.releaseYear}');
        variations.add('$cleanAlpha.${widget.releaseYear}');
        variations.add('${cleanAlpha.replaceAll(' ', '.')}.${widget.releaseYear}');
      }
    }
    
    // Most common case is exact match or dots. Order variations intelligently.
    final uniqueVariations = variations.expand((v) => [v, v.toLowerCase(), v.toUpperCase()]).toSet().toList();
    final priorityTitles = <String>[
      rawTitle.trim(),
      cleanAlpha,
      cleanAlpha.replaceAll(' ', '.'),
      cleanAlpha.replaceAll(' ', ''),
      rawTitle.trim().toLowerCase(),
      cleanAlpha.toLowerCase(),
      cleanAlpha.replaceAll(' ', '.').toLowerCase(),
    ].where((title) => title.trim().isNotEmpty).toSet().toList();

    final priorityUrls = _videoCandidates(baseServers, priorityTitles, primaryOnly: true);
    final allUrls = _videoCandidates(baseServers, uniqueVariations, primaryOnly: false);
    final prioritySet = priorityUrls.toSet();
    final tailUrls = allUrls.where((url) => !prioritySet.contains(url)).toList();

    // The file probe and the saved override do not depend on each other.
    final overrideFuture = _firestoreService
        .getMediaOverride(widget.tmdbId!, isMovie: widget.isMovie)
        .timeout(const Duration(seconds: 8), onTimeout: () => null);

    _markVod('priority probe start urls=${priorityUrls.length}');
    final foundVideoUrl = await _probeVideoUrls(priorityUrls);
    _markVod('priority probe done hit=${foundVideoUrl != null}');
    if (_searchStopped) return;
    if (foundVideoUrl != null) {
      await _openProbedVideo(foundVideoUrl, uniqueVariations);
      return;
    }

    if (mounted) setState(() => _statusMessage = 'CHECKING OVERRIDES...');
    _markVod('override wait');
    final override = await overrideFuture;
    _markVod('override done');
    if (_searchStopped) return;
    if (_applyOverride(override)) return;

    _markVod('tail probe start urls=${tailUrls.length}');
    if (mounted) setState(() => _statusMessage = 'PROBING FAST SERVERS...');
    final tailVideoUrl = await _probeVideoUrls(tailUrls);
    _markVod('tail probe done hit=${tailVideoUrl != null}');
    if (_searchStopped) return;
    if (tailVideoUrl != null) {
      await _openProbedVideo(tailVideoUrl, uniqueVariations);
      return;
    }

    _markVod('webview fallback');
    _startSmartServerSearch();
  }

  List<String> _videoCandidates(List<String> hosts, List<String> titles, {required bool primaryOnly}) {
    final urls = <String>[];
    final year = widget.releaseYear ?? 2025;
    final years = primaryOnly ? [year] : [year, year - 1, year + 1];
    final season = widget.season.toString().padLeft(2, '0');
    final episode = widget.episode.toString().padLeft(2, '0');
    for (final host in hosts) {
      for (final titleVar in titles) {
        if (titleVar.trim().isEmpty) continue;
        if (widget.isMovie) {
          for (final y in years) {
            urls.add('http://$host/EnglishMovies1/$y/$titleVar-NoSub.mp4');
            urls.add('http://$host/EnglishMovies/$y/$titleVar-NoSub.mp4');
          }
          if (!primaryOnly) {
            urls.add('http://$host/EnglishMovies1/OTHER/$titleVar-NoSub.mp4');
            urls.add('http://$host/EnglishMovies/OTHER/$titleVar-NoSub.mp4');
          }
        } else {
          urls.add('http://$host/EnglishTvSeries1/$titleVar-S${season}E$episode.mp4');
          urls.add('http://$host/EnglishTvSeries/$titleVar-S${season}E$episode.mp4');
          urls.add('http://$host/EnglishTvSeries1/$titleVar.S${season}E$episode.mp4');
          urls.add('http://$host/EnglishTvSeries/$titleVar.S${season}E$episode.mp4');
        }
      }
    }
    return urls;
  }

  Future<String?> _probeVideoUrls(List<String> urls) async {
    const batchSize = 25;
    for (var i = 0; i < urls.length; i += batchSize) {
      if (_searchStopped || _playbackOpened) return null;
      final end = i + batchSize > urls.length ? urls.length : i + batchSize;
      final chunk = urls.sublist(i, end);
      final batchStarted = _vodClock.elapsedMilliseconds;
      final chunkResults = await Future.wait(chunk.map((url) async {
        try {
          final res = await http.head(Uri.parse(url)).timeout(const Duration(seconds: 2));
          if (res.statusCode == 200) return url;
        } catch (_) {}
        return null;
      }));
      _markVod('probe batch ${i ~/ batchSize} took ${_vodClock.elapsedMilliseconds - batchStarted}ms');
      if (_searchStopped || _playbackOpened) return null;
      for (final url in chunkResults) {
        if (url != null) return url;
      }
    }
    return null;
  }

  Future<void> _openProbedVideo(String foundVideoUrl, List<String> uniqueVariations) async {
    if (_searchStopped || _playbackOpened) return;
    _markVod('subtitle probe start');
    final foundSubtitleUrl = await _probeSubtitleUrls(_subtitleCandidates(foundVideoUrl, uniqueVariations));
    _markVod('subtitle probe done hit=${foundSubtitleUrl != null}');
    if (_searchStopped || _playbackOpened) return;
    _videoUrl = foundVideoUrl;
    _subtitleUrl = foundSubtitleUrl ?? '';
    _onMediaFound();
  }

  List<String> _subtitleCandidates(String foundVideoUrl, List<String> uniqueVariations) {
    final uri = Uri.parse(foundVideoUrl);
    final fullBaseUrl = '${uri.scheme}://${uri.host}${uri.path.split('/English')[0]}';
    final vName = uri.pathSegments.last.replaceAll('.mp4', '');
    final currentFolderUrl = foundVideoUrl.substring(0, foundVideoUrl.lastIndexOf('/') + 1);
    final subUrlsToTry = <String>[
      '$currentFolderUrl$vName.srt',
      '$currentFolderUrl$vName.mp4.srt',
    ];
    if (widget.isMovie) {
      final titleVar = vName.replaceAll('-NoSub', '');
      final year = widget.releaseYear ?? 2025;
      subUrlsToTry.addAll([
        '$fullBaseUrl/EnglishMovies-Subtitle/Ku/$year/$titleVar-Ku.srt',
        '$fullBaseUrl/EnglishMovies-Subtitle/Ku/$year/$titleVar.srt',
        '$fullBaseUrl/EnglishMovies-Subtitle/Ku/OTHER/$titleVar-Ku.srt',
        '$fullBaseUrl/EnglishMovies1/$year/$titleVar.srt',
        '$fullBaseUrl/EnglishMovies1/OTHER/$titleVar.srt',
      ]);
    } else {
      final season = widget.season.toString().padLeft(2, '0');
      final episode = widget.episode.toString().padLeft(2, '0');
      for (final titleVar in uniqueVariations) {
        subUrlsToTry.addAll([
          '$fullBaseUrl/EnglishTvSeries-Subtitle/Ku/$titleVar-Ku-S${season}E$episode.srt',
          '$fullBaseUrl/EnglishTvSeries-Subtitle/Ku/$titleVar-S${season}E$episode.srt',
          '$fullBaseUrl/EnglishTvSeries1/$titleVar-S${season}E$episode.srt',
          '$fullBaseUrl/EnglishTvSeries1/$titleVar.S${season}E$episode.srt',
          '$fullBaseUrl/EnglishTvSeries/$titleVar.S${season}E$episode.srt',
          '$fullBaseUrl/EnglishTvSeries/$titleVar-S${season}E$episode.srt',
        ]);
      }
    }
    return subUrlsToTry;
  }

  Future<String?> _probeSubtitleUrls(List<String> urls) async {
    const batchSize = 6;
    for (var i = 0; i < urls.length; i += batchSize) {
      if (_searchStopped || _playbackOpened) return null;
      final end = i + batchSize > urls.length ? urls.length : i + batchSize;
      final chunk = urls.sublist(i, end);
      final chunkResults = await Future.wait(chunk.map((subUrl) async {
        try {
          final res = await http
              .get(
                Uri.parse('$subUrl?t=${DateTime.now().millisecondsSinceEpoch}'),
                headers: const {'Range': 'bytes=0-1024'},
              )
              .timeout(const Duration(seconds: 3));
          if (res.statusCode == 200 || res.statusCode == 206) return subUrl;
        } catch (_) {}
        return null;
      }));
      if (_searchStopped || _playbackOpened) return null;
      for (final url in chunkResults) {
        if (url != null) return url;
      }
    }
    return null;
  }

  bool _applyOverride(Map<String, dynamic>? override) {
    if (_searchStopped || _playbackOpened || override == null) return false;
    if (widget.isMovie) {
      _videoUrl = override['url'];
      _subtitleUrl = override['srtUrl'];
    } else {
      final seasonKey = 's${widget.season}';
      final episodeKey = 'e${widget.episode}';
      final seasonData = override[seasonKey];
      if (seasonData != null && seasonData[episodeKey] != null) {
        _videoUrl = seasonData[episodeKey]['url'];
        _subtitleUrl = seasonData[episodeKey]['srtUrl'];
      }
    }
    if (_videoUrl == null) return false;
    _markVod('override hit');
    _onMediaFound();
    return true;
  }

  void _startSmartServerSearch() {
    if (_searchStopped) return;
    _serverTimeoutTimer?.cancel();
    
    if (_currentServerIndex >= _servers.length) {
      if (mounted) setState(() => _statusMessage = 'NO STREAMS FOUND. TRY LATER.');
      return;
    }

    final baseUrl = _servers[_currentServerIndex];
    final url = widget.isMovie
        ? '$baseUrl/embed/movie/${widget.tmdbId}?autoPlay=true'
        : '$baseUrl/embed/tv/${widget.tmdbId}/${widget.season}/${widget.episode}?autoPlay=true';

    _markVod('webview server ${_currentServerIndex + 1}/${_servers.length}');
    setState(() => _statusMessage = 'SEARCHING SERVER ${_currentServerIndex + 1}/${_servers.length}...');

    _extractorController = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..addJavaScriptChannel('Extractor', onMessageReceived: (msg) {
        if (_searchStopped) return;
        try {
          final data = jsonDecode(msg.message);
          if (data['url'] != null && _videoUrl == null && !_searchCancelled) {
            _serverTimeoutTimer?.cancel();
            setState(() { _videoUrl = data['url']; _isLoading = false; });
            _onMediaFound();
          }
        } catch (_) {}
      })
      ..setNavigationDelegate(NavigationDelegate(
        onPageFinished: (url) {
          _extractorController?.runJavaScript('''
            setInterval(() => {
              try {
                // 1. Network Sniffer: Check browser network logs for m3u8 streams
                const resources = performance.getEntriesByType('resource');
                for(let r of resources) {
                  if(r.name.includes('.m3u8') || (r.name.includes('.mp4') && !r.name.includes('blank.mp4'))) {
                     Extractor.postMessage(JSON.stringify({url: r.name}));
                     return;
                  }
                }
                
                // 2. DOM Sniffer: Check HTML5 video elements and sources
                const vids = document.querySelectorAll('video');
                for(let v of vids) {
                  if(v.src && (v.src.includes('.m3u8') || v.src.includes('.mp4')) && !v.src.includes('blob:')) {
                    Extractor.postMessage(JSON.stringify({url: v.src}));
                    return;
                  }
                  const sources = v.querySelectorAll('source');
                  for(let s of sources) {
                    if(s.src && (s.src.includes('.m3u8') || s.src.includes('.mp4')) && !s.src.includes('blob:')) {
                      Extractor.postMessage(JSON.stringify({url: s.src}));
                      return;
                    }
                  }
                }
              } catch(e) {}
            }, 1000);
          ''');
        }
      ))
      ..loadRequest(Uri.parse(url));

    // Fallback to next server if this one fails after 12 seconds
    _serverTimeoutTimer = Timer(const Duration(seconds: 12), () {
      if (_searchStopped) return;
      if (_videoUrl == null && mounted) {
        _currentServerIndex++;
        _startSmartServerSearch();
      }
    });
  }

  void _onMediaFound() {
    if (_searchStopped || _playbackOpened) return;
    _playbackOpened = true;
    _markVod('player open');
    setState(() {
      _isLoading = false;
      _statusMessage = 'READY';
    });
    unawaited(_startNativePlayback());
    _startHideTimer();
    _startPositionTimer();
    _loadSubtitleFile();
  }

  Future<void> _loadSubtitleFile() async {
    if (widget.customSubtitles.isNotEmpty) {
      final kurdish = widget.customSubtitles.indexWhere((t) => t.isKurdish);
      await _selectSubtitle(kurdish >= 0 ? kurdish : 0);
      return;
    }
    if (_subtitleUrl != null && _subtitleUrl!.isNotEmpty) {
      setState(() => _statusMessage = 'DOWNLOADING KURDISH SUBS...');
      try {
        final track = SubtitleTrack(language: 'Kurdish', languageId: 'ku', fileName: 'primary.srt', downloadUrl: _subtitleUrl!, format: 'srt');
        final filePath = await SubtitleService.downloadAndExtractSubtitle(track);
        if (filePath != null) {
          final lines = await SubtitleService.parseSrt(filePath);
          if (lines.isNotEmpty) {
            setState(() { 
              _allSubtitles = lines; 
              _statusMessage = 'SUBS LOADED: ${lines.length} LINES';
            });
            return;
          }
        }
      } catch (e) {
        setState(() => _statusMessage = 'SUB DOWNLOAD ERROR');
      }
    }

    try {
      final results = widget.isMovie
          ? await SubtitleService.getMovieSubtitles(widget.tmdbId!, widget.title, releaseYear: widget.releaseYear)
          : await SubtitleService.getTvShowSubtitles(widget.tmdbId!, widget.seriesTitle ?? widget.title, season: widget.season, episode: widget.episode);
      final foundKurdish = results.where((t) => t.language.toLowerCase().contains('kurd')).toList();
      if (foundKurdish.isNotEmpty) {
        final filePath = await SubtitleService.downloadAndExtractSubtitle(foundKurdish.first);
        if (filePath != null) {
          final lines = await SubtitleService.parseSrt(filePath);
          setState(() => _allSubtitles = lines);
        }
      }
    } catch (_) {}
  }

  Future<void> _selectSubtitle(int index) async {
    if (index < 0 || index >= widget.customSubtitles.length) {
      if (!mounted) return;
      setState(() {
        _subtitleEnabled = false;
        _subtitleIndex = -1;
        _currentSubtitle = null;
      });
      return;
    }
    final track = widget.customSubtitles[index];
    try {
      final response = await http.get(Uri.parse(track.url), headers: track.headers);
      if (response.statusCode != 200 || !mounted) return;
      // Kurdish VTT is UTF-8. The response charset is often Latin-1, which
      // would turn the Arabic script into mojibake if we used response.body.
      final lines = SubtitleService.parseCueText(utf8.decode(response.bodyBytes, allowMalformed: true));
      if (!mounted) return;
      setState(() {
        _allSubtitles = lines;
        _subtitleEnabled = lines.isNotEmpty;
        _subtitleIndex = index;
        _currentSubtitle = null;
      });
    } catch (_) {}
  }

  void _startPositionTimer() {
    _positionTimer?.cancel();
    _positionTimer = Timer.periodic(const Duration(seconds: 1), (timer) async {
      if (!mounted || _exoPlayer == null) return;
      try {
        final pos = await _exoPlayer!.getPosition();
        if (!mounted) return;
        setState(() {
          if (!_scrubbing) {
            _positionMs = (pos['position'] as num?)?.toInt() ?? _positionMs;
          }
          _durationMs = (pos['duration'] as num?)?.toInt() ?? _durationMs;
          _isPlaying = pos['isPlaying'] as bool? ?? _isPlaying;
        });
        if (timer.tick % 5 == 0) {
          unawaited(_saveWatchProgress(notify: false));
        }
      } catch (_) {}

      if (_allSubtitles.isEmpty) return;
      final int currentMs = _positionMs + (_subtitleDelay * 1000).toInt();
      SubtitleLine? active;
      for (final line in _allSubtitles) {
        final s = line.start.inMilliseconds;
        final e = line.end.inMilliseconds;
        if (currentMs >= s - 500 && currentMs <= e + 300) {
          active = line;
          break;
        }
      }
      if (_currentSubtitle != active && mounted) {
        setState(() => _currentSubtitle = active);
      }
    });
  }

  Future<void> _startNativePlayback() async {
    final url = _videoUrl;
    if (url == null || url.isEmpty) return;
    try {
      _exoPlayer ??= _newVodPlayer();
      _exoPlayer!.onEvent = (event, data) {
        if (_didSeekResume) return;
        final ready = event == 'firstFrameRendered' ||
            event == 'playing' ||
            (event == 'stateChanged' && data['state'] == 'READY');
        if (ready) {
          unawaited(_resumeIfNeeded());
        }
      };
      await _exoPlayer!.ensureInitialized();
      if (mounted) setState(() {});
      await _exoPlayer!.mountTextureAndAttachSurface();
      await _exoPlayer!.setVodSource(
        url,
        headers: widget.customHeaders ?? const {'User-Agent': 'Mozilla/5.0'},
        subtitleUrl: _subtitleUrl,
      );
      _exoPlayer!.applyAspectRatio(modeIndex: _aspectRatioIndex);
      if (mounted) {
        setState(() {
          _isLoading = false;
          _statusMessage = 'playing';
          _isPlaying = true;
        });
      }
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _mainUIFocusNode.requestFocus();
      });
    } catch (e) {
      debugPrint('[VOD] playback start failed: $e');
      if (mounted) {
        setState(() {
          _isLoading = false;
          _statusMessage = 'NO STREAMS FOUND';
        });
      }
    }
  }

  Future<void> _resumeIfNeeded() async {
    if (_didSeekResume || !mounted) return;
    final contentId = _historyContentId;
    final history = _watchHistory;
    if (contentId == null || history == null) return;
    final start = history.resumePositionMs(
      contentId: contentId,
      isMovie: widget.isMovie,
      season: widget.season,
      episode: widget.episode,
    );
    if (start == null) {
      _didSeekResume = true;
      return;
    }
    _didSeekResume = true;
    await _exoPlayer?.seekTo(start);
    if (mounted) {
      setState(() => _positionMs = start);
    }
  }

  Future<void> _saveWatchProgress({bool notify = true}) async {
    final contentId = _historyContentId;
    final history = _watchHistory;
    if (contentId == null || history == null) return;
    if (_positionMs < 8000) return;
    await history.recordProgress(
      contentId: contentId,
      isMovie: widget.isMovie,
      title: widget.title,
      seriesTitle: widget.seriesTitle,
      posterPath: widget.posterPath ?? '',
      backdropPath: widget.backdropPath ?? '',
      tmdbId: widget.tmdbId,
      xtreamSeriesId: widget.xtreamSeriesId,
      streamUrl: widget.kurdFilmId != null && widget.kurdFilmId!.isNotEmpty
          ? 'kurdfilm://${widget.kurdFilmId}'
          : widget.beenarPlaybackRef != null && widget.beenarPlaybackRef!.isNotEmpty
              ? 'beenar://${widget.beenarPlaybackRef}'
              : (widget.customUrl != null && !widget.customUrl!.startsWith('file:'))
                  ? widget.customUrl
                  : null,
      season: widget.season,
      episode: widget.episode,
      episodeTitle: widget.isMovie ? null : widget.title,
      positionMs: _positionMs,
      durationMs: _durationMs,
      releaseYear: widget.releaseYear,
      notify: notify,
    );
  }

  void _togglePlay() {
    if (_isPlaying) {
      _exoPlayer?.pause();
    } else {
      _exoPlayer?.resume();
    }
    setState(() => _isPlaying = !_isPlaying);
  }

  void _seek(double value) {
    _exoPlayer?.seekTo(value.toInt());
  }

  int get _shownPositionMs => _scrubbing ? (_scrubMs ?? _positionMs) : _positionMs;

  void _beginScrub(double value) {
    _hideTimer?.cancel();
    setState(() {
      _scrubbing = true;
      _scrubMs = value.round();
    });
  }

  void _updateScrub(double value) {
    setState(() => _scrubMs = value.round());
  }

  void _endScrub(double value) {
    final target = value.round();
    setState(() {
      _scrubbing = false;
      _scrubMs = null;
      _positionMs = target;
    });
    _exoPlayer?.seekTo(target);
    _startHideTimer();
  }

  @override
  void dispose() {
    _searchCancelled = true;
    _serverTimeoutTimer?.cancel();
    unawaited(_saveWatchProgress());
    WidgetsBinding.instance.removeObserver(this);
    WakelockPlus.disable();
    _hideTimer?.cancel();
    _positionTimer?.cancel();
    _serverTimeoutTimer?.cancel();
    _exoPlayer?.dispose();
    
    _mainUIFocusNode.dispose();
    _settingsFocusNode.dispose();
    _playButtonFocusNode.dispose();
    _sliderFocusNode.dispose();
    
    if (PlatformDetector.isTV) {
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
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    super.dispose();
  }

  Future<void> _confirmExit() async {
    if (_isExiting) return;
    setState(() => _isExiting = true);
    
    final wasPlaying = _isPlaying;
    if (_isPlaying) _exoPlayer?.pause();

    final result = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (context) {
        return FocusScope(
          autofocus: true,
          child: AlertDialog(
            backgroundColor: const Color(0xFF1E1E1E),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            title: const Text('Exit Player', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
            content: const Text('Are you sure you want to stop watching?', style: TextStyle(color: Colors.white70)),
            actions: [
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  Expanded(child: _buildActionButton('No', Colors.white12, Colors.white, () => Navigator.pop(context, false), onBack: () => Navigator.pop(context, false))),
                  const SizedBox(width: 16),
                  Expanded(child: _buildActionButton('Yes', AppTheme.primaryColor, Colors.black, () => Navigator.pop(context, true), onBack: () => Navigator.pop(context, false))),
                ],
              ),
            ],
          ),
        );
      },
    );

    if (result == true) {
      if (mounted) Navigator.pop(context);
    } else {
      if (wasPlaying) _exoPlayer?.resume();
      // CRITICAL: Restore focus to player UI if user stayed
      _mainUIFocusNode.requestFocus();
    }
    if (mounted) setState(() => _isExiting = false);
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvoked: (didPop) {
        if (didPop) return;
        if (_isLoading) {
          _cancelSearchAndLeave();
          return;
        }
        if (_showSettings) {
          _closeSettings();
        } else {
          _confirmExit();
        }
      },
      child: Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        children: [
          if (!_isLoading && _videoUrl != null)
            _buildTexturePlayer(),
          if (_isLoading)
            Stack(
              children: [
                Center(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const SizedBox(
                        width: 28,
                        height: 28,
                        child: CircularProgressIndicator(
                          color: Colors.white,
                          strokeWidth: 1.4,
                        ),
                      ),
                      const SizedBox(height: 22),
                      Text(
                        _statusMessage,
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.62),
                          fontSize: 13,
                          fontWeight: FontWeight.w500,
                          letterSpacing: 0.8,
                        ),
                      ),
                    ],
                  ),
                ),
                SafeArea(
                  child: Align(
                    alignment: Alignment.topLeft,
                    child: IconButton(
                      icon: const Icon(Icons.arrow_back_ios_new_rounded, color: Colors.white, size: 18),
                      onPressed: _cancelSearchAndLeave,
                    ),
                  ),
                ),
              ],
            ),
          if (!_isLoading) _buildFlutterUI(),
          
          if (_showSettings) _buildPremiumSettings(),
          
          // SUBTITLE OVERLAY - hidden when settings are open
          if (!_isLoading && _subtitleEnabled && _currentSubtitle != null && !_showSettings)
            Positioned(
              bottom: _showControls || _showSettings ? 150 : 60, left: 0, right: 0,
              child: IgnorePointer(
                child: Center(
                  child: Container(
                    margin: const EdgeInsets.symmetric(horizontal: 24),
                    padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
                    decoration: BoxDecoration(
                      color: Colors.black.withOpacity(_subtitleBgOpacity),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      _currentSubtitle!.text,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: _subtitleSize,
                        fontWeight: FontWeight.bold,
                        fontFamily: 'K24Kurdish',
                        height: 1.4,
                        shadows: const [
                          Shadow(offset: Offset(1, 1), blurRadius: 3, color: Colors.black),
                          Shadow(offset: Offset(-1, -1), blurRadius: 3, color: Colors.black),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    ),
  );
}



  void _openSettings() {
    _exoPlayer?.pause();
    setState(() {
      _tempSize = _subtitleSize;
      _tempBg = _subtitleBgOpacity;
      _showSettings = true;
      _showControls = true;
      _isPlaying = false;
    });
    _hideTimer?.cancel();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _firstRowFocusNode.requestFocus();
    });
  }

  void _closeSettings() {
    _exoPlayer?.resume();
    setState(() {
      _showSettings = false;
      _isPlaying = true;
    });
    _mainUIFocusNode.requestFocus();
    _startHideTimer();
  }

  void _applySettings() {
    setState(() {
      _subtitleSize = _tempSize;
      _subtitleBgOpacity = _tempBg;
      _showSettings = false;
      _isPlaying = true;
    });
    _saveSettings();
    _exoPlayer?.resume();
    _mainUIFocusNode.requestFocus();
    _startHideTimer();
  }

  void _openSyncSettings() {
    _exoPlayer?.pause();
    setState(() {
      _tempDelay = _subtitleDelay;
      _tempAspectRatioIndex = _aspectRatioIndex;
      _showSyncSettings = true;
      _showControls = true;
      _isPlaying = false;
    });
    _hideTimer?.cancel();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _firstSyncRowFocusNode.requestFocus();
    });
  }

  void _closeSyncSettings() {
    _exoPlayer?.resume();
    setState(() {
      _showSyncSettings = false;
      _isPlaying = true;
    });
    _mainUIFocusNode.requestFocus();
    _startHideTimer();
  }

  void _applySyncSettings() {
    _exoPlayer?.resume();
    _exoPlayer?.applyAspectRatio(modeIndex: _tempAspectRatioIndex);
    setState(() {
      _subtitleDelay = _tempDelay;
      _aspectRatioIndex = _tempAspectRatioIndex;
      _showSyncSettings = false;
      _isPlaying = true;
    });
    _mainUIFocusNode.requestFocus();
    _startHideTimer();
  }

  Widget _buildSyncSettings() {
    return Positioned.fill(
      child: FocusScope(
        node: _settingsFocusNode,
        autofocus: true,
        child: GestureDetector(
          onTap: _closeSyncSettings,
          child: Container(
            color: Colors.black.withValues(alpha: 0.7),
            alignment: Alignment.centerRight,
            child: GestureDetector(
              onTap: () {},
              child: Container(
                width: 420,
                margin: const EdgeInsets.fromLTRB(0, 18, 18, 18),
                constraints: BoxConstraints(
                  maxHeight: MediaQuery.sizeOf(context).height - 36,
                ),
                decoration: BoxDecoration(
                  color: const Color(0xF2161618),
                  borderRadius: BorderRadius.circular(32),
                  border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
                ),
                child: Column(
                  children: [
                    Expanded(
                      child: SingleChildScrollView(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            _buildSheetHeader('Picture', 'Sync and frame'),
                            _buildDelayControl(),
                            _choicePills(
                              label: 'ASPECT',
                              options: _aspectLabels,
                              selected: _tempAspectRatioIndex,
                              onSelected: (index) => setState(() => _tempAspectRatioIndex = index),
                              onBack: _closeSyncSettings,
                            ),
                          ],
                        ),
                      ),
                    ),
                    _buildSheetActions(_applySyncSettings, _closeSyncSettings),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildPremiumSettings() {
    return Positioned.fill(
      child: FocusScope(
        node: _settingsFocusNode,
        autofocus: true,
        child: GestureDetector(
          onTap: _closeSettings,
          child: Container(
            color: Colors.black.withValues(alpha: 0.7),
            alignment: Alignment.centerRight,
            child: GestureDetector(
              onTap: () {},
              child: Container(
                width: 420,
                margin: const EdgeInsets.fromLTRB(0, 18, 18, 18),
                constraints: BoxConstraints(
                  maxHeight: MediaQuery.sizeOf(context).height - 36,
                ),
                decoration: BoxDecoration(
                  color: const Color(0xF2161618),
                  borderRadius: BorderRadius.circular(32),
                  border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
                ),
                child: Column(
                  children: [
                    Expanded(
                      child: SingleChildScrollView(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                      _buildSheetHeader('Settings', 'Subtitles'),
                      if (widget.customSubtitles.isNotEmpty) ...[
                        _buildClickableRow(
                          icon: Icons.subtitles_off,
                          label: _subtitleEnabled ? 'Subtitles: On' : 'Subtitles: Off',
                          onTap: () {
                            if (_subtitleEnabled) {
                              setState(() {
                                _subtitleEnabled = false;
                                _currentSubtitle = null;
                              });
                            } else if (_subtitleIndex >= 0) {
                              setState(() => _subtitleEnabled = true);
                            } else {
                              final kurdish = widget.customSubtitles.indexWhere((t) => t.isKurdish);
                              unawaited(_selectSubtitle(kurdish >= 0 ? kurdish : 0));
                            }
                          },
                          onBack: _closeSettings,
                        ),
                        for (var i = 0; i < widget.customSubtitles.length; i++)
                          _buildClickableRow(
                            icon: Icons.closed_caption,
                            label: '${_subtitleIndex == i && _subtitleEnabled ? '● ' : ''}${widget.customSubtitles[i].label}',
                            onTap: () => unawaited(_selectSubtitle(i)),
                            onBack: _closeSettings,
                          ),
                      ],
                      _choicePills(
                        label: 'TEXT SIZE',
                        options: _sizeLabels,
                        selected: _sizeValues.indexOf(_tempSize).clamp(0, 3),
                        onSelected: (index) => setState(() => _tempSize = _sizeValues[index]),
                        focusNode: _firstRowFocusNode,
                        onBack: _closeSettings,
                      ),
                      _choicePills(
                        label: 'BACKGROUND',
                        options: _bgLabels,
                        selected: _bgValues.indexOf(_tempBg).clamp(0, 3),
                        onSelected: (index) => setState(() => _tempBg = _bgValues[index]),
                        onBack: _closeSettings,
                      ),
                          ],
                        ),
                      ),
                    ),
                    _buildSheetActions(_applySettings, _closeSettings),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSheetHeader(String title, String eyebrow) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 16, 24, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            eyebrow.toUpperCase(),
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.42),
              fontSize: 11,
              fontWeight: FontWeight.w600,
              letterSpacing: 2.2,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            title,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 24,
              fontWeight: FontWeight.w500,
              letterSpacing: -0.3,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSheetActions(VoidCallback onApply, VoidCallback onCancel) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 8, 24, 16),
      child: Column(
        children: [
          _buildActionButton('Apply', Colors.white, Colors.black, onApply, onBack: onCancel, primary: true),
          const SizedBox(height: 8),
          _buildActionButton('Cancel', Colors.transparent, Colors.white70, onCancel, onBack: onCancel),
        ],
      ),
    );
  }

  Widget _buildDelayControl() {
    final label = '${_tempDelay >= 0 ? '+' : ''}${_tempDelay.toStringAsFixed(1)}s';
    return Focus(
      focusNode: _firstSyncRowFocusNode,
      onKeyEvent: (node, event) {
        if (event is! KeyDownEvent) return KeyEventResult.ignored;
        if (event.logicalKey == LogicalKeyboardKey.arrowLeft) {
          if (_tempDelay > -10.0) setState(() => _tempDelay -= 0.5);
          return KeyEventResult.handled;
        }
        if (event.logicalKey == LogicalKeyboardKey.arrowRight) {
          if (_tempDelay < 10.0) setState(() => _tempDelay += 0.5);
          return KeyEventResult.handled;
        }
        if (event.logicalKey == LogicalKeyboardKey.escape ||
            event.logicalKey == LogicalKeyboardKey.goBack ||
            event.logicalKey == LogicalKeyboardKey.backspace) {
          _closeSyncSettings();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: Padding(
        padding: const EdgeInsets.fromLTRB(28, 18, 28, 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'SYNC',
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.42),
                fontSize: 11,
                fontWeight: FontWeight.w600,
                letterSpacing: 2.2,
              ),
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                _stepButton(Icons.remove_rounded, () {
                  if (_tempDelay > -10.0) setState(() => _tempDelay -= 0.5);
                }),
                Expanded(
                  child: Text(
                    label,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 32,
                      fontWeight: FontWeight.w500,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
                _stepButton(Icons.add_rounded, () {
                  if (_tempDelay < 10.0) setState(() => _tempDelay += 0.5);
                }),
              ],
            ),
            Align(
              alignment: Alignment.center,
              child: TextButton(
                onPressed: () => setState(() => _tempDelay = 0.0),
                child: Text(
                  'Reset',
                  style: TextStyle(color: Colors.white.withValues(alpha: 0.62), fontWeight: FontWeight.w600),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _stepButton(IconData icon, VoidCallback onTap) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        width: 52,
        height: 52,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: Colors.white.withValues(alpha: 0.08),
          border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
        ),
        child: Icon(icon, color: Colors.white, size: 22),
      ),
    );
  }

  Widget _choicePills({
    required String label,
    required List<String> options,
    required int selected,
    required ValueChanged<int> onSelected,
    required VoidCallback onBack,
    FocusNode? focusNode,
  }) {
    return Focus(
      focusNode: focusNode,
      onKeyEvent: (node, event) {
        if (event is! KeyDownEvent) return KeyEventResult.ignored;
        if (event.logicalKey == LogicalKeyboardKey.arrowLeft) {
          if (selected > 0) onSelected(selected - 1);
          return KeyEventResult.handled;
        }
        if (event.logicalKey == LogicalKeyboardKey.arrowRight) {
          if (selected < options.length - 1) onSelected(selected + 1);
          return KeyEventResult.handled;
        }
        if (event.logicalKey == LogicalKeyboardKey.escape ||
            event.logicalKey == LogicalKeyboardKey.goBack ||
            event.logicalKey == LogicalKeyboardKey.backspace) {
          onBack();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: Builder(
        builder: (context) {
          final focused = Focus.of(context).hasFocus;
          return Padding(
            padding: const EdgeInsets.fromLTRB(24, 12, 24, 0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.42),
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 2.2,
                  ),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (var i = 0; i < options.length; i++)
                      GestureDetector(
                        onTap: () => onSelected(i),
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 160),
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                          decoration: BoxDecoration(
                            color: i == selected ? Colors.white : Colors.white.withValues(alpha: 0.08),
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(
                              color: focused && i == selected ? Colors.white : Colors.transparent,
                              width: focused && i == selected ? 1.5 : 1,
                            ),
                          ),
                          child: Text(
                            options[i],
                            style: TextStyle(
                              color: i == selected ? Colors.black : Colors.white.withValues(alpha: 0.82),
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _buildClickableRow({
    required IconData icon,
    required String label,
    required VoidCallback onTap,
    required VoidCallback onBack,
    bool autofocus = false,
  }) {
    return Focus(
      autofocus: autofocus,
      onKeyEvent: (node, event) {
        if (event is KeyDownEvent) {
          if (event.logicalKey == LogicalKeyboardKey.select || event.logicalKey == LogicalKeyboardKey.enter) {
            onTap();
            return KeyEventResult.handled;
          }
          if (event.logicalKey == LogicalKeyboardKey.escape || event.logicalKey == LogicalKeyboardKey.goBack || event.logicalKey == LogicalKeyboardKey.backspace) {
            onBack();
            return KeyEventResult.handled;
          }
        }
        return KeyEventResult.ignored;
      },
      child: Builder(
        builder: (context) {
          final hasFocus = Focus.of(context).hasFocus;
          return Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            child: GestureDetector(
              onTap: () {
                Focus.of(context).requestFocus();
                onTap();
              },
              behavior: HitTestBehavior.opaque,
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 150),
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                decoration: BoxDecoration(
                  color: hasFocus ? Colors.white.withValues(alpha: 0.1) : Colors.transparent,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Row(
                  children: [
                    Icon(icon, color: hasFocus ? AppTheme.primaryColor : Colors.white38, size: 20),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Text(label, style: TextStyle(
                        color: hasFocus ? Colors.white : Colors.white70,
                        fontSize: 15,
                        fontWeight: hasFocus ? FontWeight.w700 : FontWeight.w500,
                      )),
                    ),
                    if (hasFocus)
                      Icon(Icons.check_rounded, color: Colors.white.withValues(alpha: 0.8), size: 18),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildActionButton(String text, Color bgColor, Color textColor, VoidCallback onPressed, {required VoidCallback onBack, bool primary = false}) {
    return Focus(
      onKeyEvent: (node, event) {
        if (event is KeyDownEvent && (event.logicalKey == LogicalKeyboardKey.select || event.logicalKey == LogicalKeyboardKey.enter)) {
          onPressed();
          return KeyEventResult.handled;
        }
        if (event is KeyDownEvent && (event.logicalKey == LogicalKeyboardKey.escape || event.logicalKey == LogicalKeyboardKey.goBack || event.logicalKey == LogicalKeyboardKey.backspace)) {
          onBack();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: Builder(
        builder: (context) {
          final hasFocus = Focus.of(context).hasFocus;
          return GestureDetector(
            onTap: onPressed,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 150),
              padding: const EdgeInsets.symmetric(vertical: 11),
              decoration: BoxDecoration(
                color: hasFocus || primary ? Colors.white : bgColor,
                borderRadius: BorderRadius.circular(999),
              ),
              child: Center(
                child: Text(text, style: TextStyle(
                  color: hasFocus || primary ? Colors.black : textColor,
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0.2,
                )),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildTexturePlayer() {
    final player = (_exoPlayer ??= _newVodPlayer()).buildView();
    switch (_aspectRatioIndex) {
      case 1:
        return Positioned.fill(
          child: Center(child: AspectRatio(aspectRatio: 16 / 9, child: player)),
        );
      case 2:
        return Positioned.fill(
          child: Center(child: AspectRatio(aspectRatio: 4 / 3, child: player)),
        );
      case 3:
        return Positioned.fill(child: player);
      case 4:
        return Positioned.fill(
          child: Transform.scale(scale: 1.2, child: player),
        );
      default:
        return Positioned.fill(child: player);
    }
  }

  Widget _buildFlutterUI() {
    return Focus(
      focusNode: _mainUIFocusNode,
      autofocus: true,
      onKeyEvent: (node, event) {
        if (event is KeyDownEvent) {
          if (_showSettings || _showSyncSettings) return KeyEventResult.ignored;

          if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
            if (_showControls) {
              if (_sliderFocusNode.hasFocus) {
                setState(() => _showControls = false);
                _mainUIFocusNode.requestFocus();
                return KeyEventResult.handled;
              }
            }
          }

          if (event.logicalKey == LogicalKeyboardKey.select || event.logicalKey == LogicalKeyboardKey.enter) {
            if (!_showControls) {
              setState(() => _showControls = true);
              _playButtonFocusNode.requestFocus();
              _startHideTimer();
            }
            return KeyEventResult.handled;
          }
          
          if (!_showControls) {
            if (event.logicalKey == LogicalKeyboardKey.arrowLeft) {
              _seek(_positionMs - 10000.0);
              return KeyEventResult.handled;
            }
            if (event.logicalKey == LogicalKeyboardKey.arrowRight) {
              _seek(_positionMs + 10000.0);
              return KeyEventResult.handled;
            }
          }

          if (event.logicalKey == LogicalKeyboardKey.space) {
            _togglePlay();
            return KeyEventResult.handled;
          }

          if (event.logicalKey == LogicalKeyboardKey.escape || event.logicalKey == LogicalKeyboardKey.goBack || event.logicalKey == LogicalKeyboardKey.backspace) {
            if (_showSettings) {
              _closeSettings();
              return KeyEventResult.handled;
            }
            if (_showSyncSettings) {
              _closeSyncSettings();
              return KeyEventResult.handled;
            }
            if (event.logicalKey == LogicalKeyboardKey.escape) {
              _confirmExit();
              return KeyEventResult.handled;
            }
          }
        }
        return KeyEventResult.ignored;
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () { 
          setState(() => _showControls = !_showControls); 
          if (_showControls) _startHideTimer(); 
        },
        child: Stack(
          children: [
            // Center area for gestures (Transparent)
            Positioned.fill(
              child: Row(
                children: [
                  // Left seek zone
                  Expanded(
                    child: GestureDetector(
                      behavior: HitTestBehavior.translucent,
                      onDoubleTap: () => _seek(_positionMs - 10000.0),
                      child: Container(color: Colors.transparent),
                    ),
                  ),
                  // Center tap zone (already handled by outer GestureDetector)
                  const SizedBox(width: 100),
                  // Right seek zone
                  Expanded(
                    child: GestureDetector(
                      behavior: HitTestBehavior.translucent,
                      onDoubleTap: () => _seek(_positionMs + 10000.0),
                      child: Container(color: Colors.transparent),
                    ),
                  ),
                ],
              ),
            ),
            
            Positioned.fill(
              child: IgnorePointer(
                ignoring: !_showControls,
                child: AnimatedOpacity(
                  duration: const Duration(milliseconds: 280),
                  curve: Curves.easeOut,
                  opacity: _showControls ? 1.0 : 0.0,
                  child: SafeArea(
                  child: Column(
                    children: [
                      _buildTopBar(),
                      const Spacer(),
                      _buildBottomBar(),
                    ],
                  ),
                ),
                ),
              ),
            ),

            if (_showSettings) _buildPremiumSettings(),
            if (_showSyncSettings) _buildSyncSettings(),
          ],
        ),
      ),
    );
  }

  Widget _buildTopBar() {
    final episodeLine = widget.seriesTitle == null
        ? null
        : 'Season ${widget.season ?? '-'}   ·   Episode ${widget.episode ?? '-'}';
    return FocusTraversalGroup(
      child: Container(
        padding: const EdgeInsets.fromLTRB(18, 14, 28, 36),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              Colors.black.withValues(alpha: 0.78),
              Colors.black.withValues(alpha: 0.28),
              Colors.transparent,
            ],
            stops: const [0.0, 0.55, 1.0],
          ),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            _buildFocusableButton(Icons.arrow_back_ios_new_rounded, _confirmExit, size: 16),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (widget.seriesTitle != null)
                    Text(
                      widget.seriesTitle!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.55),
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        letterSpacing: 1.6,
                      ),
                    ),
                  Text(
                    widget.title,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 20,
                      fontWeight: FontWeight.w500,
                      letterSpacing: 0.15,
                      height: 1.2,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  if (episodeLine != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 3),
                      child: Text(
                        episodeLine,
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.46),
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                          letterSpacing: 0.4,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBottomBar() {
    return FocusTraversalGroup(
      child: Container(
        padding: const EdgeInsets.fromLTRB(28, 48, 28, 18),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.bottomCenter,
            end: Alignment.topCenter,
            colors: [
              Colors.black.withValues(alpha: 0.82),
              Colors.black.withValues(alpha: 0.34),
              Colors.transparent,
            ],
            stops: const [0.0, 0.62, 1.0],
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min, 
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              child: Row(
                children: [
                  Text(
                    _formatTime(_shownPositionMs),
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.88),
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                      letterSpacing: 0.4,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Focus(
                      focusNode: _sliderFocusNode,
                      onKeyEvent: (node, event) {
                        if (event is KeyDownEvent) {
                          if (event.logicalKey == LogicalKeyboardKey.arrowLeft) { _seek((_positionMs - 10000).toDouble()); return KeyEventResult.handled; }
                          if (event.logicalKey == LogicalKeyboardKey.arrowRight) { _seek((_positionMs + 10000).toDouble()); return KeyEventResult.handled; }
                        }
                        return KeyEventResult.ignored;
                      },
                      child: Builder(
                        builder: (context) {
                          final hasFocus = Focus.of(context).hasFocus;
                          final max = _durationMs <= 0 ? 1.0 : _durationMs.toDouble();
                          return SliderTheme(
                            data: SliderTheme.of(context).copyWith(
                              thumbColor: Colors.white,
                              activeTrackColor: Colors.white,
                              inactiveTrackColor: Colors.white.withValues(alpha: 0.22),
                              overlayColor: Colors.white.withValues(alpha: 0.1),
                              trackHeight: hasFocus || _scrubbing ? 4 : 3,
                              thumbShape: RoundSliderThumbShape(
                                enabledThumbRadius: hasFocus || _scrubbing ? 9 : 7,
                              ),
                              overlayShape: const RoundSliderOverlayShape(overlayRadius: 24),
                              padding: const EdgeInsets.symmetric(vertical: 16),
                              trackShape: const RoundedRectSliderTrackShape(),
                            ),
                            child: Slider(
                              value: _shownPositionMs.toDouble().clamp(0, max),
                              max: max,
                              allowedInteraction: SliderInteraction.tapAndSlide,
                              onChangeStart: _beginScrub,
                              onChanged: _updateScrub,
                              onChangeEnd: _endScrub,
                            ),
                          );
                        }
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Text(
                    _formatTime(_durationMs),
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.46),
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                      letterSpacing: 0.4,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 6),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Row(
                children: [
                  _buildFocusableButton(Icons.tune_rounded, _openSettings, size: 18, label: 'Settings'),
                  const Spacer(),
                  _buildFocusableButton(Icons.replay_10_rounded, () => _seek(_positionMs - 10000.0), size: 22),
                  const SizedBox(width: 18),
                  _buildFocusableButton(
                    _isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
                    _togglePlay,
                    focusNode: _playButtonFocusNode,
                    size: 30,
                    prominent: true,
                  ),
                  const SizedBox(width: 18),
                  _buildFocusableButton(Icons.forward_10_rounded, () => _seek(_positionMs + 10000.0), size: 22),
                  const Spacer(),
                  _buildFocusableButton(
                    Icons.subtitles_rounded,
                    _openSyncSettings,
                    size: 18,
                    label: 'Sync',
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildFocusableButton(
    IconData icon,
    VoidCallback onPressed, {
    FocusNode? focusNode,
    double size = 24,
    String? label,
    bool prominent = false,
  }) {
    return Focus(
      focusNode: focusNode,
      onKeyEvent: (node, event) {
        if (event is KeyDownEvent && (event.logicalKey == LogicalKeyboardKey.select || event.logicalKey == LogicalKeyboardKey.enter)) {
          onPressed();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: Builder(
        builder: (context) {
          final hasFocus = Focus.of(context).hasFocus;
          return GestureDetector(
            onTap: onPressed,
            child: AnimatedScale(
              scale: hasFocus ? 1.06 : 1.0,
              duration: const Duration(milliseconds: 160),
              curve: Curves.easeOut,
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 160),
                padding: EdgeInsets.all(prominent ? 14 : 10),
                decoration: BoxDecoration(
                  color: prominent
                      ? Colors.white.withValues(alpha: hasFocus ? 0.2 : 0.12)
                      : (hasFocus ? Colors.white.withValues(alpha: 0.1) : Colors.transparent),
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: hasFocus
                        ? Colors.white
                        : (prominent ? Colors.white.withValues(alpha: 0.28) : Colors.transparent),
                    width: 1,
                  ),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      icon,
                      color: Colors.white.withValues(alpha: hasFocus ? 1 : 0.82),
                      size: size,
                    ),
                    if (label != null && hasFocus)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(
                          label,
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.8),
                            fontSize: 9,
                            fontWeight: FontWeight.w600,
                            letterSpacing: 0.6,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  void _startHideTimer() { 
    _hideTimer?.cancel(); 
    if (!_isPlaying) return;
    _hideTimer = Timer(const Duration(seconds: 5), () { 
      if (mounted && !_showSettings && !_showSyncSettings && _isPlaying && !_scrubbing) {
        setState(() => _showControls = false); 
        _mainUIFocusNode.requestFocus();
      } 
    }); 
  }

  String _formatTime(int ms) {
    if (ms <= 0) return '00:00';
    final d = Duration(milliseconds: ms);
    String two(int n) => n.toString().padLeft(2, '0');
    final hours = d.inHours;
    final minutes = d.inMinutes % 60;
    final seconds = d.inSeconds % 60;
    if (hours > 0) return '$hours:${two(minutes)}:${two(seconds)}';
    return '${two(minutes)}:${two(seconds)}';
  }
}
