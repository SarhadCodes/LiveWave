import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:url_launcher/url_launcher.dart';
import 'dart:ui';
import '../config/app_theme.dart';
import '../models/movie.dart';
import '../models/playback_subtitle.dart';
import '../services/tmdb_service.dart';
import 'media_custom_player_screen.dart';
import 'package:provider/provider.dart';
import '../providers/settings_provider.dart';
import '../providers/favorites_provider.dart';
import '../providers/watch_history_provider.dart';
import '../services/download_service.dart';
import '../l10n/app_localizations.dart';
import '../models/cast_member.dart';
import '../widgets/cast_section.dart';
import '../providers/beenar/beenar_catalogue.dart';
import '../providers/beenar/beenar_playback_resolver.dart';
import '../providers/beenar/beenar_provider.dart';
import '../providers/beenar/models/beenar_content.dart';
import '../providers/kurdfilm/kurdfilm_playback_resolver.dart';
import '../providers/kurdfilm/models/kurdfilm_playback_result.dart';
import 'person_detail_screen.dart';

class MovieDetailScreen extends StatefulWidget {
  final Movie movie;

  const MovieDetailScreen({super.key, required this.movie});

  @override
  State<MovieDetailScreen> createState() => _MovieDetailScreenState();
}

class _MovieDetailScreenState extends State<MovieDetailScreen> {
  final TmdbService _tmdbService = TmdbService();
  final KurdFilmPlaybackResolver _kurdFilmResolver = KurdFilmPlaybackResolver();
  bool _isLoadingTrailer = true;
  bool _isLoadingCast = false;
  bool _isResolvingPlayback = false;
  String? _trailerUrl;
  String? _beenarCountry;
  String? _director;
  List<CastMember> _cast = const [];
  Movie? _enrichedMovie;
  final BeenarCatalogueMapper _beenarCatalogue = BeenarCatalogueMapper();
  final BeenarPlaybackResolver _beenarPlayback = BeenarPlaybackResolver();

  Movie get _movie => _enrichedMovie ?? widget.movie;

  final FocusNode _backButtonFocus = FocusNode(debugLabel: 'backButton');
  final FocusNode _watchNowFocus = FocusNode(debugLabel: 'watchNow');
  final FocusNode _favoriteFocus = FocusNode(debugLabel: 'favorite');
  final FocusNode _trailerFocus = FocusNode(debugLabel: 'trailer');
  final FocusNode _downloadFocus = FocusNode(debugLabel: 'download');

  @override
  void initState() {
    super.initState();
    _preparePresentation();
  }

  Future<void> _preparePresentation() async {
    final current = widget.movie;
    if (current.isBeenar && current.beenarId != null) {
      final enriched = await _beenarCatalogue.enrichMovie(BeenarTitle(
        id: current.beenarId!,
        name: current.title,
        overview: current.overview,
        poster: current.posterPath,
        backdrop: current.backdropPath,
        year: current.year.isEmpty ? null : current.year,
        genres: current.genreLabels,
        country: current.country,
      ));
      if (mounted) setState(() => _enrichedMovie = enriched);
    }
    if (!mounted) return;
    _loadTrailer();
    _loadCast();
    if (_movie.isBeenar && _movie.beenarId != null) {
      _loadBeenarCountry();
    }
  }

  Future<void> _loadBeenarCountry() async {
    final detail = await BeenarProvider().fetchMovieDetail(_movie.beenarId!);
    final country = detail?.country?.trim();
    if (!mounted || country == null || country.isEmpty) return;
    setState(() => _beenarCountry = country);
  }

  Future<void> _loadCast() async {
    if (_movie.isXtream || _movie.id <= 0) return;
    if (mounted) setState(() => _isLoadingCast = true);
    final cast = await _tmdbService.getCast(isMovie: true, id: _movie.id);
    final director = await _tmdbService.getDirector(isMovie: true, id: _movie.id);
    if (mounted) setState(() { _cast = cast; _director = director; _isLoadingCast = false; });
  }

  void _openPerson(CastMember member) {
    if (member.id <= 0) return;
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => PersonDetailScreen(
          personId: member.id,
          name: member.name,
          profilePath: member.profilePath,
        ),
      ),
    );
  }

  Future<void> _loadTrailer() async {
    if (_movie.isXtream) {
      if (mounted) setState(() => _isLoadingTrailer = false);
      return;
    }
    try {
      final videos = await _tmdbService.getMovieVideos(_movie.id);
      if (videos.isNotEmpty && mounted) {
        setState(() {
          _trailerUrl = 'https://www.youtube.com/watch?v=${videos.first['key']}';
          _isLoadingTrailer = false;
        });
      } else if (mounted) {
        setState(() => _isLoadingTrailer = false);
      }
    } catch (e) {
      if (mounted) setState(() => _isLoadingTrailer = false);
    }
  }

  Future<void> _playMovie() async {
    if (_isResolvingPlayback) return;

    final downloadService = Provider.of<DownloadService>(context, listen: false);
    final downloadId = downloadService.generateId(_movie.id, true);
    final download = downloadService.getDownload(downloadId);
    final isDownloaded = download?.status == DownloadStatus.completed;

    String? customUrl = _movie.isXtream
        ? _movie.streamUrl
        : (isDownloaded ? 'file://${download!.localVideoPath}' : null);
    String? customSubtitleUrl = isDownloaded && download!.localSubtitlePath != null
        ? 'file://${download.localSubtitlePath}'
        : null;
    var customSubtitles = const <PlaybackSubtitle>[];
    Map<String, String>? customHeaders;

    BeenarPlaybackSource? beenarSource;
    if (_movie.isBeenar && customUrl == null) {
      final beenarId = _movie.beenarId;
      if (beenarId == null) return;
      setState(() => _isResolvingPlayback = true);
      try {
        final options = await _beenarPlayback.resolveMovie(beenarId);
        if (!mounted) return;
        beenarSource = await _chooseBeenarSource(options);
        if (beenarSource == null) return;
        customUrl = beenarSource.streamUrl;
        customHeaders = beenarSource.headers;
      } catch (_) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(AppLocalizations.of(context).translate('catalog_no_native'))),
          );
        }
        return;
      } finally {
        if (mounted) setState(() => _isResolvingPlayback = false);
      }
    }

    if (_movie.isKurdFilm && customUrl == null) {
      setState(() => _isResolvingPlayback = true);
      try {
        final resolved = await _kurdFilmResolver.resolveMovie(
          kurdFilmId: _movie.kurdFilmId,
          tmdbId: _movie.id > 0 ? _movie.id : null,
        );
        if (resolved.isExpired) {
          throw const KurdFilmPlaybackException(
            KurdFilmPlaybackErrorCode.expired,
            'Stream expired.',
          );
        }
        customUrl = resolved.streamUrl;
        customHeaders = resolved.headers;
        customSubtitles = resolved.subtitles;
        if (customSubtitles.isEmpty) {
          customSubtitleUrl = resolved.subtitleUrl ?? customSubtitleUrl;
        }
      } on KurdFilmPlaybackException catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(e.userMessage)),
          );
        }
        return;
      } catch (_) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Unable to start KurdFilm playback.'),
            ),
          );
        }
        return;
      } finally {
        if (mounted) setState(() => _isResolvingPlayback = false);
      }
    }

    if (!mounted) return;
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => MediaCustomPlayerScreen(
          isMovie: true,
          title: _movie.title,
          releaseYear: int.tryParse(_movie.year),
          posterPath: _movie.posterPath,
          backdropPath: _movie.backdropPath,
          customUrl: customUrl,
          customSubtitleUrl: customSubtitleUrl,
          customSubtitles: customSubtitles,
          kurdFilmId: _movie.kurdFilmId,
          beenarPlaybackRef: beenarSource == null
              ? null
              : 'movie/${_movie.beenarId}/${beenarSource.serverId}',
          customHeaders: customHeaders,
          contentId: _movie.isBeenar ? beenarHistoryId(_movie.beenarId ?? '') : _movie.id,
          tmdbId: _movie.isBeenar
              ? (_movie.id > 0 ? _movie.id : null)
              : (_movie.isXtream ? null : _movie.id),
        ),
      ),
    );
  }

  Future<BeenarPlaybackSource?> _chooseBeenarSource(BeenarPlaybackOptions options) async {
    final l10n = AppLocalizations.of(context);
    if (options.playable.isEmpty) {
      final page = options.externalPages.isEmpty ? null : Uri.tryParse(options.externalPages.first);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(l10n.translate('catalog_no_native')),
          action: page == null
              ? null
              : SnackBarAction(
                  label: l10n.translate('catalog_open_browser'),
                  onPressed: () => launchUrl(page, mode: LaunchMode.externalApplication),
                ),
        ),
      );
      return null;
    }
    if (options.playable.length == 1) return options.playable.first;
    return showModalBottomSheet<BeenarPlaybackSource>(
      context: context,
      backgroundColor: AppTheme.cardColor,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (context) {
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 20, 24, 8),
                child: Text(
                  l10n.translate('catalog_choose_source'),
                  style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w800),
                ),
              ),
              for (final source in options.playable)
                ListTile(
                  title: Text(source.label, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
                  subtitle: Text(source.quality, style: const TextStyle(color: Colors.white54)),
                  onTap: () => Navigator.pop(context, source),
                ),
            ],
          ),
        );
      },
    );
  }

  Future<void> _launchTrailer() async {
    if (_trailerUrl != null) {
      final url = Uri.parse(_trailerUrl!);
      if (await canLaunchUrl(url)) {
        await launchUrl(url, mode: LaunchMode.externalApplication);
      }
    }
  }

  @override
  void dispose() {
    _backButtonFocus.dispose();
    _watchNowFocus.dispose();
    _favoriteFocus.dispose();
    _trailerFocus.dispose();
    _downloadFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final settings = Provider.of<SettingsProvider>(context);
    final isTV = settings.layoutMode == 'tv';
    final l10n = AppLocalizations.of(context);

    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        children: [
          // 1. Immersive Backdrop
          Positioned.fill(
            child: Stack(
              children: [
                if (TmdbService.getBackdropUrl(_movie.backdropPath).isNotEmpty)
                  CachedNetworkImage(
                    imageUrl: TmdbService.getBackdropUrl(_movie.backdropPath),
                    fit: BoxFit.cover,
                    width: double.infinity,
                    height: double.infinity,
                  )
                else
                  Container(color: AppTheme.surfaceColor),
                Container(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Colors.black.withOpacity(0.3),
                        Colors.black.withOpacity(0.8),
                        Colors.black,
                      ],
                      stops: const [0.0, 0.4, 0.9],
                    ),
                  ),
                ),
              ],
            ),
          ),

          // 2. Content
          SafeArea(
            child: CustomScrollView(
              physics: const BouncingScrollPhysics(),
              slivers: [
                SliverAppBar(
                  backgroundColor: Colors.transparent,
                  elevation: 0,
                  pinned: false,
                  leadingWidth: 70,
                  leading: Padding(
                    padding: const EdgeInsets.only(left: 16, top: 8),
                    child: _buildFocusableIconButton(
                      focusNode: _backButtonFocus,
                      icon: Icons.arrow_back_ios_new_rounded,
                      onPressed: () => Navigator.pop(context),
                    ),
                  ),
                ),
                SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.symmetric(
                      horizontal: isTV ? 60.0 : 24.0,
                      vertical: 20.0,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _buildMainInfo(l10n, isTV),
                        const SizedBox(height: 40),
                        _buildGenresSection(),
                        if (_movie.overview.trim().isNotEmpty) ...[
                          const SizedBox(height: 24),
                          Text(
                            _movie.overview,
                            style: const TextStyle(color: Colors.white70, fontSize: 16, height: 1.5),
                          ),
                        ],
                        const SizedBox(height: 32),
                        CastSection(
                          cast: _cast,
                          isLoading: _isLoadingCast,
                          isTV: isTV,
                          onPersonTap: _openPerson,
                        ),
                        const SizedBox(height: 100),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMainInfo(AppLocalizations l10n, bool isTV) {
    final premium = context.watch<SettingsProvider>().layoutMode == 'mobile';
    if (isTV) {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _movie.title.toUpperCase(),
                  style: const TextStyle(fontSize: 64, fontWeight: FontWeight.w900, color: Colors.white, letterSpacing: -1, height: 1.1),
                ),
                const SizedBox(height: 16),
                _buildMetadataRow(),
                const SizedBox(height: 40),
                _buildActionButtons(l10n),
              ],
            ),
          ),
        ],
      );
    }

    // Mobile Layout: Vertical Stack
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Center(
          child: Hero(
            tag: 'poster_${_movie.id}',
            child: Container(
              width: premium ? 210 : 180,
              height: premium ? 315 : 270,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(premium ? 28 : 20),
                boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.5), blurRadius: 30, offset: const Offset(0, 15))],
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(premium ? 28 : 20),
                child: TmdbService.getPosterUrl(_movie.posterPath).isNotEmpty
                    ? CachedNetworkImage(
                        imageUrl: TmdbService.getPosterUrl(_movie.posterPath),
                        fit: BoxFit.cover,
                      )
                    : Container(color: AppTheme.surfaceColor),
              ),
            ),
          ),
        ),
        const SizedBox(height: 32),
        Text(
          premium ? _movie.title : _movie.title.toUpperCase(),
          textAlign: TextAlign.start,
          style: TextStyle(
            fontSize: premium ? 36 : 32,
            fontWeight: premium ? FontWeight.w500 : FontWeight.w900,
            color: Colors.white,
            letterSpacing: premium ? 0 : -0.5,
            height: 1.1,
          ),
        ),
        const SizedBox(height: 16),
        _buildMetadataRow(),
        const SizedBox(height: 40),
        _buildActionButtons(l10n),
      ],
    );
  }

  Widget _buildMetadataRow() {
    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 12,
      runSpacing: 8,
      children: [
        _buildMetaTag(_movie.year),
        _buildMetaTag('MOVIE'),
        if (_movie.runtimeMinutes > 0) _buildMetaTag('${_movie.runtimeMinutes}m'),
        if ((_beenarCountry ?? _movie.country)?.trim().isNotEmpty == true)
          _buildMetaTag((_beenarCountry ?? _movie.country)!),
        if (_director != null && _director!.isNotEmpty) _buildMetaTag(_director!),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.star_rounded, color: AppTheme.primaryColor, size: 22),
            const SizedBox(width: 4),
            Text(
              _movie.voteCount > 0
                  ? '${_movie.ratingFormatted} (${_movie.voteCount})'
                  : _movie.ratingFormatted,
              style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 16),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildActionButtons(AppLocalizations l10n) {
    return Consumer2<DownloadService, WatchHistoryProvider>(
      builder: (context, downloadService, history, child) {
        final downloadId = downloadService.generateId(_movie.id, true);
        final download = downloadService.getDownload(downloadId);
        final historyId = _movie.isBeenar ? beenarHistoryId(_movie.beenarId ?? '') : _movie.id;
        final canResume = history.resumePositionMs(
              contentId: historyId,
              isMovie: true,
            ) !=
            null;
        
        return Wrap(
          spacing: 16,
          runSpacing: 16,
          children: [
            SizedBox(
              width: double.infinity,
              child: _buildPremiumAction(
                label: l10n.translate(canResume ? 'resume' : 'watch_now'),
                icon: Icons.play_arrow_rounded,
                focusNode: _watchNowFocus,
                onPressed: _playMovie,
                primary: true,
              ),
            ),
            _buildPremiumAction(
              label: l10n.translate('watch_trailer'),
              icon: Icons.movie_filter_rounded,
              focusNode: _trailerFocus,
              onPressed: _launchTrailer,
              primary: false,
            ),
            _buildDownloadAction(downloadService, download),
            _buildFavoriteAction(),
          ],
        );
      },
    );
  }

  Widget _buildDownloadAction(DownloadService service, DownloadItem? download) {
    final isDownloading = download?.status == DownloadStatus.downloading;
    final isDownloaded = download?.status == DownloadStatus.completed;
    
    return Focus(
      focusNode: _downloadFocus,
      onKeyEvent: (node, event) {
        if (event is KeyDownEvent && (event.logicalKey == LogicalKeyboardKey.enter || event.logicalKey == LogicalKeyboardKey.select)) {
          if (!isDownloading && !isDownloaded) {
            service.startDownload(
              tmdbId: _movie.id,
              isMovie: true,
              title: _movie.title,
              releaseYear: int.tryParse(_movie.year),
              posterPath: _movie.posterPath,
            );
          }
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: Builder(builder: (context) {
        final isFocused = Focus.of(context).hasFocus;
        
        Widget icon;
        if (isDownloading) {
          icon = SizedBox(
            width: 24, height: 24,
            child: CircularProgressIndicator(
              value: download!.progress > 0 ? download.progress : null,
              color: isFocused ? Colors.black : Colors.white,
              strokeWidth: 3,
            ),
          );
        } else if (isDownloaded) {
          icon = Icon(Icons.download_done_rounded, color: isFocused ? Colors.black : Colors.greenAccent, size: 28);
        } else {
          icon = Icon(Icons.download_rounded, color: isFocused ? Colors.black : Colors.white, size: 28);
        }

        return GestureDetector(
          onTap: () {
            if (!isDownloading && !isDownloaded) {
              service.startDownload(
                tmdbId: _movie.id,
                isMovie: true,
                title: _movie.title,
                releaseYear: int.tryParse(_movie.year),
                posterPath: _movie.posterPath,
              );
            }
          },
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: isFocused ? Colors.white : Colors.black.withOpacity(0.4),
              shape: BoxShape.circle,
              border: Border.all(color: isFocused ? Colors.white : Colors.white24, width: 2),
              boxShadow: isFocused ? [BoxShadow(color: AppTheme.primaryColor.withOpacity(0.5), blurRadius: 15)] : [],
            ),
            child: icon,
          ),
        );
      }),
    );
  }

  Widget _buildMetaTag(String text) {
    final premium = context.watch<SettingsProvider>().layoutMode == 'mobile';
    return Container(
      padding: EdgeInsets.symmetric(horizontal: premium ? 14 : 12, vertical: premium ? 8 : 6),
      decoration: BoxDecoration(
        color: premium ? Colors.transparent : Colors.white.withOpacity(0.12),
        borderRadius: BorderRadius.circular(premium ? 20 : 8),
        border: Border.all(color: premium ? Colors.white38 : Colors.white24),
      ),
      child: Text(
        text,
        style: TextStyle(color: Colors.white, fontSize: premium ? 12 : 13, fontWeight: premium ? FontWeight.w500 : FontWeight.w800),
      ),
    );
  }

  Widget _buildPremiumAction({
    required String label,
    required IconData icon,
    required FocusNode focusNode,
    required VoidCallback onPressed,
    bool primary = false,
  }) {
    return Focus(
      focusNode: focusNode,
      onKeyEvent: (node, event) {
        if (event is KeyDownEvent && (event.logicalKey == LogicalKeyboardKey.enter || event.logicalKey == LogicalKeyboardKey.select)) {
          onPressed();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: Builder(builder: (context) {
        final isFocused = Focus.of(context).hasFocus;
        final premium = context.watch<SettingsProvider>().layoutMode == 'mobile';
        return AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          transform: isFocused ? (Matrix4.identity()..scale(1.08)) : Matrix4.identity(),
          child: ElevatedButton.icon(
            onPressed: onPressed,
            icon: Icon(icon, size: 28),
            label: Text(
              premium ? label : label.toUpperCase(),
              style: TextStyle(fontWeight: premium ? FontWeight.w600 : FontWeight.w900, letterSpacing: premium ? 0.2 : 1),
            ),
            style: ElevatedButton.styleFrom(
              backgroundColor: primary 
                  ? (isFocused ? Colors.white : AppTheme.primaryColor)
                  : (isFocused ? Colors.white24 : Colors.transparent),
              foregroundColor: primary 
                  ? (isFocused ? Colors.black : Colors.black)
                  : Colors.white,
              padding: EdgeInsets.symmetric(horizontal: 32, vertical: premium ? 18 : 20),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(premium ? 28 : 16),
                side: isFocused ? const BorderSide(color: Colors.white, width: 3) : (primary ? BorderSide.none : const BorderSide(color: Colors.white24)),
              ),
              elevation: isFocused ? 25 : 0,
              shadowColor: AppTheme.primaryColor.withOpacity(0.6),
            ),
          ),
        );
      }),
    );
  }

  Widget _buildFavoriteAction() {
    return Focus(
      focusNode: _favoriteFocus,
      child: Consumer<FavoritesProvider>(
        builder: (context, favorites, _) {
          final isFavorite = favorites.isMovieFavorite(_movie.id);
          final isFocused = _favoriteFocus.hasFocus;
          return AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            transform: isFocused ? (Matrix4.identity()..scale(1.15)) : Matrix4.identity(),
            decoration: BoxDecoration(
              color: isFavorite ? Colors.red.withOpacity(0.3) : Colors.white10,
              shape: BoxShape.circle,
              border: Border.all(color: isFocused ? Colors.white : Colors.white24, width: 2),
              boxShadow: isFocused ? [BoxShadow(color: Colors.white24, blurRadius: 15)] : [],
            ),
            child: IconButton(
              icon: Icon(isFavorite ? Icons.favorite : Icons.favorite_border, color: isFavorite ? Colors.red : Colors.white, size: 28),
              onPressed: () => favorites.toggleMovieFavorite(_movie),
            ),
          );
        },
      ),
    );
  }

  Widget _buildGenresSection() {
    return Wrap(
      spacing: 12,
      runSpacing: 12,
      children: (_movie.genreLabels.isNotEmpty ? _movie.genreLabels : _movie.genreNames).map((g) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(30),
          border: Border.all(color: Colors.white10),
          color: Colors.white.withOpacity(0.05),
        ),
        child: Text(g, style: const TextStyle(color: Colors.white60, fontSize: 14)),
      )).toList(),
    );
  }

  Widget _buildFocusableIconButton({
    required FocusNode focusNode,
    required IconData icon,
    required VoidCallback onPressed,
  }) {
    return Focus(
      focusNode: focusNode,
      onKeyEvent: (node, event) {
        if (event is KeyDownEvent && (event.logicalKey == LogicalKeyboardKey.enter || event.logicalKey == LogicalKeyboardKey.select)) {
          onPressed();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: Builder(builder: (context) {
        final isFocused = Focus.of(context).hasFocus;
        return GestureDetector(
          onTap: onPressed,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: isFocused ? Colors.white : Colors.black.withOpacity(0.4),
              shape: BoxShape.circle,
              border: Border.all(color: isFocused ? Colors.white : Colors.white24, width: 2),
              boxShadow: isFocused ? [BoxShadow(color: AppTheme.primaryColor.withOpacity(0.5), blurRadius: 15)] : [],
            ),
            child: Icon(
              icon,
              color: isFocused ? Colors.black : Colors.white,
              size: 22,
            ),
          ),
        );
      }),
    );
  }
}
