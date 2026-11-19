import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

import 'package:be_smart_ai/config/model_config.dart';
import 'package:be_smart_ai/models/message.dart';
import 'package:be_smart_ai/providers/chat_provider.dart';
import 'package:be_smart_ai/services/llm_service.dart';
import 'package:be_smart_ai/services/model_manager.dart';

import 'support/app_fakes.dart';

late Directory _tempDir;

/// The adapter as it existed before the stopped flag: five fields, ids 0-4.
class _LegacyMessageAdapter extends TypeAdapter<Message> {
  @override
  final int typeId = 0;

  @override
  Message read(BinaryReader reader) {
    final int numFields = reader.readByte();
    final Map<int, dynamic> fields = <int, dynamic>{
      for (int i = 0; i < numFields; i++) i: reader.read(),
    };
    return Message(
      id: fields[0] as String,
      content: fields[1] as String,
      isUser: fields[2] as bool,
      timestamp: fields[3] as DateTime,
      isStreaming: numFields > 4 ? (fields[4] as bool?) ?? false : false,
    );
  }

  @override
  void write(BinaryWriter writer, Message obj) {
    writer.writeByte(5);
    writer.write(obj.id);
    writer.write(obj.content);
    writer.write(obj.isUser);
    writer.write(obj.timestamp);
    writer.write(obj.isStreaming);
  }
}

ModelManager _gatedManager(LLMService service) => ModelManager.forTesting(
      skipModelVerification: true,
      createService: (_, __, ___) => service,
    );

void main() {
  setUpAll(() async {
    _tempDir = await Directory.systemTemp.createTemp('besmartai_stopped');
    PathProviderPlatform.instance = FakePathProvider(_tempDir.path);
    Hive.init(_tempDir.path);
  });

  tearDownAll(() async {
    await Hive.close();
    try {
      if (await _tempDir.exists()) {
        await _tempDir.delete(recursive: true);
      }
    } on FileSystemException {
      // Windows may still hold a handle briefly; harmless for a temp dir.
    }
  });

  group('stored records', () {
    test('a record written without the stopped field reads as not stopped',
        () async {
      Hive.registerAdapter(_LegacyMessageAdapter(), override: true);
      final legacy = await Hive.openBox<Message>('messages_old');
      await legacy.put(
        'old',
        Message(
          id: 'old',
          content: 'half an answer',
          isUser: false,
          timestamp: DateTime(2026, 1, 1),
        ),
      );
      await legacy.close();

      Hive.registerAdapter(MessageAdapter(), override: true);
      final reopened = await Hive.openBox<Message>('messages_old');
      final Message read = reopened.get('old')!;

      expect(read.content, 'half an answer');
      expect(read.isStreaming, isFalse);
      expect(read.wasStopped, isFalse,
          reason: 'old records predate the flag and must default to false');
      await reopened.close();
    });

    test('the stopped flag round-trips through the current adapter', () async {
      Hive.registerAdapter(MessageAdapter(), override: true);
      final box = await Hive.openBox<Message>('messages_flagged');
      await box.put(
        'flagged',
        Message(
          id: 'flagged',
          content: 'cut short',
          isUser: false,
          timestamp: DateTime(2026, 3, 4),
          wasStopped: true,
        ),
      );
      await box.close();

      final reopened = await Hive.openBox<Message>('messages_flagged');
      final Message read = reopened.get('flagged')!;

      expect(read.content, 'cut short');
      expect(read.wasStopped, isTrue,
          reason: 'the new field must actually be written, not just readable');
      await reopened.close();
    });

    test('field ids 0-4 keep their meaning when read by the old adapter',
        () async {
      Hive.registerAdapter(MessageAdapter(), override: true);
      final box = await Hive.openBox<Message>('messages_new');
      final DateTime timestamp = DateTime(2026, 2, 3, 4, 5);
      await box.put(
        'new',
        Message(
          id: 'new',
          content: 'an answer',
          isUser: false,
          timestamp: timestamp,
          isStreaming: false,
          wasStopped: true,
        ),
      );
      await box.close();

      Hive.registerAdapter(_LegacyMessageAdapter(), override: true);
      final legacyView = await Hive.openBox<Message>('messages_new');
      final Message read = legacyView.get('new')!;

      expect(read.id, 'new');
      expect(read.content, 'an answer');
      expect(read.isUser, isFalse);
      expect(read.timestamp, timestamp);
      expect(read.isStreaming, isFalse);
      await legacyView.close();
    });
  });

  group('chat persistence', () {
    test('a reply stopped mid-stream is stored and flagged', () async {
      final controller = StreamController<String>();
      final manager = _gatedManager(ControlledLLMService(controller));
      await manager.loadModelForTesting(tier: ModelTier.lite);

      final storage = FakeStorageService();
      final provider = ChatProvider(storage: storage, modelManager: manager);
      final sending = provider.sendMessage('question');
      await pumpAsync();

      controller.add('partial answer');
      await pumpAsync();

      await provider.cancelGeneration();
      await sending;

      final stored = storage.persisted
          .firstWhere((Message m) => !m.isUser && m.content == 'partial answer');
      expect(stored.wasStopped, isTrue);
      expect(stored.isStreaming, isFalse);

      final inMemory = provider.messages.last;
      expect(inMemory.content, 'partial answer');
      expect(inMemory.wasStopped, isTrue);
    });

    test('a reply that fails after some text is stored and flagged', () async {
      final controller = StreamController<String>();
      final manager = _gatedManager(ControlledLLMService(controller));
      await manager.loadModelForTesting(tier: ModelTier.lite);

      final storage = FakeStorageService();
      final provider = ChatProvider(storage: storage, modelManager: manager);
      final sending = provider.sendMessage('question');
      await pumpAsync();

      controller.add('half');
      await pumpAsync();
      controller.addError(StateError('backend died'));
      await controller.close();
      await sending;

      final stored = storage.persisted
          .firstWhere((Message m) => !m.isUser && m.content == 'half');
      expect(stored.wasStopped, isTrue);
      expect(stored.isStreaming, isFalse);
      // The failure notice itself is a complete reply, not a partial one.
      expect(storage.persisted.last.wasStopped, isFalse);
    });

    test('a completed reply is not flagged', () async {
      final manager =
          _gatedManager(RecordingLLMService(tokens: const ['done']));
      await manager.loadModelForTesting(tier: ModelTier.lite);

      final storage = FakeStorageService();
      final provider = ChatProvider(storage: storage, modelManager: manager);

      await provider.sendMessage('question');

      final stored = storage.persisted.last;
      expect(stored.content, 'done');
      expect(stored.wasStopped, isFalse);
      expect(provider.messages.last.wasStopped, isFalse);
    });
  });
}
