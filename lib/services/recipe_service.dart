import 'dart:convert';
import 'dart:io';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';

import '../models/food_item.dart';
import '../models/server_quota.dart';
import '../models/serving_info.dart';
import '../utils/input_validation.dart';
import '../utils/user_facing_exception.dart';
import 'lookup_api.dart';

// ---------------------------------------------------------------------------
// Data classes
// ---------------------------------------------------------------------------

class RecipeYield {
  const RecipeYield({
    required this.amount,
    required this.unit,
    this.gramsPerServing,
  });

  final double amount;
  final String unit;
  final double? gramsPerServing;

  static RecipeYield fromJson(Object? json) {
    if (json is! Map) {
      throw const UserFacingException('Invalid recipe response. Please try again.');
    }
    final amount = json['amount'];
    final unit = json['unit'];
    if (amount is! num || unit is! String) {
      throw const UserFacingException('Invalid recipe response. Please try again.');
    }
    final gps = json['gramsPerServing'];
    return RecipeYield(
      amount: amount.toDouble(),
      unit: unit,
      gramsPerServing: gps is num ? gps.toDouble() : null,
    );
  }
}

class RecipeIngredient {
  const RecipeIngredient({
    required this.name,
    required this.carbs,
    this.protein,
    this.fat,
    this.fiber,
    this.calories,
  });

  final String name;
  final double carbs;
  final double? protein;
  final double? fat;
  final double? fiber;
  final double? calories;

  static RecipeIngredient fromJson(Object? json) {
    if (json is! Map) {
      throw const UserFacingException('Invalid recipe response. Please try again.');
    }
    final name = json['name'];
    final carbs = json['carbs'];
    if (name is! String || carbs is! num) {
      throw const UserFacingException('Invalid recipe response. Please try again.');
    }
    double? opt(Object? v) => v is num ? v.toDouble() : null;
    return RecipeIngredient(
      name: name,
      carbs: carbs.toDouble(),
      protein: opt(json['protein']),
      fat: opt(json['fat']),
      fiber: opt(json['fiber']),
      calories: opt(json['calories']),
    );
  }
}

class RecipeResult {
  const RecipeResult({
    required this.name,
    required this.totalYield,
    required this.perServing,
    required this.ingredients,
    required this.citations,
    this.quota,
  });

  final String name;
  final RecipeYield totalYield;
  final Nutrients perServing;
  final List<RecipeIngredient> ingredients;
  final List<String> citations;
  final ServerQuota? quota;

  /// Parses the full 200 response body from the analyzeRecipe callable.
  /// Throws [UserFacingException] on any parse error.
  static RecipeResult fromJson(Object? json) {
    final Map? root = json is Map ? json : null;
    if (root == null) {
      throw const UserFacingException('Invalid recipe response. Please try again.');
    }
    // The callable wrapper puts the payload under 'result' (or 'data').
    final result = root['result'] ?? root['data'];
    if (result is! Map) {
      throw const UserFacingException('Invalid recipe response. Please try again.');
    }

    final name = result['name'];
    if (name is! String || name.isEmpty) {
      throw const UserFacingException('Invalid recipe response. Please try again.');
    }

    final perServingRaw = result['perServing'];
    final perServing = Nutrients.fromJson(perServingRaw);
    if (perServing == null) {
      throw const UserFacingException('Invalid recipe response. Please try again.');
    }

    final totalYield = RecipeYield.fromJson(result['totalYield']);

    final ingredientsRaw = result['ingredients'];
    final ingredients = ingredientsRaw is List
        ? ingredientsRaw.map((e) => RecipeIngredient.fromJson(e)).toList()
        : <RecipeIngredient>[];

    final citationsRaw = result['citations'];
    final citations = citationsRaw is List
        ? citationsRaw.whereType<String>().toList()
        : <String>[];

    return RecipeResult(
      name: name,
      totalYield: totalYield,
      perServing: perServing,
      ingredients: ingredients,
      citations: citations,
      quota: ServerQuota.fromJson(result['quota']),
    );
  }

  /// Creates a [FoodItem] from this result.
  FoodItem toFoodItem({DateTime? now}) {
    final loggedAt = now ?? DateTime.now();
    final details =
        'Recipe analysis: $name. ${totalYield.amount} ${totalYield.unit}. '
        'Per serving based on ${ingredients.length} ingredients.';
    return FoodItem(
      name: name,
      carbs: perServing.carbs,
      protein: perServing.protein,
      fat: perServing.fat,
      fiber: perServing.fiber,
      calories: perServing.calories,
      details: details,
      citations: citations,
      loggedAt: loggedAt,
      serving: ServingInfo.recipe(
        base: perServing,
        gramsPerServing: totalYield.gramsPerServing,
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Service
// ---------------------------------------------------------------------------

class RecipeService {
  static const String _functionUrl =
      'https://us-central1-carpecarb.cloudfunctions.net/analyzeRecipe';

  /// Validates [recipeText], calls the Cloud Function, and returns a
  /// [RecipeResult].  Throws [UserFacingException] (or a subclass) on any
  /// problem the UI should display.
  Future<RecipeResult> analyzeRecipe(String recipeText) async {
    final validationError = InputValidation.validateRecipeInput(recipeText);
    if (validationError != null) {
      throw UserFacingException(validationError);
    }

    final sanitized = InputValidation.sanitizeRecipeForApi(recipeText);

    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      throw const UserFacingException('Authentication error. Please restart the app.');
    }

    String idToken;
    try {
      idToken = await user.getIdToken() ?? '';
    } catch (e) {
      if (kDebugMode) debugPrint('RecipeService: failed to get ID token: $e');
      throw const UserFacingException('Authentication error. Please restart the app.');
    }

    if (idToken.isEmpty) {
      throw const UserFacingException('Authentication error. Please restart the app.');
    }

    final body = jsonEncode({
      'data': {
        'recipe': sanitized,
        'tzOffsetMinutes': DateTime.now().timeZoneOffset.inMinutes,
      },
    });

    try {
      final client = HttpClient();
      client.connectionTimeout = const Duration(seconds: 60);
      try {
        final request = await client.postUrl(Uri.parse(_functionUrl));
        request.headers.set('Content-Type', 'application/json');
        request.headers.set('Authorization', 'Bearer $idToken');
        request.write(body);

        final response =
            await request.close().timeout(const Duration(seconds: 90));
        final responseBody = await response.transform(utf8.decoder).join();

        if (kDebugMode) {
          debugPrint('RecipeService HTTP ${response.statusCode}');
        }

        if (response.statusCode != 200) {
          if (kDebugMode) debugPrint('RecipeService error body: $responseBody');
          throw parseCallableError(response.statusCode, responseBody);
        }

        final decoded = jsonDecode(responseBody);
        return RecipeResult.fromJson(decoded);
      } finally {
        client.close();
      }
    } on UserFacingException {
      rethrow;
    } on SocketException {
      throw const UserFacingException('Network error. Please check your connection.');
    } catch (e) {
      if (kDebugMode) debugPrint('RecipeService error: $e');
      throw const UserFacingException('Network error. Please check your connection.');
    }
  }
}
