import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import '../utils/input_validation.dart';
import '../utils/user_facing_exception.dart';
import '../utils/weight_parser.dart';
import 'lookup_api.dart';

class PerplexityFirebaseService {
  PerplexityFirebaseService({DateTime Function()? clock})
      : _clock = clock ?? DateTime.now;

  final DateTime Function() _clock;

  // Rate limiting to prevent UI-level spamming
  DateTime? _lastRequestTime;
  static const Duration _minRequestInterval =
      Duration(milliseconds: 1500);

  final HttpClient _http = HttpClient()
    ..connectionTimeout =
        const Duration(seconds: 60)
    ..idleTimeout = const Duration(seconds: 30);

  static const String _functionUrl =
      'https://us-central1-carpecarb.cloudfunctions.net/getMultipleCarbCounts';

  /// Looks up one or more food items via the Firebase Cloud Function.
  /// Throws [DailyLimitReachedException] when the server refuses a free
  /// user's lookup for today, and [UserFacingException] for other failures.
  /// Uses direct HTTPS REST call to avoid Firebase Functions SDK AOT crash
  /// (swift_task_switch in HTTPSCallable.call on iOS 12.9.x SDK).
  Future<LookupResult> getMultipleCarbCounts(String input) async {
    await _enforceRateLimit();

    final validationError = InputValidation.validateFoodInput(input);
    if (validationError != null) {
      throw UserFacingException(validationError);
    }

    // Normalize Unicode (curly apostrophes, smart quotes, etc.) before sending
    // to the API so the Cloud Function receives clean ASCII-safe text.
    final sanitizedInput = InputValidation.sanitizeForApi(input);

    // Extract a leading weight specification (e.g. "150g chicken breast" →
    // weight "150 g") so the server can return pre-scaled nutrition values.
    final parsedWeight = parseWeight(sanitizedInput);

    // Get the current user's ID token for authentication
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      throw UserFacingException('Authentication error. Please restart the app.');
    }

    String idToken;
    try {
      idToken = await user.getIdToken() ?? '';
    } catch (e) {
      if (kDebugMode) debugPrint('Failed to get ID token: $e');
      throw UserFacingException('Authentication error. Please restart the app.');
    }

    if (idToken.isEmpty) {
      throw UserFacingException('Authentication error. Please restart the app.');
    }

    final body = jsonEncode({
      'data': lookupRequestData(
        sanitizedInput,
        tzOffsetMinutes: DateTime.now().timeZoneOffset.inMinutes,
        weight: parsedWeight?.weightString,
      ),
    });

    try {
      final request =
          await _http.postUrl(Uri.parse(_functionUrl));
      request.headers.set(
        'Content-Type',
        'application/json; charset=utf-8',
      );
      request.headers.set(
        'Authorization',
        'Bearer $idToken',
      );
      request.add(utf8.encode(body));

      final response = await request
          .close()
          .timeout(const Duration(seconds: 60));
      final responseBody =
          await response.transform(utf8.decoder).join();

      if (kDebugMode) {
        debugPrint(
          'Cloud Function HTTP ${response.statusCode}',
        );
      }

      if (response.statusCode != 200) {
        if (kDebugMode) {
          debugPrint(
            'Cloud Function error body: $responseBody',
          );
        }
        throw parseCallableError(
          response.statusCode,
          responseBody,
        );
      }

      return parseLookupResponse(responseBody);
    } on UserFacingException {
      rethrow;
    } on TimeoutException {
      throw UserFacingException(
        'Request timed out. Please try again.',
      );
    } on SocketException {
      throw UserFacingException(
        'Network error. Please check your connection.',
      );
    } on HandshakeException {
      throw UserFacingException(
        'Secure connection failed. Please try again.',
      );
    } catch (e) {
      if (kDebugMode) debugPrint('PerplexityFirebaseService error: $e');
      throw UserFacingException(
        'Something went wrong. Please try again.',
      );
    }
  }

  /// Enforces rate limiting between API requests
  Future<void> _enforceRateLimit() async {
    if (_lastRequestTime != null) {
      final elapsed =
          _clock().difference(_lastRequestTime!);
      if (elapsed < _minRequestInterval) {
        await Future.delayed(
          _minRequestInterval - elapsed,
        );
      }
    }
    _lastRequestTime = _clock();
  }
}
