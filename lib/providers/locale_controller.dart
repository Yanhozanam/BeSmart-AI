import 'package:flutter/material.dart';

import '../services/storage_service.dart';

/// Owns the app locale and pushes it into the widget tree.
///
/// Backed by the persisted [StorageService] language and notifying listeners
/// on every change, so the `MaterialApp` can rebuild itself immediately instead
/// of waiting for the next start.
class LocaleController extends ChangeNotifier {
  LocaleController({StorageService? storage}) : _storage = storage ?? StorageService() {
    _language = _storage.getLanguage();
  }

  final StorageService _storage;
  late String _language;

  String get language => _language;

  Locale get locale => Locale(_language);

  /// Switches the app language and persists it. Notifies listeners before the
  /// (awaited) storage write so the UI rebuilds even if storage lags.
  Future<void> setLanguage(String language) async {
    _language = language;
    notifyListeners();
    await _storage.setLanguage(language);
  }
}
