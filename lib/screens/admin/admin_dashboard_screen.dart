import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:flutter_image_compress/flutter_image_compress.dart';
import '../../services/firestore_service.dart';
import '../../utils/channel_order.dart';
import '../../config/app_theme.dart';
import '../../widgets/channel_logo.dart';
import 'admin_devices_tab.dart';
import 'admin_telegram_tab.dart';

/// Admin panel tab modes
enum _AdminTab { movies, tvShows, channels, devices, telegram }

class AdminDashboardScreen extends StatefulWidget {
  const AdminDashboardScreen({super.key});

  @override
  State<AdminDashboardScreen> createState() => _AdminDashboardScreenState();
}

class _AdminDashboardScreenState extends State<AdminDashboardScreen> {
  final _firestoreService = FirestoreService();
  final _devicesTabKey = GlobalKey<AdminDevicesTabState>();
  final _searchController = TextEditingController();
  _AdminTab _activeTab = _AdminTab.movies;
  String _query = '';

  // Media overrides state
  List<Map<String, dynamic>> _overrides = [];
  // Channel state
  List<Map<String, dynamic>> _channels = [];

  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  bool _matches(String query, List<String?> fields) {
    if (query.isEmpty) return true;
    final q = query.toLowerCase();
    return fields.any((field) => (field ?? '').toLowerCase().contains(q));
  }

  List<String> _knownChannelValues(String field, List<String> extras) {
    final byKey = <String, String>{};
    void add(String raw) {
      final value = raw.trim();
      if (value.isEmpty) return;
      byKey.putIfAbsent(value.toLowerCase(), () => value);
    }

    for (final extra in extras) {
      add(extra);
    }
    for (final channel in _channels) {
      add(channel[field]?.toString() ?? '');
    }
    final list = byKey.values.toList()
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    return list;
  }

  int _nextChannelOrder() {
    var maxOrder = 0;
    for (final channel in _channels) {
      final order = parseChannelOrder(channel['order']);
      if (order != null && order < 999 && order > maxOrder) maxOrder = order;
    }
    return maxOrder + 1;
  }

  String _matchOption(String value, List<String> options) {
    final trimmed = value.trim();
    for (final option in options) {
      if (option.toLowerCase() == trimmed.toLowerCase()) return option;
    }
    return trimmed;
  }

  Future<void> _loadData() async {
    setState(() => _isLoading = true);
    if (_activeTab == _AdminTab.channels) {
      final data = await _firestoreService.getAllChannels();
      setState(() { _channels = data; _isLoading = false; });
    } else if (_activeTab == _AdminTab.devices || _activeTab == _AdminTab.telegram) {
      setState(() => _isLoading = false);
    } else {
      final data = await _firestoreService.getAllOverrides(isMovie: _activeTab == _AdminTab.movies);
      setState(() { _overrides = data; _isLoading = false; });
    }
  }

  // ─── Media Override Dialog ──────────────────────────────────────────────────

  void _showOverrideDialog({Map<String, dynamic>? existing}) {
    final titleController = TextEditingController(text: existing?['title'] ?? '');
    final idController    = TextEditingController(text: existing?['tmdbId']?.toString() ?? '');
    final mp4Controller   = TextEditingController(text: existing?['mp4'] ?? '');
    final srtController   = TextEditingController(text: existing?['srt'] ?? '');

    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: AppTheme.surfaceColor,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text(
          existing == null ? 'Add Override' : 'Edit Override',
          style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
        ),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _buildField(titleController, 'Title (for reference)'),
              _buildField(idController, 'TMDB ID', keyboard: TextInputType.number),
              _buildField(mp4Controller, 'MP4 URL (use {S} {E} for TV template)'),
              _buildField(srtController, 'SRT Subtitle URL (template)'),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel', style: TextStyle(color: Colors.white38))),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: AppTheme.primaryColor, foregroundColor: Colors.black),
            onPressed: () async {
              final id = int.tryParse(idController.text.trim());
              if (id == null) { _showSnack('Enter a valid TMDB ID'); return; }
              await _firestoreService.saveMediaOverride(id, {
                'title': titleController.text.trim(),
                'mp4': mp4Controller.text.trim(),
                'srt': srtController.text.trim(),
              }, isMovie: _activeTab == _AdminTab.movies);
              if (mounted) Navigator.pop(context);
              _loadData();
            },
            child: const Text('SAVE'),
          ),
        ],
      ),
    );
  }

  // ─── Channel Dialog ─────────────────────────────────────────────────────────

  // ─── Pick & Compress Logo from Device ────────────────────────────────────

  Future<String?> _pickAndCompressLogo() async {
    try {
      final picker = ImagePicker();
      final picked = await picker.pickImage(
        source: ImageSource.gallery,
        maxWidth: 512,
        maxHeight: 512,
        imageQuality: 70,
      );
      if (picked == null) return null;

      // Read the picked file bytes
      final fileBytes = await picked.readAsBytes();

      // Compress further with flutter_image_compress for smaller size
      Uint8List compressed;
      try {
        final result = await FlutterImageCompress.compressWithList(
          fileBytes,
          minWidth: 256,
          minHeight: 256,
          quality: 60,
          format: CompressFormat.jpeg,
        );
        compressed = result;
      } catch (_) {
        // Fallback: use the image_picker output directly
        compressed = fileBytes;
      }

      // Encode as base64 data URI
      final b64 = base64Encode(compressed);
      return 'data:image/jpeg;base64,$b64';
    } catch (e) {
      debugPrint('Logo pick error: $e');
      return null;
    }
  }

  void _showChannelDialog({Map<String, dynamic>? existing}) {
    final nameController     = TextEditingController(text: existing?['name'] ?? '');
    final streamController   = TextEditingController(text: existing?['stream'] ?? '');
    final logoController     = TextEditingController(text: existing?['logo'] ?? '');
    final categoryController = TextEditingController();
    final kCategoryController = TextEditingController();
    final existingOrder = parseChannelOrder(existing?['order']);
    final orderController = TextEditingController(
      text: existingOrder?.toString() ?? '',
    );
    final categoryOptions = _knownChannelValues('category', const [
      'News',
      'Sports',
      'Documentary',
      'Entertainment',
      'Kids',
      'Movies',
      'Music',
      'General',
    ]);
    final kCategoryOptions = _knownChannelValues('Kcategory', const ['هەواڵ', 'وەرزش']);
    var category = _matchOption(
      (existing?['category'] ?? 'General').toString(),
      categoryOptions,
    );
    var kCategory = _matchOption(
      (existing?['Kcategory'] ?? '').toString(),
      kCategoryOptions,
    );
    if (category.isNotEmpty && !categoryOptions.contains(category)) {
      categoryOptions.add(category);
      categoryOptions.sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    }
    if (kCategory.isNotEmpty && !kCategoryOptions.contains(kCategory)) {
      kCategoryOptions.add(kCategory);
    }
    var customCategory = false;
    var customKCategory = false;
    bool isActive = existing?['isActive'] ?? true;
    bool isLive   = existing?['isLive'] ?? true;
    bool isUploadingLogo = false;
    final existingId = existing?['docId']?.toString();

    showDialog(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          backgroundColor: AppTheme.surfaceColor,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
          title: Text(
            existing == null ? 'Add channel' : 'Edit channel',
            style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w500, fontSize: 22),
          ),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _buildField(nameController, 'Channel Name *'),
                _buildField(streamController, 'Stream URL (M3U8 / MP4) *'),

                // ── Logo Upload Section ──────────────────────────────
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Logo URL text field + upload button
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: TextField(
                              controller: logoController,
                              style: const TextStyle(color: Colors.white),
                              onChanged: (_) => setDialogState(() {}),
                              decoration: InputDecoration(
                                labelText: 'Logo URL or tap upload →',
                                labelStyle: const TextStyle(color: Colors.white38, fontSize: 13),
                                filled: true,
                                fillColor: Colors.white.withOpacity(0.05),
                                border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: Colors.white12)),
                                enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: Colors.white12)),
                                focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: Colors.white30)),
                                // Show a clear button if there's content
                                suffixIcon: logoController.text.isNotEmpty
                                    ? IconButton(
                                        icon: const Icon(Icons.clear, color: Colors.white38, size: 18),
                                        onPressed: () => setDialogState(() => logoController.clear()),
                                      )
                                    : null,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          // Upload from device button
                          SizedBox(
                            width: 52,
                            height: 52,
                            child: Material(
                              color: AppTheme.primaryColor.withOpacity(0.15),
                              borderRadius: BorderRadius.circular(10),
                              child: InkWell(
                                borderRadius: BorderRadius.circular(10),
                                onTap: isUploadingLogo
                                    ? null
                                    : () async {
                                        setDialogState(() => isUploadingLogo = true);
                                        final dataUri = await _pickAndCompressLogo();
                                        if (dataUri != null) {
                                          logoController.text = dataUri;
                                        }
                                        setDialogState(() => isUploadingLogo = false);
                                      },
                                child: isUploadingLogo
                                    ? const Padding(
                                        padding: EdgeInsets.all(14),
                                        child: CircularProgressIndicator(strokeWidth: 2, color: AppTheme.primaryColor),
                                      )
                                    : const Icon(Icons.photo_library_rounded, color: AppTheme.primaryColor, size: 24),
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      // Logo preview
                      if (logoController.text.trim().isNotEmpty)
                        Center(
                          child: Container(
                            width: 80,
                            height: 80,
                            decoration: BoxDecoration(
                              color: Colors.white.withOpacity(0.05),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(color: Colors.white12),
                            ),
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(9),
                              child: ChannelLogo(
                                logo: logoController.text.trim(),
                                width: 80,
                                height: 80,
                                fit: BoxFit.contain,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),

                _buildCategoryPicker(
                  label: 'Category',
                  value: category,
                  options: categoryOptions,
                  custom: customCategory,
                  customController: categoryController,
                  allowEmpty: false,
                  onChanged: (value, custom) => setDialogState(() {
                    customCategory = custom;
                    if (!custom && value != null) category = value;
                  }),
                ),
                _buildCategoryPicker(
                  label: 'K category',
                  value: kCategory,
                  options: kCategoryOptions,
                  custom: customKCategory,
                  customController: kCategoryController,
                  allowEmpty: true,
                  onChanged: (value, custom) => setDialogState(() {
                    customKCategory = custom;
                    if (!custom) kCategory = value ?? '';
                  }),
                ),
                _buildField(orderController, 'Order / Sort Number', keyboard: TextInputType.number),
                const SizedBox(height: 8),
                // isActive toggle
                Row(
                  children: [
                    const Text('Active', style: TextStyle(color: Colors.white70)),
                    const Spacer(),
                    Switch(
                      value: isActive,
                      activeColor: Colors.green,
                      onChanged: (v) => setDialogState(() => isActive = v),
                    ),
                  ],
                ),
                // isLive toggle
                Row(
                  children: [
                    const Text('Live (show LIVE badge)', style: TextStyle(color: Colors.white70)),
                    const Spacer(),
                    Switch(
                      value: isLive,
                      activeColor: AppTheme.accentRed,
                      onChanged: (v) => setDialogState(() => isLive = v),
                    ),
                  ],
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel', style: TextStyle(color: Colors.white38))),
            StatefulBuilder(
              builder: (context, setSaveState) {
                bool isSaving = false;
                return ElevatedButton(
                  style: ElevatedButton.styleFrom(backgroundColor: AppTheme.primaryColor, foregroundColor: Colors.black),
                  onPressed: isSaving ? null : () async {
                    if (nameController.text.trim().isEmpty || streamController.text.trim().isEmpty) {
                      _showSnack('Name and Stream URL are required');
                      return;
                    }
                    FocusManager.instance.primaryFocus?.unfocus();
                    final typedOrder = orderController.text.trim();
                    final parsedOrder = parseChannelOrder(typedOrder);
                    if (typedOrder.isNotEmpty && parsedOrder == null) {
                      _showSnack('Order must be a whole number');
                      return;
                    }
                    final order = parsedOrder ?? existingOrder ?? _nextChannelOrder();
                    setSaveState(() => isSaving = true);
                    final savedCategory = customCategory
                        ? categoryController.text.trim()
                        : category.trim();
                    final savedKCategory = customKCategory
                        ? kCategoryController.text.trim()
                        : kCategory.trim();
                    final success = await _firestoreService.saveChannel({
                      'name':      nameController.text.trim(),
                      'stream':    streamController.text.trim(),
                      'logo':      logoController.text.trim(),
                      'category':  savedCategory.isEmpty ? 'General' : savedCategory,
                      'Kcategory': savedKCategory,
                      'order':     order,
                      'isActive':  isActive,
                      'isLive':    isLive,
                    }, existingId: existingId);

                    if (success) {
                      if (mounted) Navigator.pop(context);
                      _loadData();
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('✓ Channel saved!'), backgroundColor: Colors.green),
                      );
                    } else {
                      setSaveState(() => isSaving = false);
                      _showSnack('❌ Save failed — check Firestore rules or your connection');
                    }
                  },
                  child: isSaving
                      ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.black))
                      : const Text('SAVE'),
                );
              },
            ),
          ],
        ),
      ),
    );
  }

  // ─── Build ──────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF0A0A0A),
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        title: const Text('Admin', style: TextStyle(fontWeight: FontWeight.w500, fontSize: 22)),
        actions: [IconButton(onPressed: _loadData, icon: const Icon(Icons.refresh_rounded))],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  _buildTab('Movies', _AdminTab.movies),
                  const SizedBox(width: 8),
                  _buildTab('TV Shows', _AdminTab.tvShows),
                  const SizedBox(width: 8),
                  _buildTab('Channels', _AdminTab.channels),
                  const SizedBox(width: 8),
                  _buildTab('Devices', _AdminTab.devices),
                  const SizedBox(width: 8),
                  _buildTab('Telegram', _AdminTab.telegram),
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: TextField(
              controller: _searchController,
              style: const TextStyle(color: Colors.white),
              onChanged: (value) => setState(() => _query = value.trim()),
              decoration: InputDecoration(
                hintText: 'Search',
                hintStyle: const TextStyle(color: Colors.white38),
                prefixIcon: const Icon(Icons.search_rounded, color: Colors.white54),
                suffixIcon: _query.isEmpty
                    ? null
                    : IconButton(
                        onPressed: () {
                          _searchController.clear();
                          setState(() => _query = '');
                        },
                        icon: const Icon(Icons.close_rounded, color: Colors.white54),
                      ),
                filled: true,
                fillColor: Colors.white.withOpacity(0.06),
                contentPadding: const EdgeInsets.symmetric(vertical: 0),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(22), borderSide: BorderSide.none),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(22),
                  borderSide: BorderSide(color: Colors.white.withOpacity(0.08)),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(22),
                  borderSide: const BorderSide(color: Colors.white38),
                ),
              ),
            ),
          ),
          const SizedBox(height: 12),

          // ── Content ──
          Expanded(
            child: _isLoading
                ? const Center(child: CircularProgressIndicator())
                : _activeTab == _AdminTab.channels
                    ? _buildChannelList()
                    : _activeTab == _AdminTab.devices
                        ? AdminDevicesTab(key: _devicesTabKey, query: _query)
                        : _activeTab == _AdminTab.telegram
                            ? AdminTelegramTab(query: _query)
                            : _buildOverrideList(),
          ),
        ],
      ),
      floatingActionButton: _activeTab == _AdminTab.telegram
          ? null
          : _activeTab == _AdminTab.devices
          ? FloatingActionButton.extended(
              onPressed: () => _devicesTabKey.currentState?.openAddDialog(),
              backgroundColor: AppTheme.primaryColor,
              foregroundColor: Colors.black,
              icon: const Icon(Icons.add),
              label: const Text('Add device', style: TextStyle(fontWeight: FontWeight.w600)),
            )
          : FloatingActionButton.extended(
        onPressed: () => _activeTab == _AdminTab.channels
            ? _showChannelDialog()
            : _showOverrideDialog(),
        backgroundColor: AppTheme.primaryColor,
        foregroundColor: Colors.black,
        icon: const Icon(Icons.add),
        label: Text(_activeTab == _AdminTab.channels ? 'Add channel' : 'Add override',
            style: const TextStyle(fontWeight: FontWeight.w600)),
      ),
    );
  }

  // ─── Override List ──────────────────────────────────────────────────────────

  Widget _buildOverrideList() {
    final items = _overrides.where((item) => _matches(_query, [
      item['title']?.toString(),
      item['tmdbId']?.toString(),
      item['mp4']?.toString(),
    ])).toList();
    if (items.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.movie_outlined, size: 64, color: Colors.white.withOpacity(0.1)),
            const SizedBox(height: 12),
            Text(_query.isEmpty ? 'No overrides yet' : 'No matches', style: const TextStyle(color: Colors.white38)),
          ],
        ),
      );
    }
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 96),
      itemCount: items.length,
      itemBuilder: (context, index) {
        final item = items[index];
        return _buildOverrideCard(item);
      },
    );
  }

  Widget _buildOverrideCard(Map<String, dynamic> item) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        color: AppTheme.surfaceColor,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: Colors.white10),
      ),
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        leading: Container(
          width: 42, height: 42,
          decoration: BoxDecoration(
            color: AppTheme.primaryColor.withOpacity(0.1),
            borderRadius: BorderRadius.circular(8),
          ),
          child: const Icon(Icons.link_rounded, color: AppTheme.primaryColor, size: 20),
        ),
        title: Text(item['title'] ?? 'Unknown',
            style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('ID: ${item['tmdbId']}', style: const TextStyle(color: AppTheme.primaryColor, fontSize: 12)),
            if ((item['mp4'] ?? '').toString().isNotEmpty)
              Text('MP4: ${item['mp4']}', style: const TextStyle(color: Colors.white38, fontSize: 11), maxLines: 1, overflow: TextOverflow.ellipsis),
          ],
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(icon: const Icon(Icons.edit_rounded, color: Colors.white60, size: 20), onPressed: () => _showOverrideDialog(existing: item)),
            IconButton(
              icon: const Icon(Icons.delete_rounded, color: Colors.redAccent, size: 20),
              onPressed: () => _confirmDelete(
                title: 'Delete Override?',
                onConfirm: () async {
                  await _firestoreService.deleteMediaOverride(item['tmdbId'], isMovie: _activeTab == _AdminTab.movies);
                  _loadData();
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ─── Channel List ───────────────────────────────────────────────────────────

  Widget _buildChannelList() {
    final items = _channels.where((ch) => _matches(_query, [
      ch['name']?.toString(),
      ch['category']?.toString(),
      ch['Kcategory']?.toString(),
      ch['stream']?.toString(),
    ])).toList();
    if (items.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.live_tv_outlined, size: 64, color: Colors.white.withOpacity(0.1)),
            const SizedBox(height: 12),
            Text(
              _query.isEmpty ? 'No channels yet.\nTap + to add your first channel.' : 'No matches',
              style: const TextStyle(color: Colors.white38),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      );
    }
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 96),
      itemCount: items.length,
      itemBuilder: (context, index) {
        final ch = items[index];
        return _buildChannelCard(ch);
      },
    );
  }

  Widget _buildChannelCard(Map<String, dynamic> ch) {
    final logoUrl  = ch['logo']?.toString() ?? '';
    final category = ch['category']?.toString() ?? 'General';
    final categoryColor = AppTheme.getCategoryColor(category);
    final isActive = ch['isActive'] as bool? ?? true;
    final isLive   = ch['isLive'] as bool? ?? false;
    final order = parseChannelOrder(ch['order'])?.toString() ?? '-';

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        color: isActive ? AppTheme.surfaceColor : Colors.white.withOpacity(0.03),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: isActive ? Colors.white10 : Colors.red.withOpacity(0.2)),
      ),
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        leading: Stack(
          clipBehavior: Clip.none,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: logoUrl.isNotEmpty
                  ? ChannelLogo(
                      logo: logoUrl,
                      width: 48, height: 48, fit: BoxFit.cover,
                      fallback: _logoFallback(category, categoryColor),
                    )
                  : _logoFallback(category, categoryColor),
            ),
            if (isLive)
              Positioned(
                top: -4, right: -4,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                  decoration: BoxDecoration(color: AppTheme.accentRed, borderRadius: BorderRadius.circular(4)),
                  child: const Text('LIVE', style: TextStyle(color: Colors.white, fontSize: 8, fontWeight: FontWeight.w900)),
                ),
              ),
          ],
        ),
        title: Row(
          children: [
            Expanded(child: Text(ch['name'] ?? 'Unnamed', style: TextStyle(color: isActive ? Colors.white : Colors.white38, fontWeight: FontWeight.bold))),
            if (!isActive)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(color: Colors.red.withOpacity(0.2), borderRadius: BorderRadius.circular(4)),
                child: const Text('OFF', style: TextStyle(color: Colors.redAccent, fontSize: 10, fontWeight: FontWeight.bold)),
              ),
          ],
        ),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  margin: const EdgeInsets.only(top: 4, right: 6),
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(color: categoryColor.withOpacity(0.15), borderRadius: BorderRadius.circular(4)),
                  child: Text(category, style: TextStyle(color: categoryColor, fontSize: 10, fontWeight: FontWeight.bold)),
                ),
                Text('#$order', style: const TextStyle(color: Colors.white24, fontSize: 10)),
              ],
            ),
            const SizedBox(height: 4),
            Text(ch['stream'] ?? ch['url'] ?? '',
                style: const TextStyle(color: Colors.white38, fontSize: 11),
                maxLines: 1, overflow: TextOverflow.ellipsis),
          ],
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              icon: const Icon(Icons.edit_rounded, color: Colors.white60, size: 20),
              onPressed: () => _showChannelDialog(existing: ch),
            ),
            IconButton(
              icon: const Icon(Icons.delete_rounded, color: Colors.redAccent, size: 20),
              onPressed: () => _confirmDelete(
                title: 'Delete "${ch['name']}"?',
                onConfirm: () async {
                  await _firestoreService.deleteChannel(ch['docId']);
                  _loadData();
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _logoFallback(String category, Color color) {
    return Container(
      width: 48, height: 48,
      color: color.withOpacity(0.15),
      child: Icon(Icons.live_tv_rounded, color: color, size: 24),
    );
  }

  // ─── Helpers ────────────────────────────────────────────────────────────────

  Widget _buildTab(String label, _AdminTab tab) {
    final active = _activeTab == tab;
    return GestureDetector(
      onTap: () { setState(() => _activeTab = tab); _loadData(); },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 18),
        decoration: BoxDecoration(
          color: active ? Colors.white : Colors.white.withOpacity(0.06),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: active ? Colors.white : Colors.white24),
        ),
        child: Text(label,
            style: TextStyle(
              color: active ? Colors.black : Colors.white70,
              fontWeight: active ? FontWeight.w600 : FontWeight.w500,
              fontSize: 13,
            )),
      ),
    );
  }

  Widget _buildCategoryPicker({
    required String label,
    required String value,
    required List<String> options,
    required bool custom,
    required TextEditingController customController,
    required bool allowEmpty,
    required void Function(String? value, bool custom) onChanged,
  }) {
    final choices = <String>[
      if (allowEmpty) '',
      ...options.where((option) => option.isNotEmpty),
    ];
    final selected = custom
        ? '__new__'
        : (choices.contains(value) ? value : (choices.isNotEmpty ? choices.first : '__new__'));
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        children: [
          DropdownButtonFormField<String>(
            value: selected,
            dropdownColor: const Color(0xFF1A1A1C),
            style: const TextStyle(color: Colors.white),
            decoration: InputDecoration(
              labelText: label,
              labelStyle: const TextStyle(color: Colors.white38, fontSize: 13),
              filled: true,
              fillColor: Colors.white.withOpacity(0.05),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(20), borderSide: const BorderSide(color: Colors.white12)),
              enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(20), borderSide: const BorderSide(color: Colors.white12)),
              focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(20), borderSide: const BorderSide(color: Colors.white38)),
            ),
            selectedItemBuilder: (context) => [
              for (final option in choices)
                Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    option.isEmpty ? 'None' : option,
                    style: const TextStyle(color: Colors.white),
                  ),
                ),
              const Align(
                alignment: Alignment.centerLeft,
                child: Text('New…', style: TextStyle(color: Colors.white)),
              ),
            ],
            items: [
              ...choices.map((option) {
                final highlighted = option == selected;
                return DropdownMenuItem(
                  value: option,
                  child: Text(
                    option.isEmpty ? 'None' : option,
                    style: TextStyle(color: highlighted ? Colors.black : Colors.white),
                  ),
                );
              }),
              DropdownMenuItem(
                value: '__new__',
                child: Text(
                  'New…',
                  style: TextStyle(color: selected == '__new__' ? Colors.black : Colors.white),
                ),
              ),
            ],
            onChanged: (next) => onChanged(next == '__new__' ? null : next, next == '__new__'),
          ),
          if (custom) ...[
            const SizedBox(height: 8),
            _buildField(customController, 'New $label'),
          ],
        ],
      ),
    );
  }

  Widget _buildField(TextEditingController controller, String label, {TextInputType? keyboard}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: TextField(
        controller: controller,
        keyboardType: keyboard,
        style: const TextStyle(color: Colors.white),
        decoration: InputDecoration(
          labelText: label,
          labelStyle: const TextStyle(color: Colors.white38, fontSize: 13),
          filled: true,
          fillColor: Colors.white.withOpacity(0.05),
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: Colors.white12)),
          enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: Colors.white12)),
          focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: Colors.white30)),
        ),
      ),
    );
  }

  void _showSnack(String msg) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg), backgroundColor: Colors.red.shade800));
  }

  Future<void> _confirmDelete({required String title, required VoidCallback onConfirm}) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: AppTheme.surfaceColor,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text(title, style: const TextStyle(color: Colors.white)),
        content: const Text('This action cannot be undone.', style: TextStyle(color: Colors.white54)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel', style: TextStyle(color: Colors.white38))),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.red.shade800, foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('DELETE'),
          ),
        ],
      ),
    );
    if (confirm == true) onConfirm();
  }
}
