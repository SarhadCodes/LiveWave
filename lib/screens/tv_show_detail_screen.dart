import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:url_launcher/url_launcher.dart';
import 'dart:ui';
import '../config/app_theme.dart';
import '../models/tv_show.dart';
import '../models/playback_subtitle.dart';
import '../providers/beenar/beenar_catalogue.dart';
import '../providers/beenar/beenar_playback_resolver.dart';
import '../providers/beenar/beenar_provider.dart';
import '../providers/beenar/models/beenar_content.dart';
import '../providers/kurdfilm/kurdfilm_provider.dart';
import '../services/tmdb_service.dart';
import '../services/xtream_service.dart';
import 'media_custom_player_screen.dart';
import 'package:provider/provider.dart';
import '../providers/settings_provider.dart';
import '../providers/favorites_provider.dart';
import '../providers/watch_history_provider.dart';
import '../services/download_service.dart';
import '../l10n/app_localizations.dart';
import '../models/cast_member.dart';
import '../widgets/cast_section.dart';
import '../providers/kurdfilm/kurdfilm_playback_resolver.dart';
import '../providers/kurdfilm/models/kurdfilm_playback_result.dart';
import 'person_detail_screen.dart';

class TvShowDetailScreen extends StatefulWidget {
  final TvShow tvShow;

  const TvShowDetailScreen({super.key, required this.tvShow});

  @override
  State<TvShowDetailScreen> createState() => _TvShowDetailScreenState();
}

class _TvShowDetailScreenState extends State<TvShowDetailScreen> {
  final TmdbService _tmdbService = TmdbService();
  final XtreamService _xtreamService = XtreamService();
  final KurdFilmPlaybackResolver _kurdFilmResolver = KurdFilmPlaybackResolver();
  bool _isLoadingTrailer = true;
  bool _isLoadingDetails = true;
  bool _isLoadingEpisodes = false;
  bool _isResolvingPlayback = false;
  String? _trailerUrl;
  
  int _selectedSeason = 1;
  List<dynamic> _seasonsData = [];
  List<dynamic> _episodesData = [];
  Map<int, Map<int, XtreamEpisodeInfo>> _xtreamEpisodes = {};
  List<CastMember> _cast = const [];
  bool _isLoadingCast = false;
  TvShow? _enrichedShow;
  String? _director;
  final BeenarCatalogueMapper _beenarCatalogue = BeenarCatalogueMapper();
  final BeenarPlaybackResolver _beenarPlayback = BeenarPlaybackResolver();

  TvShow get _show => _enrichedShow ?? widget.tvShow;
  String? _loadError;
  String? _beenarCountry;

  final FocusNode _backButtonFocus = FocusNode(debugLabel: 'backButton');
  final FocusNode _trailerFocus = FocusNode(debugLabel: 'trailer');
  final FocusNode _favoriteFocus = FocusNode(debugLabel: 'favorite');
  final FocusNode _watchNowFocus = FocusNode(debugLabel: 'watchNow');
  final ScrollController _scrollController = ScrollController();

  @override
  void initState() {
    super.initState();
    _loadDetails();
  }

  Future<void> _loadDetails() async {
    if (_show.isXtream && _show.xtreamSeriesId != null) {
      await _loadXtreamDetails();
      return;
    }

    if (_show.isBeenar && _show.beenarId != null) {
      await _loadBeenarDetails();
      return;
    }

    if (_show.isKurdFilm && _show.kurdFilmId != null) {
      await _loadKurdFilmDetails();
      return;
    }

    try {
      final details = await _tmdbService.getTvShowDetails(_show.id);
      if (details.isNotEmpty) {
        final seasons = details['seasons'] as List<dynamic>? ?? [];
        List<dynamic> validSeasons = seasons.where((s) => (s['season_number'] ?? 0) > 0).toList();
        if (validSeasons.isEmpty) validSeasons = seasons;

        if (mounted) {
          setState(() {
            _seasonsData = validSeasons;
            if (validSeasons.isNotEmpty) {
               _selectedSeason = validSeasons.first['season_number'] ?? 1;
            }
            _isLoadingDetails = false;
          });
          _loadSeasonEpisodes(_selectedSeason);
          _loadCast();
        }
      } else if (mounted) {
        setState(() {
          _isLoadingDetails = false;
          _isLoadingTrailer = false;
        });
        _loadCast();
      }
      
      final videos = await _tmdbService.getTvShowVideos(_show.id);
      if (videos.isNotEmpty && mounted) {
        setState(() {
          _trailerUrl = 'https://www.youtube.com/watch?v=${videos.first['key']}';
          _isLoadingTrailer = false;
        });
      } else if (mounted) {
        setState(() => _isLoadingTrailer = false);
      }
    } catch (e) {
      if (mounted) setState(() { _isLoadingDetails = false; _isLoadingTrailer = false; });
    }
  }

  Map<int, List<Map<String, dynamic>>> _kurdFilmEpisodes = {};
  Map<int, List<Map<String, dynamic>>> _beenarEpisodes = {};

  Future<void> _loadBeenarDetails() async {
    try {
      final detail = await BeenarProvider().fetchTvShowDetail(_show.beenarId!);
      final seasonRows = <Map<String, dynamic>>[];
      final episodes = <int, List<Map<String, dynamic>>>{};
      for (final season in detail?.seasons ?? const []) {
        if (season.number <= 0) continue;
        seasonRows.add({'season_number': season.number, 'name': 'Season ${season.number}'});
        episodes[season.number] = [
          for (final episode in season.episodes)
            {
              'episode_number': episode.number,
              'name': episode.name,
              'still_path': season.poster,
            },
        ];
      }
      TvShow? enriched;
      if (detail != null) {
        enriched = await _beenarCatalogue.enrichShow(BeenarTitle(
          id: detail.id,
          name: widget.tvShow.name,
          overview: detail.overview ?? widget.tvShow.overview,
          poster: detail.poster ?? widget.tvShow.posterPath,
          backdrop: detail.backdrop ?? widget.tvShow.backdropPath,
          year: detail.year ?? (widget.tvShow.year.isEmpty ? null : widget.tvShow.year),
          isSeries: true,
          genres: detail.genres.isNotEmpty ? detail.genres : widget.tvShow.genreLabels,
          country: detail.country ?? widget.tvShow.country,
          seasons: detail.seasons,
        ));
      }
      if (!mounted) return;
      setState(() {
        if (enriched != null) _enrichedShow = enriched;
        _beenarCountry = detail?.country;
        _beenarEpisodes = episodes;
        _seasonsData = seasonRows;
        _loadError = seasonRows.isEmpty ? 'No episodes found for this series' : null;
        _selectedSeason = seasonRows.isEmpty ? 1 : seasonRows.first['season_number'] as int;
        _episodesData = episodes[_selectedSeason] ?? [];
        _isLoadingDetails = false;
        _isLoadingEpisodes = false;
        _isLoadingTrailer = _show.id <= 0;
      });
      if (_show.id > 0) {
        _loadCast();
        final videos = await _tmdbService.getTvShowVideos(_show.id);
        if (videos.isNotEmpty && mounted) {
          setState(() {
            _trailerUrl = 'https://www.youtube.com/watch?v=${videos.first['key']}';
            _isLoadingTrailer = false;
          });
        } else if (mounted) {
          setState(() => _isLoadingTrailer = false);
        }
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _loadError = 'Unable to load episodes';
          _isLoadingDetails = false;
          _isLoadingTrailer = false;
        });
      }
    }
  }

  Future<void> _loadKurdFilmDetails() async {
    try {
      final detail = await KurdFilmProvider().fetchTvShowDetail(_show.kurdFilmId!);
      final seasons = detail?['seasons'];
      final seasonRows = <Map<String, dynamic>>[];
      final episodes = <int, List<Map<String, dynamic>>>{};
      if (seasons is List) {
        for (final raw in seasons) {
          if (raw is! Map) continue;
          final number = (raw['number'] as num?)?.toInt();
          if (number == null || number <= 0) continue;
          seasonRows.add({'season_number': number, 'name': 'Season $number'});
          final rows = <Map<String, dynamic>>[];
          final rawEpisodes = raw['episodes'];
          if (rawEpisodes is List) {
            for (final ep in rawEpisodes) {
              if (ep is! Map) continue;
              final epNumber = (ep['number'] as num?)?.toInt();
              if (epNumber == null || epNumber <= 0) continue;
              final label = (ep['label'] ?? ep['title'] ?? ep['name'] ?? 'Episode $epNumber').toString();
              rows.add({
                'episode_number': epNumber,
                'name': label,
                'still_path': ep['image'] ?? ep['cover'],
              });
            }
          }
          rows.sort((a, b) => (a['episode_number'] as int).compareTo(b['episode_number'] as int));
          episodes[number] = rows;
        }
      }
      seasonRows.sort((a, b) => (a['season_number'] as int).compareTo(b['season_number'] as int));
      if (!mounted) return;
      setState(() {
        _kurdFilmEpisodes = episodes;
        _seasonsData = seasonRows;
        _loadError = seasonRows.isEmpty ? 'No episodes found for this series' : null;
        _selectedSeason = seasonRows.isEmpty ? 1 : seasonRows.first['season_number'] as int;
        _episodesData = episodes[_selectedSeason] ?? [];
        _isLoadingDetails = false;
        _isLoadingEpisodes = false;
        _isLoadingTrailer = _show.id <= 0;
      });
      if (_show.id > 0) {
        _loadCast();
        final videos = await _tmdbService.getTvShowVideos(_show.id);
        if (videos.isNotEmpty && mounted) {
          setState(() {
            _trailerUrl = 'https://www.youtube.com/watch?v=${videos.first['key']}';
            _isLoadingTrailer = false;
          });
        } else if (mounted) {
          setState(() => _isLoadingTrailer = false);
        }
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _loadError = 'Unable to load KurdFilm episodes';
          _isLoadingDetails = false;
          _isLoadingTrailer = false;
        });
      }
    }
  }

  Future<void> _loadCast() async {
    if (_show.isXtream || _show.id <= 0) return;
    if (mounted) setState(() => _isLoadingCast = true);
    final cast = await _tmdbService.getCast(isMovie: false, id: _show.id);
    final director = await _tmdbService.getDirector(isMovie: false, id: _show.id);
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

  Future<void> _loadXtreamDetails() async {
    try {
      final episodes = await _xtreamService.getSeriesEpisodes(_show.xtreamSeriesId!);
      if (!mounted) return;

      final seasons = episodes.keys.toList()..sort();
      _xtreamEpisodes = episodes;

      setState(() {
        _loadError = seasons.isEmpty ? 'No episodes found for this series' : null;
        _seasonsData = seasons
            .map((s) => {'season_number': s, 'name': 'Season $s'})
            .toList();
        _selectedSeason = seasons.isNotEmpty ? seasons.first : 1;
        _isLoadingDetails = false;
        _isLoadingTrailer = false;
      });

      if (seasons.isNotEmpty) {
        _loadXtreamSeasonEpisodes(_selectedSeason);
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _loadError = e.toString().replaceFirst('Exception: ', '');
          _isLoadingDetails = false;
          _isLoadingTrailer = false;
        });
      }
    }
  }

  void _loadXtreamSeasonEpisodes(int seasonNumber) {
    final seasonEpisodes = _xtreamEpisodes[seasonNumber] ?? {};
    final episodeNumbers = seasonEpisodes.keys.toList()..sort();

    setState(() {
      _selectedSeason = seasonNumber;
      _isLoadingEpisodes = false;
      _episodesData = episodeNumbers
          .map((num) => {
                'episode_number': num,
                'name': seasonEpisodes[num]?.title ?? 'Episode $num',
              })
          .toList();
    });
  }

  Future<void> _loadSeasonEpisodes(int seasonNumber) async {
    if (_show.isXtream) {
      setState(() => _isLoadingEpisodes = true);
      _loadXtreamSeasonEpisodes(seasonNumber);
      return;
    }

    if (_show.isBeenar) {
      setState(() {
        _selectedSeason = seasonNumber;
        _isLoadingEpisodes = false;
        _episodesData = _beenarEpisodes[seasonNumber] ?? [];
      });
      return;
    }

    if (_show.isKurdFilm) {
      setState(() {
        _selectedSeason = seasonNumber;
        _isLoadingEpisodes = false;
        _episodesData = _kurdFilmEpisodes[seasonNumber] ?? [];
      });
      return;
    }

    if (!mounted) return;
    setState(() { _isLoadingEpisodes = true; _selectedSeason = seasonNumber; });
    try {
      final seasonDetails = await _tmdbService.getTvSeasonDetails(_show.id, seasonNumber);
      if (mounted) {
        setState(() {
          _episodesData = seasonDetails['episodes'] as List<dynamic>? ?? [];
          _isLoadingEpisodes = false;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _isLoadingEpisodes = false);
    }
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

  Future<void> _playEpisode(int season, int episode, String epTitle) async {
    if (_isResolvingPlayback) return;

    final downloadService = Provider.of<DownloadService>(context, listen: false);
    final downloadId = downloadService.generateId(_show.id, false, season: season, episode: episode);
    final download = downloadService.getDownload(downloadId);
    final isDownloaded = download?.status == DownloadStatus.completed;
    final xtreamUrl = _xtreamEpisodes[season]?[episode]?.url;

    String? customUrl =
        xtreamUrl ?? (isDownloaded ? 'file://${download!.localVideoPath}' : null);
    String? customSubtitleUrl = isDownloaded && download!.localSubtitlePath != null
        ? 'file://${download.localSubtitlePath}'
        : null;
    var customSubtitles = const <PlaybackSubtitle>[];
    Map<String, String>? customHeaders;

    BeenarPlaybackSource? beenarSource;
    if (_show.isBeenar && customUrl == null) {
      final beenarId = _show.beenarId;
      if (beenarId == null) return;
      setState(() => _isResolvingPlayback = true);
      try {
        final options = await _beenarPlayback.resolveEpisode(beenarId, season: season, episode: episode);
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

    if (_show.isKurdFilm && customUrl == null) {
      setState(() => _isResolvingPlayback = true);
      try {
        final resolved = await _kurdFilmResolver.resolveEpisode(
          kurdFilmId: _show.kurdFilmId,
          tmdbId: _show.id > 0 ? _show.id : null,
          season: season,
          episode: episode,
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
          contentId: _show.isBeenar ? beenarHistoryId(_show.beenarId ?? '') : _show.id,
          tmdbId: _show.isBeenar ? (_show.id > 0 ? _show.id : null) : (_show.isXtream ? null : _show.id),
          isMovie: false,
          season: season,
          episode: episode,
          title: '${_show.name} - $epTitle',
          seriesTitle: _show.name,
          releaseYear: int.tryParse(_show.year),
          posterPath: _show.posterPath,
          backdropPath: _show.backdropPath,
          xtreamSeriesId: _show.xtreamSeriesId,
          customUrl: customUrl,
          customSubtitleUrl: customSubtitleUrl,
          customSubtitles: customSubtitles,
          kurdFilmId: _show.kurdFilmId,
          beenarPlaybackRef: beenarSource == null
              ? null
              : 'tv/${_show.beenarId}/$season/$episode/${beenarSource.serverId}',
          customHeaders: customHeaders,
        ),
      ),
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
    _trailerFocus.dispose();
    _favoriteFocus.dispose();
    _watchNowFocus.dispose();
    _scrollController.dispose();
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
        clipBehavior: Clip.hardEdge,
        children: [
          // 1. Immersive Backdrop with gradient
          _buildBackdrop(),

          // 2. Main Content
          SafeArea(
            top: false,
            child: CustomScrollView(
              controller: _scrollController,
              physics: const BouncingScrollPhysics(),
              slivers: [
                _buildSliverAppBar(l10n, isTV),
                SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.symmetric(
                      horizontal: isTV ? 60.0 : 20.0,
                      vertical: 20.0,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _buildMainInfo(l10n, isTV),
                        const SizedBox(height: 32),
                        CastSection(
                          cast: _cast,
                          isLoading: _isLoadingCast,
                          isTV: isTV,
                          onPersonTap: _openPerson,
                        ),
                        if (_cast.isNotEmpty || _isLoadingCast) const SizedBox(height: 32),
                        _buildSeasonSection(l10n, isTV),
                        const SizedBox(height: 30),
                        _buildEpisodesSection(l10n, isTV),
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

  Widget _buildBackdrop() {
    final String url = TmdbService.getBackdropUrl(_show.backdropPath);
    return Positioned.fill(
      child: Stack(
        children: [
          if (url.isNotEmpty)
            CachedNetworkImage(
              imageUrl: url,
              fit: BoxFit.cover,
              width: double.infinity,
              height: double.infinity,
            )
          else
            Container(color: AppTheme.surfaceColor),
          // Deep cinematic gradient
          Container(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Colors.black.withOpacity(0.1),
                  Colors.black.withOpacity(0.7),
                  Colors.black,
                ],
                stops: const [0.0, 0.4, 0.8],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSliverAppBar(AppLocalizations l10n, bool isTV) {
    return SliverAppBar(
      backgroundColor: Colors.transparent,
      elevation: 0,
      pinned: false,
      leadingWidth: 70,
      expandedHeight: 0,
      leading: Padding(
        padding: const EdgeInsets.only(left: 16, top: 8),
        child: _buildFocusableIconButton(
          focusNode: _backButtonFocus,
          icon: Icons.arrow_back_ios_new_rounded,
          onPressed: () => Navigator.pop(context),
        ),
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
                  _show.name.toUpperCase(),
                  style: const TextStyle(fontSize: 54, fontWeight: FontWeight.w900, color: Colors.white, letterSpacing: -1, height: 1.1),
                ),
                const SizedBox(height: 16),
                _buildMetadataRow(),
                if (_show.overview.trim().isNotEmpty) ...[
                  const SizedBox(height: 20),
                  Text(
                    _show.overview,
                    style: const TextStyle(color: Colors.white70, fontSize: 18, height: 1.45),
                  ),
                ],
                if (_showGenres.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  _buildGenreChips(),
                ],
                const SizedBox(height: 24),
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
            tag: 'poster_${_show.id}',
            child: Container(
              width: premium ? 210 : 180,
              height: premium ? 315 : 270,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(premium ? 28 : 20),
                boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.5), blurRadius: 30, offset: const Offset(0, 15))],
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(premium ? 28 : 20),
                child: TmdbService.getPosterUrl(_show.posterPath).isNotEmpty
                    ? CachedNetworkImage(
                        imageUrl: TmdbService.getPosterUrl(_show.posterPath),
                        fit: BoxFit.cover,
                      )
                    : Container(color: AppTheme.surfaceColor),
              ),
            ),
          ),
        ),
        const SizedBox(height: 32),
        Text(
          premium ? _show.name : _show.name.toUpperCase(),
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
        if (_show.overview.trim().isNotEmpty) ...[
          const SizedBox(height: 20),
          Text(
            _show.overview,
            style: const TextStyle(color: Colors.white70, fontSize: 16, height: 1.5),
          ),
        ],
        if (_showGenres.isNotEmpty) ...[
          const SizedBox(height: 16),
          _buildGenreChips(),
        ],
        const SizedBox(height: 32),
        _buildActionButtons(l10n),
      ],
    );
  }

  List<String> get _showGenres => _show.genreLabels.isNotEmpty ? _show.genreLabels : _show.genreNames;

  Widget _buildGenreChips() {
    return Wrap(
      spacing: 12,
      runSpacing: 12,
      children: _showGenres.map((genre) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(30),
          border: Border.all(color: Colors.white10),
          color: Colors.white.withOpacity(0.05),
        ),
        child: Text(genre, style: const TextStyle(color: Colors.white60, fontSize: 14)),
      )).toList(),
    );
  }

  Widget _buildMetadataRow() {
    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 12,
      runSpacing: 8,
      children: [
        _buildMetaTag(_show.year),
        _buildMetaTag('TV SERIES'),
        if (_show.runtimeMinutes > 0) _buildMetaTag('${_show.runtimeMinutes}m'),
        if ((_beenarCountry ?? _show.country)?.trim().isNotEmpty == true)
          _buildMetaTag((_beenarCountry ?? _show.country)!),
        if (_director != null && _director!.isNotEmpty) _buildMetaTag(_director!),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.star_rounded, color: AppTheme.primaryColor, size: 20),
            const SizedBox(width: 4),
            Text(
              _show.voteCount > 0 ? '${_show.ratingFormatted} (${_show.voteCount})' : _show.ratingFormatted,
              style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildActionButtons(AppLocalizations l10n) {
    return Consumer<WatchHistoryProvider>(
      builder: (context, history, _) {
        final historyId = _show.isBeenar ? beenarHistoryId(_show.beenarId ?? '') : _show.id;
        final saved = history.itemFor(historyId, isMovie: false);
        final canResume = saved != null;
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
            onPressed: () {
              if (saved != null) {
                final season = saved.season ?? _selectedSeason;
                final episode = saved.episode ?? 1;
                _playEpisode(season, episode, saved.episodeTitle ?? 'S$season:E$episode');
                return;
              }
              if (_episodesData.isNotEmpty) {
                final ep = _episodesData.first;
                _playEpisode(_selectedSeason, ep['episode_number'] ?? 1, 'S$_selectedSeason:E${ep['episode_number']}');
              }
            },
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
        _buildFavoriteAction(),
      ],
        );
      },
    );
  }

  Widget _buildMetaTag(String text) {
    final premium = context.watch<SettingsProvider>().layoutMode == 'mobile';
    return Container(
      padding: EdgeInsets.symmetric(horizontal: premium ? 14 : 10, vertical: premium ? 8 : 4),
      decoration: BoxDecoration(
        color: premium ? Colors.transparent : Colors.white.withOpacity(0.1),
        borderRadius: BorderRadius.circular(premium ? 20 : 6),
        border: Border.all(color: premium ? Colors.white38 : Colors.white24),
      ),
      child: Text(
        text,
        style: TextStyle(color: Colors.white70, fontSize: 12, fontWeight: premium ? FontWeight.w500 : FontWeight.bold),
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
          transform: isFocused ? (Matrix4.identity()..scale(1.05)) : Matrix4.identity(),
          child: ElevatedButton.icon(
            onPressed: onPressed,
            icon: Icon(icon, size: 24),
            label: Text(
              premium ? label : label.toUpperCase(),
              style: TextStyle(
                fontWeight: premium ? FontWeight.w600 : FontWeight.bold,
                letterSpacing: 0.5,
              ),
            ),
            style: ElevatedButton.styleFrom(
              backgroundColor: primary 
                  ? (isFocused ? Colors.white : AppTheme.primaryColor)
                  : (isFocused ? Colors.white24 : Colors.transparent),
              foregroundColor: primary 
                  ? (isFocused ? Colors.black : Colors.black)
                  : Colors.white,
              padding: EdgeInsets.symmetric(horizontal: 24, vertical: premium ? 18 : 16),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(premium ? 28 : 12),
                side: !primary || isFocused ? const BorderSide(color: Colors.white, width: 2) : BorderSide.none,
              ),
              elevation: isFocused ? 20 : 0,
              shadowColor: AppTheme.primaryColor.withOpacity(0.5),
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
          final isFavorite = favorites.isTvShowFavorite(_show.id);
          final isFocused = _favoriteFocus.hasFocus;
          return AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            transform: isFocused ? (Matrix4.identity()..scale(1.1)) : Matrix4.identity(),
            decoration: BoxDecoration(
              color: isFavorite ? Colors.red.withOpacity(0.2) : Colors.white10,
              shape: BoxShape.circle,
              border: Border.all(color: isFocused ? Colors.white : Colors.white24, width: 2),
            ),
            child: IconButton(
              icon: Icon(isFavorite ? Icons.favorite : Icons.favorite_border, color: isFavorite ? Colors.red : Colors.white),
              onPressed: () => favorites.toggleTvShowFavorite(_show),
            ),
          );
        },
      ),
    );
  }

  Widget _buildSeasonSection(AppLocalizations l10n, bool isTV) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          isTV ? l10n.translate('seasons').toUpperCase() : l10n.translate('seasons'),
          style: TextStyle(
            color: Colors.white54,
            fontSize: isTV ? 14 : 18,
            fontWeight: isTV ? FontWeight.w900 : FontWeight.w500,
            letterSpacing: isTV ? 2 : 0.3,
          ),
        ),
        const SizedBox(height: 16),
        SizedBox(
          height: 50,
          child: ListView.builder(
            scrollDirection: Axis.horizontal,
            itemCount: _seasonsData.length,
            itemBuilder: (context, index) {
              final season = _seasonsData[index];
              final num = season['season_number'] ?? 0;
              final isSelected = _selectedSeason == num;
              return Padding(
                padding: const EdgeInsets.only(right: 12),
                child: _buildSeasonChip(num, isSelected),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _buildSeasonChip(int number, bool selected) {
    return Focus(
      onKeyEvent: (node, event) {
        if (event is KeyDownEvent && (event.logicalKey == LogicalKeyboardKey.enter || event.logicalKey == LogicalKeyboardKey.select)) {
          _loadSeasonEpisodes(number);
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: Builder(builder: (context) {
        final isFocused = Focus.of(context).hasFocus;
        final premium = context.watch<SettingsProvider>().layoutMode == 'mobile';
        final seasonLabel = AppLocalizations.of(context).translate('season');
        return GestureDetector(
          onTap: () => _loadSeasonEpisodes(number),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
            decoration: BoxDecoration(
              color: isFocused ? Colors.white : (selected ? AppTheme.primaryColor : Colors.white10),
              borderRadius: BorderRadius.circular(premium ? 20 : 10),
              border: Border.all(color: isFocused ? Colors.white : (selected ? Colors.white38 : Colors.transparent)),
            ),
            child: Text(
              '${premium ? seasonLabel : seasonLabel.toUpperCase()} $number',
              style: TextStyle(
                color: isFocused ? Colors.black : (selected ? Colors.black : Colors.white70),
                fontWeight: premium ? FontWeight.w600 : FontWeight.w900,
              ),
            ),
          ),
        );
      }),
    );
  }

  Widget _buildEpisodesSection(AppLocalizations l10n, bool isTV) {
    if (_isLoadingEpisodes || _isLoadingDetails) {
      return const Center(child: CircularProgressIndicator(color: AppTheme.primaryColor));
    }
    if (_episodesData.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 24),
        child: Text(
          _loadError ?? l10n.translate('no_episodes'),
          style: const TextStyle(color: Colors.white54, fontSize: 14),
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          isTV
              ? '${l10n.translate('episodes').toUpperCase()} ($_selectedSeason)'
              : '${l10n.translate('episodes')} ($_selectedSeason)',
          style: TextStyle(
            color: Colors.white54,
            fontSize: isTV ? 14 : 18,
            fontWeight: isTV ? FontWeight.w900 : FontWeight.w500,
            letterSpacing: isTV ? 2 : 0.3,
          ),
        ),
        const SizedBox(height: 16),
        if (isTV)
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            clipBehavior: Clip.hardEdge,
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 3,
              childAspectRatio: 1.55,
              crossAxisSpacing: 16,
              mainAxisSpacing: 16,
            ),
            itemCount: _episodesData.length,
            itemBuilder: (context, index) => _buildEpisodeTile(_episodesData[index], true),
          )
        else
          ListView.separated(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: _episodesData.length,
            separatorBuilder: (_, __) => const SizedBox(height: 16),
            itemBuilder: (context, index) => _buildEpisodeTile(_episodesData[index], false),
          ),
      ],
    );
  }

  Widget _buildEpisodeTile(dynamic ep, bool isTV) {
    final num = ep['episode_number'] ?? 0;
    final name = ep['name'] ?? '';
    final still = ep['still_path'];
    final stillUrl = TmdbService.getImageUrl(still, size: 'w300');
    
    return Consumer<DownloadService>(
      builder: (context, downloadService, _) {
        final downloadId = downloadService.generateId(_show.id, false, season: _selectedSeason, episode: num);
        final download = downloadService.getDownload(downloadId);
        final isDownloading = download?.status == DownloadStatus.downloading;
        final isDownloaded = download?.status == DownloadStatus.completed;

        Widget downloadIcon;
        if (isDownloading) {
          downloadIcon = SizedBox(
            width: 20, height: 20,
            child: CircularProgressIndicator(
              value: download!.progress > 0 ? download.progress : null,
              color: Colors.white,
              strokeWidth: 2,
            ),
          );
        } else if (isDownloaded) {
          downloadIcon = const Icon(Icons.download_done_rounded, color: Colors.greenAccent, size: 24);
        } else {
          downloadIcon = const Icon(Icons.download_rounded, color: Colors.white70, size: 24);
        }

        final downloadButton = IconButton(
          icon: downloadIcon,
          onPressed: () {
            if (!isDownloading && !isDownloaded) {
              final s = _selectedSeason.toString().padLeft(2, '0');
              final e = num.toString().padLeft(2, '0');
              downloadService.startDownload(
                tmdbId: _show.id,
                isMovie: false,
                title: '${_show.name} S${s}E$e',
                seriesTitle: _show.name,
                season: _selectedSeason,
                episode: num,
                releaseYear: int.tryParse(_show.year),
                posterPath: _show.posterPath,
              );
            }
          },
        );

        return Focus(
          onKeyEvent: (node, event) {
            if (event is KeyDownEvent && (event.logicalKey == LogicalKeyboardKey.enter || event.logicalKey == LogicalKeyboardKey.select)) {
              _playEpisode(_selectedSeason, num, 'S$_selectedSeason:E$num $name');
              return KeyEventResult.handled;
            }
            return KeyEventResult.ignored;
          },
          child: Builder(builder: (context) {
            final isFocused = Focus.of(context).hasFocus;
            return GestureDetector(
              onTap: () => _playEpisode(_selectedSeason, num, 'S$_selectedSeason:E$num $name'),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(isTV ? 12 : 20),
                child: AnimatedContainer(
                duration: const Duration(milliseconds: 200),
                decoration: BoxDecoration(
                  color: isFocused ? Colors.white.withOpacity(0.1) : Colors.black,
                  borderRadius: BorderRadius.circular(isTV ? 12 : 20),
                  border: Border.all(color: isFocused ? Colors.white : Colors.white10, width: isFocused ? 2 : 1),
                ),
                child: isTV 
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(
                          child: Stack(
                            fit: StackFit.expand,
                            clipBehavior: Clip.hardEdge,
                            children: [
                              stillUrl.isNotEmpty
                                  ? CachedNetworkImage(
                                      imageUrl: stillUrl,
                                      fit: BoxFit.cover,
                                      width: double.infinity,
                                      height: double.infinity,
                                      alignment: Alignment.center,
                                      memCacheWidth: 480,
                                      errorWidget: (_, __, ___) => Container(color: Colors.white10),
                                    )
                                  : Container(color: Colors.white10),
                              Positioned(
                                top: 4, right: 4,
                                child: Container(
                                  decoration: const BoxDecoration(color: Colors.black54, shape: BoxShape.circle),
                                  child: downloadButton,
                                ),
                              ),
                              if (isFocused)
                                const ColoredBox(
                                  color: Colors.black45,
                                  child: Center(child: Icon(Icons.play_circle_filled, color: Colors.white, size: 40)),
                                ),
                            ],
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
                          child: Text(
                            'E$num. $name',
                            style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 14),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    )
                  : Row(
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(isTV ? 8 : 14),
                          child: SizedBox(
                            width: 120,
                            height: 80,
                            child: Stack(
                              fit: StackFit.expand,
                              clipBehavior: Clip.hardEdge,
                              children: [
                                stillUrl.isNotEmpty
                                    ? CachedNetworkImage(
                                        imageUrl: stillUrl,
                                        width: 120,
                                        height: 80,
                                        fit: BoxFit.cover,
                                        memCacheWidth: 240,
                                        errorWidget: (context, url, error) => Container(color: Colors.white10),
                                      )
                                    : Container(color: Colors.white10),
                                if (isFocused)
                                  const ColoredBox(
                                    color: Colors.black45,
                                    child: Center(child: Icon(Icons.play_circle_filled, color: Colors.white, size: 40)),
                                  ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(width: 16),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Text(
                                'E$num. $name',
                                style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w500, fontSize: 16),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ],
                          ),
                        ),
                        downloadButton,
                        const SizedBox(width: 8),
                      ],
                    ),
              ),
              ),
            );
          }),
        );
      },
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

class _ScrollHintIndicator extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return const Center(child: Icon(Icons.keyboard_arrow_down_rounded, color: Colors.white24, size: 32));
  }
}
