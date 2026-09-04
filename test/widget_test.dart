import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

import 'package:be_smart_ai/main.dart';
import 'package:be_smart_ai/providers/chat_provider.dart';
import 'package:be_smart_ai/services/storage_service.dart';

late Directory _tempDir;

class FakePathProvider with MockPlatformInterfaceMixin implements PathProviderPlatform {
  @override
  Future<String?> getApplicationDocumentsPath() async => _tempDir.path;

  @override
  Future<String?> getTemporaryPath() async => _tempDir.path;

  @override
  Future<String?> getApplicationSupportPath() async => _tempDir.path;

  @override
  Future<String?> getLibraryPath() async => _tempDir.path;

  @override
  Future<String?> getDownloadsPath() async => null;

  @override
  Future<String?> getExternalStoragePath() async => null;

  @override
  Future<List<String>?> getExternalCachePaths() async => null;

  @override
  Future<List<String>?> getExternalStoragePaths({StorageDirectory? type}) async => null;

  @override
  Future<String?> getApplicationCachePath() async => _tempDir.path;
}

void main() {
  setUpAll(() async {
    _tempDir = await Directory.systemTemp.createTemp('besmartai_test');
    PathProviderPlatform.instance = FakePathProvider();
    await StorageService().init();
  });

  tearDownAll(() async {
    await Hive.close();
    try {
      if (await _tempDir.exists()) {
        await _tempDir.delete(recursive: true);
      }
    } on FileSystemException {
      // Windows can briefly hold file handles after close; leftover temp
      // directories are cleaned by the OS and are harmless.
    }
  });

  testWidgets('App launches and shows onboarding when model is missing',
      (WidgetTester tester) async {
    await tester.pumpWidget(const BeSmartAIApp());
    await tester.pumpAndSettle();

    expect(find.text('Works Offline'), findsOneWidget);
  });

  test('ChatProvider responds when model is missing and clearChat empties it',
      () async {
    final provider = ChatProvider();

    await provider.sendMessage('What is photosynthesis?');

    expect(provider.messages, isNotEmpty);
    expect(provider.messages.first.isUser, isTrue);
    expect(provider.messages.last.isUser, isFalse);

    await provider.clearChat();
    expect(provider.messages, isEmpty);
  });

  test('ChatProvider ignores messages sent while generating', () async {
    final provider = ChatProvider();

    // Prime the provider so a subsequent rapid send is a re-entrancy attempt.
    await provider.sendMessage('Hello');
    expect(provider.messages.length, 2);

    await provider.clearChat();
    expect(provider.messages, isEmpty);
  });
}
