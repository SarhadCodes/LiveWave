import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../config/app_theme.dart';
import '../providers/settings_provider.dart';
import 'nav_bar_icon.dart';

class CustomBottomNav extends StatelessWidget {
  final int currentIndex;
  final Function(int) onTap;

  const CustomBottomNav({
    super.key,
    required this.currentIndex,
    required this.onTap,
  });

  static const _items = <_BottomNavItem>[
    _BottomNavItem(assetPath: NavBarAssets.home, label: 'Home'),
    _BottomNavItem(icon: Icons.sensors_rounded, label: 'Live'),
    _BottomNavItem(icon: Icons.movie_filter_rounded, label: 'Movies'),
    _BottomNavItem(assetPath: NavBarAssets.tvShow, label: 'Shows'),
    _BottomNavItem(icon: Icons.graphic_eq_rounded, label: 'Music'),
    _BottomNavItem(assetPath: NavBarAssets.search, label: 'Search'),
    _BottomNavItem(assetPath: NavBarAssets.settings, label: 'Settings'),
  ];

  @override
  Widget build(BuildContext context) {
    final premium = context.watch<SettingsProvider>().isPremiumInterface;
    if (premium) return _premiumDock();
    return Container(
      margin: EdgeInsets.fromLTRB(premium ? 16 : 12, 0, premium ? 16 : 12, premium ? 16 : 20),
      height: premium ? 64 : 60,
      decoration: BoxDecoration(
        color: const Color(0xFF121212),
        borderRadius: BorderRadius.circular(32),
        border: Border.all(color: Colors.white.withOpacity(0.08)),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(32),
        child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceAround,
              children: List.generate(
                _items.length,
                (index) => _buildItem(index, _items[index], premium),
              ),
            ),
          ),
        ),
    );
  }

  Widget _premiumDock() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 0, 10, 8),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(26),
        child: Container(
            height: 74,
            decoration: BoxDecoration(
              color: const Color(0xFF050505).withOpacity(0.94),
              borderRadius: BorderRadius.circular(26),
              border: Border.all(color: Colors.white.withOpacity(0.16)),
            ),
            child: Row(
              children: List.generate(_items.length, (index) {
                final item = _items[index];
                final selected = currentIndex == index;
                return Expanded(
                  child: GestureDetector(
                    onTap: () => onTap(index),
                    behavior: HitTestBehavior.opaque,
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        AnimatedContainer(
                          duration: const Duration(milliseconds: 220),
                          width: selected ? 18 : 0,
                          height: 2,
                          margin: const EdgeInsets.only(bottom: 8),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                        NavBarIcon(
                          assetPath: item.assetPath,
                          icon: item.icon,
                          isSelected: selected,
                          size: selected ? 22 : 20,
                        ),
                        const SizedBox(height: 4),
                        Text(
                          item.label,
                          maxLines: 1,
                          overflow: TextOverflow.fade,
                          softWrap: false,
                          style: TextStyle(
                            color: selected ? Colors.white : Colors.white38,
                            fontSize: 9,
                            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                            letterSpacing: 0.2,
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              }),
            ),
          ),
        ),
    );
  }

  Widget _buildItem(int index, _BottomNavItem item, bool premium) {
    final isSelected = currentIndex == index;

    return Expanded(
      child: GestureDetector(
        onTap: () => onTap(index),
        behavior: HitTestBehavior.opaque,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            AnimatedContainer(
              duration: const Duration(milliseconds: 300),
              curve: Curves.easeOutCubic,
              padding: EdgeInsets.symmetric(
                horizontal: premium && isSelected ? 12 : 6,
                vertical: 6,
              ),
              decoration: BoxDecoration(
                color: isSelected
                    ? AppTheme.primaryColor.withOpacity(premium ? 0.16 : 0.1)
                    : Colors.transparent,
                borderRadius: BorderRadius.circular(premium ? 16 : 20),
              ),
              child: NavBarIcon(
                assetPath: item.assetPath,
                icon: item.icon,
                isSelected: isSelected,
                size: isSelected ? 22 : 20,
              ),
            ),
            if (!premium && isSelected)
              AnimatedContainer(
                duration: const Duration(milliseconds: 300),
                width: 4,
                height: 4,
                decoration: const BoxDecoration(
                  color: AppTheme.primaryColor,
                  shape: BoxShape.circle,
                ),
              )
            else
              const SizedBox(height: 4),
          ],
        ),
      ),
    );
  }
}

class _BottomNavItem {
  final String? assetPath;
  final IconData? icon;
  final String label;

  const _BottomNavItem({
    this.assetPath,
    this.icon,
    required this.label,
  });
}
