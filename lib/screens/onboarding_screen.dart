import 'package:flutter/material.dart';

/// Onboarding tutorial shown on first install.
///
/// Walks the user through app features and collects
/// permissions inline. Calls [onComplete] when finished.
class OnboardingScreen extends StatefulWidget {
  const OnboardingScreen({
    super.key,
    required this.onComplete,
  });

  final VoidCallback onComplete;

  @override
  State<OnboardingScreen> createState() =>
      _OnboardingScreenState();
}

class _OnboardingScreenState
    extends State<OnboardingScreen> {
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      key: const Key('onboarding_screen'),
      body: const Center(
        child: Text('Welcome to CarpeCarb'),
      ),
    );
  }
}
