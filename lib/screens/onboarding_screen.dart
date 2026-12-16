import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../config/app_colors.dart';
import '../config/storage_keys.dart';
import '../services/health_kit_service.dart';
import '../widgets/glass_container.dart';

/// Data for one onboarding page.
class _PageData {
  const _PageData({
    required this.icon,
    required this.iconColor,
    required this.title,
    required this.description,
  });

  final IconData icon;
  final Color iconColor;
  final String title;
  final String description;
}

const _pages = <_PageData>[
  _PageData(
    icon: Icons.restaurant_menu,
    iconColor: AppColors.sage,
    title: 'Welcome to CarpeCarb',
    description:
        'Track your daily carb intake effortlessly. '
        'Just describe what you ate in plain English '
        'and get instant nutrition info.',
  ),
  _PageData(
    icon: Icons.auto_awesome,
    iconColor: AppColors.honey,
    title: 'AI-Powered Lookup',
    description:
        'CarpeCarb sends the food you describe to '
        'Perplexity, a third-party AI service. Only '
        'the food description is sent \u2014 never '
        'your name, contact details, or health data.'
        '\n\n'
        'Nutrition data is for reference only and is '
        'not medical advice. Consult a healthcare '
        'professional before making dietary changes.',
  ),
  _PageData(
    icon: Icons.favorite_outline,
    iconColor: AppColors.terracotta,
    title: 'Apple Health',
    description:
        'Sync your carb intake with Apple Health to '
        'see your nutrition data alongside your other '
        'health metrics.',
  ),
  _PageData(
    icon: Icons.document_scanner,
    iconColor: AppColors.sky,
    title: 'Recipe Scanner',
    description:
        'Scan printed recipes with your camera and '
        'get per-serving carb counts automatically.',
  ),
  _PageData(
    icon: Icons.mic,
    iconColor: AppColors.plum,
    title: 'Siri',
    description:
        'Log food with your voice. Just say '
        '"Log 2 eggs" to Siri and it\u2019s added '
        'to your daily total.',
  ),
  _PageData(
    icon: Icons.notifications_outlined,
    iconColor: AppColors.honey,
    title: 'Stay on Track',
    description:
        'Get a daily reminder to log your meals so '
        'you never miss a day.',
  ),
];

/// Index of the disclaimer page (AI consent).
const _disclaimerPage = 1;

/// Index of the last page.
const _lastPage = 5;

/// Onboarding tutorial shown on first install.
///
/// Walks the user through app features and collects
/// permissions inline. Calls [onComplete] when finished.
class OnboardingScreen extends StatefulWidget {
  const OnboardingScreen({
    super.key,
    required this.onComplete,
    this.requestHealthKit,
    this.requestCamera,
    this.requestNotifications,
  });

  final VoidCallback onComplete;

  /// Injectable permission functions for testing.
  final Future<bool> Function()? requestHealthKit;
  final Future<bool> Function()? requestCamera;
  final Future<bool> Function()? requestNotifications;

  @override
  State<OnboardingScreen> createState() =>
      _OnboardingScreenState();
}

class _OnboardingScreenState
    extends State<OnboardingScreen> {
  final _controller = PageController();
  int _currentPage = 0;
  bool _busy = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _goToPage(int page) {
    _controller.animateToPage(
      page,
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeInOut,
    );
    setState(() => _currentPage = page);
  }

  void _next() {
    if (_currentPage < _lastPage) {
      _goToPage(_currentPage + 1);
    }
  }

  void _complete() {
    if (_busy) return;
    _busy = true;
    widget.onComplete();
  }

  Future<void> _acceptDisclaimer() async {
    final prefs =
        await SharedPreferences.getInstance();
    await prefs.setBool(
      StorageKeys.disclaimerAccepted,
      true,
    );
    _next();
  }

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final bg = brightness == Brightness.light
        ? AppColors.cream
        : AppColors.darkBackground;
    final textColor = brightness == Brightness.light
        ? AppColors.charcoal
        : AppColors.lightCharcoal;
    final mutedColor = brightness == Brightness.light
        ? AppColors.muted
        : AppColors.darkMuted;

    return Scaffold(
      key: const Key('onboarding_screen'),
      backgroundColor: bg,
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: PageView.builder(
                controller: _controller,
                physics:
                    const NeverScrollableScrollPhysics(),
                itemCount: _pages.length,
                itemBuilder: (_, i) => _buildPage(
                  _pages[i],
                  textColor,
                  mutedColor,
                ),
              ),
            ),
            _buildDots(),
            _buildButtons(textColor),
            const SizedBox(height: 24),
          ],
        ),
      ),
    );
  }

  Widget _buildPage(
    _PageData data,
    Color textColor,
    Color mutedColor,
  ) {
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: 32,
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(data.icon, size: 72, color: data.iconColor),
          const SizedBox(height: 32),
          GlassContainer(
            padding: const EdgeInsets.all(24),
            child: Column(
              children: [
                Text(
                  data.title,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.bold,
                    color: textColor,
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  data.description,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 15,
                    height: 1.5,
                    color: mutedColor,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDots() {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 16),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: List.generate(_pages.length, (i) {
          final active = i == _currentPage;
          return AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            margin: const EdgeInsets.symmetric(
              horizontal: 4,
            ),
            width: active ? 24 : 8,
            height: 8,
            decoration: BoxDecoration(
              color: active
                  ? AppColors.sage
                  : AppColors.sage.withValues(
                      alpha: 0.3,
                    ),
              borderRadius: BorderRadius.circular(4),
            ),
          );
        }),
      ),
    );
  }

  Widget _buildButtons(Color textColor) {
    // Page 2 (disclaimer): I Agree only.
    if (_currentPage == _disclaimerPage) {
      return _primaryButton(
        'I Agree',
        _acceptDisclaimer,
      );
    }

    // Last page: Get Started + Enable Notifications.
    if (_currentPage == _lastPage) {
      return Column(
        children: [
          _primaryButton(
            'Get Started',
            _busy ? null : _complete,
          ),
          const SizedBox(height: 8),
          _permissionButton(advance: false),
        ],
      );
    }

    // Pages 3-5 (permissions): permission + Skip.
    if (_currentPage > _disclaimerPage &&
        _currentPage < _lastPage) {
      return Column(
        children: [
          _permissionButton(),
          const SizedBox(height: 8),
          TextButton(
            onPressed: _next,
            child: Text(
              'Skip',
              style: TextStyle(
                color: textColor,
                fontSize: 15,
              ),
            ),
          ),
        ],
      );
    }

    // Page 1 (Welcome): Next.
    return _primaryButton('Next', _next);
  }

  Widget _primaryButton(
    String label,
    VoidCallback? onPressed,
  ) {
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: 32,
      ),
      child: SizedBox(
        width: double.infinity,
        child: Container(
          decoration: BoxDecoration(
            gradient: AppColors.primaryGradient,
            borderRadius: BorderRadius.circular(14),
          ),
          child: TextButton(
            onPressed: onPressed,
            style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(
                vertical: 14,
              ),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
            ),
            child: Text(
              label,
              style: const TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w600,
                fontSize: 16,
              ),
            ),
          ),
        ),
      ),
    );
  }

  static Future<bool> _defaultRequestCamera() async {
    try {
      final r = await const MethodChannel(
        'com.carpecarb/scanner',
      ).invokeMethod<bool>('requestCameraPermission');
      return r ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<bool>
      _defaultRequestNotifications() async {
    try {
      final r = await const MethodChannel(
        'com.carpecarb/notifications',
      ).invokeMethod<bool>('requestPermission');
      return r ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<void> _requestPermission({
    bool advance = true,
  }) async {
    if (_busy) return;
    _busy = true;
    final fn = switch (_currentPage) {
      2 => widget.requestHealthKit ??
          HealthKitService().requestAuthorization,
      3 => widget.requestCamera ??
          _defaultRequestCamera,
      5 => widget.requestNotifications ??
          _defaultRequestNotifications,
      _ => null,
    };
    if (fn != null) {
      try {
        await fn();
      } catch (_) {
        // Permission denied or unavailable.
      }
    }
    _busy = false;
    if (advance) _next();
  }

  Widget _permissionButton({bool advance = true}) {
    final labels = {
      2: 'Enable HealthKit',
      3: 'Enable Camera',
      4: 'Enable Siri',
      5: 'Enable Notifications',
    };
    final label =
        labels[_currentPage] ?? 'Enable';
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: 32,
      ),
      child: SizedBox(
        width: double.infinity,
        child: OutlinedButton(
          onPressed: () =>
              _requestPermission(advance: advance),
          style: OutlinedButton.styleFrom(
            padding: const EdgeInsets.symmetric(
              vertical: 14,
            ),
            side: const BorderSide(
              color: AppColors.sage,
            ),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
            ),
          ),
          child: Text(
            label,
            style: const TextStyle(
              color: AppColors.sage,
              fontWeight: FontWeight.w600,
              fontSize: 16,
            ),
          ),
        ),
      ),
    );
  }
}
