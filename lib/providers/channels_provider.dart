import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/channel.dart';
import '../services/firestore_service.dart';
import '../services/xtream_service.dart';
import 'dlhd/dlhd_config.dart';
import 'dlhd/dlhd_provider.dart';
import 'settings_provider.dart';

enum ChannelsStatus { initial, loading, success, error }

class ChannelsProvider extends ChangeNotifier {
  final FirestoreService _firestoreService = FirestoreService();
  final XtreamService _xtreamService = XtreamService();
  static const String _favoritesKey = 'favorite_channels';

  String _contentSource = SettingsProvider.contentSourceFirestore;

  ChannelsStatus _status = ChannelsStatus.initial;
  List<Channel> _channels = [];
  String? _errorMessage;
  String? _selectedCategory;
  final Set<String> _favoriteChannelIds = {};
  String _language = 'en';
  final Map<String, List<Channel>> _groupedChannels = {};
  List<String> _categoryList = [];

  /// Trial preview is disabled; full live-TV catalog is always shown.
  bool _previewLimited = false;

  bool get previewLimited => _previewLimited;

  void setPreviewLimited(bool limited) {
    if (!_previewLimited) return;
    _previewLimited = false;
    notifyListeners();
  }

  void _applyPreviewCap() {
    // Trial preview is disabled so every live-TV category stays visible.
  }

  ChannelsStatus get status => _status;
  List<Channel> get channels => _channels;
  String? get errorMessage => _errorMessage;
  String? get selectedCategory => _selectedCategory;
  String get contentSource => _contentSource;
  bool get isXtreamSource => _contentSource == SettingsProvider.contentSourceXtream;

  void setContentSource(String source) {
    _contentSource = source;
  }

  void updateLanguage(String lang) {
    if (_language != lang) {
      _language = lang;
      _updateGroups();
      notifyListeners();
    }
  }

  // Get favorite channels
  List<Channel> get favoriteChannels {
    return _channels.where((channel) => _favoriteChannelIds.contains(channel.id)).toList();
  }

  // Get cached category list
  List<String> get categories => _categoryList;

  // Get filtered channels for current selection
  List<Channel> get filteredChannels {
    if (_selectedCategory == null || _selectedCategory == 'ALL') return _channels;
    return getChannelsByCategory(_selectedCategory!);
  }

  // Get channels for a specific category from cache
  List<Channel> getChannelsByCategory(String category) {
    return _groupedChannels[category.toUpperCase()] ?? [];
  }

  void _updateGroups() {
    _groupedChannels.clear();
    
    // Filter channels that have a valid category for the current language
    final activeChannels = _channels.where((c) => c.getDisplayCategory(_language).trim().isNotEmpty).toList();
    
    for (var channel in activeChannels) {
      final displayCat = _liveTvCategoryLabel(channel);
      final cat = displayCat.toUpperCase();
      _groupedChannels.putIfAbsent(cat, () => []).add(channel);
    }

    for (final list in _groupedChannels.values) {
      list.sort((a, b) => a.order.compareTo(b.order));
    }
    
    final favorites = favoriteChannels;
    final String favKey = _language == 'ku' ? 'دڵخوازەکان' : 'FAVORITES';
    
    if (favorites.isNotEmpty) {
      _groupedChannels[favKey.toUpperCase()] = favorites;
    }

    final categorySet = activeChannels.map((c) => _liveTvCategoryLabel(c).toUpperCase()).toSet();
    final favKeyUpper = favKey.toUpperCase();
    final List<String> playlistOrder = [];
    for (final channel in activeChannels) {
      final cat = _liveTvCategoryLabel(channel).toUpperCase();
      if (cat.isEmpty || cat == favKeyUpper || playlistOrder.contains(cat)) {
        continue;
      }
      if (cat != 'NEWS' && cat != 'هەواڵ') {
        playlistOrder.add(cat);
      }
    }

    final List<String> sortedOthers = playlistOrder.isNotEmpty
        ? playlistOrder
        : (categorySet
                .where((c) =>
                    c != 'NEWS' &&
                    c != 'هەواڵ' &&
                    c != favKeyUpper)
                .toList()
              ..sort());
    
    final List<String> finalCategories = [];
    if (_groupedChannels.containsKey(favKey.toUpperCase())) finalCategories.add(favKey.toUpperCase());
    
    // Check for NEWS in both English and Kurdish
    if (categorySet.contains('NEWS')) finalCategories.add('NEWS');
    if (categorySet.contains('هەواڵ')) finalCategories.add('هەواڵ');
    
    finalCategories.addAll(sortedOthers);
    // Never show the experimental DLHD bucket in Live TV.
    _categoryList = finalCategories
        .where((c) => c.toUpperCase() != kDlhdCategory)
        .toList();
  }

  /// Hide the temporary "DLHD" bucket — fold those channels into Sports.
  String _liveTvCategoryLabel(Channel channel) {
    final raw = channel.getDisplayCategory(_language).trim();
    if (raw.toUpperCase() == kDlhdCategory) {
      return _language == 'ku' ? 'وەرزش' : 'Sports';
    }
    return raw;
  }

  // Check if a channel is favorite
  bool isFavorite(String channelId) {
    return _favoriteChannelIds.contains(channelId);
  }

  // Load favorites from SharedPreferences
  Future<void> _loadFavorites() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final favorites = prefs.getStringList(_favoritesKey) ?? [];
      _favoriteChannelIds.clear();
      _favoriteChannelIds.addAll(favorites);
      _updateGroups();
      notifyListeners();
    } catch (e) {
      debugPrint('Error loading favorites: $e');
    }
  }

  // Save favorites to SharedPreferences
  Future<void> _saveFavorites() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_favoritesKey, _favoriteChannelIds.toList());
    } catch (e) {
      debugPrint('Error saving favorites: $e');
    }
  }

  // Toggle favorite status
  Future<void> toggleFavorite(String channelId) async {
    if (_favoriteChannelIds.contains(channelId)) {
      _favoriteChannelIds.remove(channelId);
    } else {
      _favoriteChannelIds.add(channelId);
    }
    _updateGroups();
    notifyListeners();
    await _saveFavorites();
  }

  /// Remove all favorite channels (e.g. when activation expires).
  Future<void> clearFavorites() async {
    _favoriteChannelIds.clear();
    _updateGroups();
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_favoritesKey);
    } catch (e) {
      debugPrint('Error clearing channel favorites: $e');
    }
  }

  // Fetch channels from Firestore
  Future<void> fetchChannels({bool force = false}) async {
    if (!force && _status == ChannelsStatus.loading) return;

    _status = ChannelsStatus.loading;
    _errorMessage = null;
    notifyListeners();

    try {
      await _loadFavorites();
      if (_contentSource == SettingsProvider.contentSourceXtream) {
        _channels = await _xtreamService.getLiveChannels();
      } else {
        _channels = await _firestoreService.getActiveChannels();
      }
      _channels = await _mergeExperimentalDlhd(_channels);
      _applyPreviewCap();
      _updateGroups();
      _status = ChannelsStatus.success;
    } catch (e) {
      debugPrint('[ChannelsProvider] fetchChannels error: $e');
      _status = ChannelsStatus.error;
      _errorMessage = e.toString();
      _channels = [];
      _groupedChannels.clear();
      _categoryList = [];
    }
    notifyListeners();
  }

  /// Keep admin Firestore DLHD channels, then ensure curated Sports/Kids catalog.
  Future<List<Channel>> _mergeExperimentalDlhd(List<Channel> base) async {
    if (!kDlhdEnabled) return base;
    try {
      final curated = await DlhdProvider.instance.loadAsWaveChannels();
      final curatedById = <String, Channel>{};
      for (final c in curated) {
        final id = DlhdProvider.dlhdIdFromWaveChannel(c);
        if (id != null && id.isNotEmpty) curatedById[id] = c;
      }

      final adminDlhd = <Channel>[];
      final nonDlhd = <Channel>[];
      final seenIds = <String>{};

      for (final c in base) {
        if (DlhdProvider.isDlhdChannel(c)) {
          final id = DlhdProvider.dlhdIdFromWaveChannel(c);
          if (id != null && id.isNotEmpty) {
            seenIds.add(id);
            var channel = c.id.startsWith(kDlhdIdPrefix)
                ? c
                : c.copyWith(id: DlhdProvider.firestoreDocId(id));
            // Curated catalog wins for name + Sports/Kids placement.
            final overlay = curatedById[id];
            if (overlay != null) {
              channel = channel.copyWith(
                name: overlay.name,
                category: overlay.category,
                kurdishCategory: overlay.category,
                stream: overlay.stream,
                order: overlay.order,
                isActive: true,
                isLive: true,
              );
            } else {
              final cat = channel.category.trim().isEmpty
                  ? kDlhdCategory
                  : channel.category.trim();
              channel = channel.copyWith(
                category: cat,
                kurdishCategory: channel.kurdishCategory.trim().isEmpty
                    ? cat
                    : channel.kurdishCategory,
              );
            }
            adminDlhd.add(channel);
            continue;
          }
        }
        nonDlhd.add(c);
      }

      final extras = curated.where((c) {
        final id = DlhdProvider.dlhdIdFromWaveChannel(c);
        return id != null && !seenIds.contains(id);
      }).map((c) {
        // Ensure both language fields have Sports/Kids so Live TV never drops them.
        return c.copyWith(
          kurdishCategory:
              c.kurdishCategory.trim().isEmpty ? c.category : c.kurdishCategory,
        );
      }).toList();

      debugPrint(
        '[DLHD] merge admin=${adminDlhd.length} extras=${extras.length} '
        'curated=${curatedById.keys.join(",")} '
        'shown=${[...adminDlhd, ...extras].where((c) => curatedById.containsKey(DlhdProvider.dlhdIdFromWaveChannel(c) ?? "")).map((e) => "${e.name}/${e.category}").join("; ")}',
      );

      return [...nonDlhd, ...adminDlhd, ...extras];
    } catch (e) {
      debugPrint('[DLHD] merge skipped: $e');
      return base;
    }
  }

  // Listen to real-time channel updates
  void listenToChannels() {
    _status = ChannelsStatus.loading;
    notifyListeners();
    _loadFavorites();

    _firestoreService.getActiveChannelsStream().listen(
      (channels) async {
        _channels = await _mergeExperimentalDlhd(channels);
        _applyPreviewCap();
        _updateGroups();
        _status = ChannelsStatus.success;
        _errorMessage = null;
        notifyListeners();
      },
      onError: (error) {
        _status = ChannelsStatus.error;
        _errorMessage = error.toString();
        notifyListeners();
      },
    );
  }

  // Set selected category filter
  void setCategory(String? category) {
    _selectedCategory = category;
    notifyListeners();
  }

  // Filter channels by category
  List<Channel> filterByCategory(String category) {
    if (category == 'ALL') return _channels;
    return getChannelsByCategory(category);
  }

  // Retry fetching channels
  Future<void> retry() async {
    await fetchChannels();
  }

  // Reset to initial state
  void reset() {
    _status = ChannelsStatus.initial;
    _channels = [];
    _errorMessage = null;
    _selectedCategory = null;
    _favoriteChannelIds.clear();
    notifyListeners();
  }
}
