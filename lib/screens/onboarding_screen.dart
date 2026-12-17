import 'package:flutter/material.dart';

import '../config/app_colors.dart';
import '../services/health_kit_service.dart';
import '../widgets/glass_container.dart';

/// Data for one onboarding page.
class _PageData {
  const _PageData({
    required this.title,
    required this.description,
    this.icon,
    this.iconColor,
  });

  final IconData? icon;
  final Color? iconColor;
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
        'Just describe what you eat in plain English '
        'and get instant nutrition info.',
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
    title: 'Before You Start',
    description:
        'CarpeCarb provides general nutrition '
        'information for reference purposes only.'
        '\n\n'
        'The carbohydrate and nutrition data shown '
        'in this app is not medical advice and '
        'should not be used to make medical or '
        'dietary decisions.'
        '\n\n'
        'To look up nutrition, CarpeCarb sends the '
        'food you type to Perplexity, a third-party '
        'AI service. Only the food description is '
        'sent \u2014 never your name, your contact '
        'details, or your Apple Health data.'
        '\n\n'
        'Always consult a qualified healthcare '
        'professional before making changes to your '
        'diet, especially if you have diabetes, a '
        'metabolic condition, or any other health '
        'concern.',
  ),
];

/// Index of the last page.
const _lastPage = 2;

/// Index of the user agreement page.
const _agreementPage = 2;

/// Onboarding tutorial shown on first install.
///
/// Walks the user through app features, collects
/// HealthKit permission, and presents the user
/// agreement. Calls [onComplete] when the user taps
/// "I Agree", and [onDecline] on "Not Now".
class OnboardingScreen extends StatefulWidget {
  const OnboardingScreen({
    super.key,
    required this.onComplete,
    this.onDecline,
    this.requestHealthKit,
  });

  final VoidCallback onComplete;

  /// Called when the user taps "Not Now" on the
  /// agreement page.
  final VoidCallback? onDecline;

  /// Injectable permission function for testing.
  final Future<bool> Function()? requestHealthKit;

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

  void _decline() {
    if (_busy) return;
    _busy = true;
    (widget.onDecline ?? widget.onComplete)();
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
    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(
        horizontal: 32,
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const SizedBox(height: 48),
          if (data.icon != null)
            Icon(
              data.icon,
              size: 72,
              color: data.iconColor,
            ),
          if (data.icon != null)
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
          const SizedBox(height: 48),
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
    // Agreement page: I Agree + Not Now.
    if (_currentPage == _agreementPage) {
      return Column(
        children: [
          _primaryButton(
            'I Agree',
            _busy ? null : _complete,
          ),
          const SizedBox(height: 8),
          TextButton(
            onPressed: _busy ? null : _decline,
            child: Text(
              'Not Now',
              style: TextStyle(
                color: textColor,
                fontSize: 15,
              ),
            ),
          ),
        ],
      );
    }

    // HealthKit page: Enable HealthKit + Skip.
    if (_currentPage == 1) {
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

    // Page 0 (Welcome): Next.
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

  Future<void> _requestPermission() async {
    if (_busy) return;
    _busy = true;
    final fn = widget.requestHealthKit ??
        HealthKitService().requestAuthorization;
    try {
      await fn();
    } catch (_) {
      // Permission denied or unavailable.
    }
    _busy = false;
    _next();
  }

  Widget _permissionButton() {
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: 32,
      ),
      child: SizedBox(
        width: double.infinity,
        child: OutlinedButton(
          onPressed: _requestPermission,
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
          child: const Text(
            'Enable HealthKit',
            style: TextStyle(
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
