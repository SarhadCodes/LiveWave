import 'dart:async';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../providers/channels_provider.dart';
import '../providers/movies_provider.dart';
import '../providers/tv_shows_provider.dart';
import '../providers/settings_provider.dart';
import '../providers/activation_provider.dart';
import '../providers/favorites_provider.dart';
import '../widgets/app_navigation.dart';
import '../services/user_content_cleanup.dart';

import '../utils/security_utils.dart';
import '../screens/security_block_screen.dart';

class SplashScreen extends StatefulWidget {
  const SplashScreen({super.key});

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen> {
  @override
  void initState() {
    super.initState();
    _initializeApp();
  }

  Future<void> _initializeApp() async {
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final channelsProvider = Provider.of<ChannelsProvider>(context, listen: false);
      final moviesProvider = Provider.of<MoviesProvider>(context, listen: false);
      final tvShowsProvider = Provider.of<TvShowsProvider>(context, listen: false);
      final settings = Provider.of<SettingsProvider>(context, listen: false);
      await settings.ensureLoaded();

      final activation = Provider.of<ActivationProvider>(context, listen: false);
      final favoritesProvider = Provider.of<FavoritesProvider>(context, listen: false);
      final previousStatus = activation.status;
      await activation.resolve(settings);
      await UserContentCleanup.onActivationStatusChange(
        previous: previousStatus,
        current: activation.status,
        channels: channelsProvider,
        favorites: favoritesProvider,
      );

      // Show the full catalog (live TV, movies, series) regardless of activation.
      channelsProvider.setPreviewLimited(false);
      moviesProvider.setPreviewLimited(false);
      tvShowsProvider.setPreviewLimited(false);

      channelsProvider.setContentSource(settings.contentSource);
      moviesProvider.setContentSource(settings.contentSource);
      tvShowsProvider.setContentSource(settings.contentSource);
      moviesProvider.setCatalogProvider(settings.catalogProvider);
      tvShowsProvider.setCatalogProvider(settings.catalogProvider);
      
      final startTime = DateTime.now();
      
      // --- SECURITY CHECK: Detect VPN / Proxy ---
      final isSecurityAlert = await SecurityUtils.isVpnOrProxyActive();
      
      if (isSecurityAlert) {
        if (mounted) {
          Navigator.of(context).pushReplacement(
            MaterialPageRoute(builder: (context) => const SecurityBlockScreen()),
          );
        }
        return;
      }
      
      // Preload movies & TV during splash so those tabs open within ~3 seconds.
      unawaited(moviesProvider.fetchAllMovies());
      unawaited(tvShowsProvider.fetchAllTvShows());

      try {
        await channelsProvider.fetchChannels().timeout(const Duration(seconds: 10));
      } catch (e) {
        debugPrint('Initialization error or timeout: $e');
      }

      // Premium splash duration (3 seconds minimum) — media keeps loading in background
      final diff = DateTime.now().difference(startTime);
      if (diff.inMilliseconds < 3000) {
        await Future.delayed(Duration(milliseconds: 3000 - diff.inMilliseconds));
      }

      if (mounted) {
        Navigator.of(context).pushReplacement(
          PageRouteBuilder(
            pageBuilder: (context, animation, secondaryAnimation) => const AppNavigation(),
            transitionsBuilder: (context, animation, secondaryAnimation, child) {
              return FadeTransition(opacity: animation, child: child);
            },
            transitionDuration: const Duration(milliseconds: 800),
          ),
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Color(0xFF070707),
      body: Stack(
        fit: StackFit.expand,
        children: [
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: RadialGradient(
                center: Alignment(0, -0.15),
                radius: 0.95,
                colors: [
                  Color(0xFF161616),
                  Color(0xFF070707),
                ],
              ),
            ),
          ),
          Center(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.all(Radius.circular(28)),
                    boxShadow: [
                      BoxShadow(
                        color: Color(0x66000000),
                        blurRadius: 28,
                        offset: Offset(0, 16),
                      ),
                    ],
                  ),
                  child: Padding(
                    padding: EdgeInsets.all(18),
                    child: Image(
                      image: AssetImage('assets/icon.png'),
                      width: 84,
                      height: 84,
                      fit: BoxFit.contain,
                    ),
                  ),
                ),
                SizedBox(height: 36),
                Text(
                  'WAVE',
                  style: TextStyle(
                    color: Color(0xFFF5F5F5),
                    fontSize: 34,
                    fontWeight: FontWeight.w500,
                    letterSpacing: 10,
                    height: 1,
                  ),
                ),
                SizedBox(height: 18),
                DecoratedBox(
                  decoration: BoxDecoration(color: Color(0xFF3A3A3A)),
                  child: SizedBox(width: 28, height: 1),
                ),
                SizedBox(height: 16),
                Text(
                  'PREMIUM',
                  style: TextStyle(
                    color: Color(0xFF8A8A8A),
                    fontSize: 11,
                    fontWeight: FontWeight.w500,
                    letterSpacing: 4.5,
                  ),
                ),
                SizedBox(height: 64),
                SizedBox(
                  width: 148,
                  height: 1,
                  child: LinearProgressIndicator(
                    backgroundColor: Color(0xFF2A2A2A),
                    color: Color(0xFFE8E8E8),
                    minHeight: 1,
                  ),
                ),
              ],
            ),
          ),
          Positioned(
            bottom: 48,
            left: 0,
            right: 0,
            child: Text(
              'KURDLOGS',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: Color(0xFF4A4A4A),
                fontSize: 10,
                fontWeight: FontWeight.w500,
                letterSpacing: 4,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
