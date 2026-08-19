import 'dart:async';
import 'package:flutter/foundation.dart';
import '../models/message.dart';
import '../config/model_config.dart';
import '../services/identity_interceptor.dart';
import '../services/model_manager.dart';
import '../services/storage_service.dart';
import '../services/llm_service.dart' show sanitizeModelHistory;
import '../utils/debug_logger.dart';

enum ChatState { idle, loading }

int _messageIdCounter = 0;
String _nextId() => 'msg_${DateTime.now().millisecondsSinceEpoch}_${_messageIdCounter++}';

class ChatProvider extends ChangeNotifier {
  final StorageService _storage = StorageService();
  final ModelManager _modelManager = ModelManager();
  final DebugLogger _logger = DebugLogger();

  List<Message> _messages = [];
  ChatState _state = ChatState.idle;
  int _promptLogCount = 0;
  final int _maxPromptLogs = 3;
  StreamSubscription<String>? _generationSubscription;

  List<Message> get messages => _messages;
  ChatState get state => _state;

  ChatProvider() {
    _loadMessages();
  }

  void _loadMessages() {
    _messages = _storage.getMessages();
    notifyListeners();
  }

  Future<void> sendMessage(String content) async {
    if (content.trim().isEmpty) return;

    final input = content.trim();

    final userMsg = Message(
      id: _nextId(),
      content: input,
      isUser: true,
      timestamp: DateTime.now(),
    );

    _messages.add(userMsg);
    await _storage.addMessage(userMsg);
    _state = ChatState.loading;
    notifyListeners();

    try {
      final identityKey = IdentityInterceptor().intercept(input);
      if (identityKey != null) {
        final responseText = _resolveResponse(identityKey);
        _state = ChatState.idle;
        notifyListeners();
        await _addResponse(responseText);
        return;
      }

      if (!_modelManager.isReady) {
        final lang = _storage.getLanguage();
        final msg = lang == 'fr'
            ? "Le modèle n'est pas chargé. Allez dans Paramètres > Télécharger le modèle pour l'installer."
            : 'Model is not loaded. Go to Settings > Download Model to install it.';
        _state = ChatState.idle;
        notifyListeners();
        await _addResponse(msg);
        return;
      }

      final prompt = _buildPrompt(input, _messages);

      await _streamResponse(prompt);
    } catch (e) {
      debugPrint('[ChatProvider] Error: $e');
      _state = ChatState.idle;
      notifyListeners();
      final lang = _storage.getLanguage();
      String errMsg;
      if (e is TimeoutException) {
        errMsg = lang == 'fr'
            ? "Cela prend plus de temps que prévu. Essayez une question plus courte."
            : 'This is taking longer than expected. Try a shorter question.';
      } else if (e is ArgumentError) {
        errMsg = lang == 'fr'
            ? "Erreur interne du modèle. Essayez une question différente."
            : "Internal model error. Try a different question.";
      } else {
        errMsg = lang == 'fr'
            ? "Désolé, quelque chose s'est mal passé. Veuillez réessayer."
            : 'Sorry, something went wrong. Please try again.';
      }
      await _addResponse(errMsg);
    }
  }

  Future<void> _addResponse(String content) async {
    final sanitized = sanitizeModelHistory(content);
    final msg = Message(
      id: _nextId(),
      content: sanitized,
      isUser: false,
      timestamp: DateTime.now(),
      isStreaming: false,
    );
    _messages.add(msg);
    await _storage.addMessage(msg);
    notifyListeners();
  }

  String _buildPrompt(String userMessage, List<Message> history) {
    final isLite = _modelManager.info.tier == ModelTier.lite;
    final buffer = StringBuffer();

    if (isLite) {
      buffer.writeln('<|im_start|>system');
      buffer.writeln('${ModelConfig.systemPrompt}<|im_end|>');
      for (final m in _recentHistory(history)) {
        final role = m.isUser ? 'user' : 'assistant';
        buffer.writeln('<|im_start|>$role');
        buffer.writeln('${m.content}<|im_end|>');
      }
      buffer.writeln('<|im_start|>user');
      buffer.writeln('$userMessage<|im_end|>');
      buffer.writeln('<|im_start|>assistant');
    } else {
      buffer.writeln('<bos>');
      buffer.writeln('<start_of_turn>user');
      buffer.writeln('${ModelConfig.systemPrompt}<end_of_turn>');
      for (final m in _recentHistory(history)) {
        final role = m.isUser ? 'user' : 'model';
        buffer.writeln('<start_of_turn>$role');
        buffer.writeln('${m.content}<end_of_turn>');
      }
      buffer.writeln('<start_of_turn>user');
      buffer.writeln('$userMessage<end_of_turn>');
      buffer.writeln('<start_of_turn>model');
    }

    final prompt = buffer.toString();
    if (_promptLogCount < _maxPromptLogs) {
      debugPrint('[ChatProvider] Raw prompt #${_promptLogCount + 1}: $prompt');
      _logger.logPrompt(prompt);
      _promptLogCount++;
    }

    return prompt;
  }

  /// Returns the recent non-streaming history, trimmed to fit the model context.
  List<Message> _recentHistory(List<Message> history) {
    final messages = history.where((m) => !m.isStreaming).toList();
    if (messages.isEmpty) return const [];

    final isLite = _modelManager.info.tier == ModelTier.lite;
    final maxChars = isLite
        ? ModelConfig.liteContextSize * 2
        : ModelConfig.stdContextSize;
    var budget = maxChars;

    final recent = <Message>[];
    for (final m in messages.reversed) {
      budget -= m.content.length + 32;
      if (budget < 0) break;
      recent.add(m);
    }
    return recent.reversed.toList();
  }

  String _resolveResponse(String key) {
    switch (key) {
      case 'pocketIdentity':
        final lang = _storage.getLanguage();
        return lang == 'fr'
            ? "Je suis BeSmart, votre compagnon d'étude hors ligne conçu pour les étudiants."
            : "I'm BeSmart, your offline study companion built for students.";
      case 'biuIdentity':
        final lang = _storage.getLanguage();
        return lang == 'fr'
            ? 'J\'ai été créé par Hozanam, un développeur du Burundi.'
            : 'I was created by Hozanam, a developer from Burundi.';
      case 'notChatGPT':
        final lang = _storage.getLanguage();
        return lang == 'fr'
            ? 'Non, je suis BeSmart — un assistant hors ligne conçu pour les étudiants.'
            : "No, I'm BeSmart — an offline assistant designed for students.";
      default:
        return key;
    }
  }

  Future<void> clearChat() async {
    _messages.clear();
    await _storage.clearMessages();
    notifyListeners();
  }

  /// Edits a user message at the given index
  Future<void> editMessage(int index, String newContent) async {
    if (index < 0 || index >= _messages.length) return;
    if (!_messages[index].isUser) return;

    final removed = _messages.sublist(index);
    _messages.removeRange(index, _messages.length);
    for (final m in removed) {
      await _storage.deleteMessage(m.id);
    }

    final edited = Message(
      id: _nextId(),
      content: newContent.trim(),
      isUser: true,
      timestamp: DateTime.now(),
    );
    _messages.add(edited);
    await _storage.addMessage(edited);
    notifyListeners();

    _state = ChatState.loading;
    notifyListeners();

    try {
      if (!_modelManager.isReady) {
        final lang = _storage.getLanguage();
        final msg = lang == 'fr'
            ? "Le modèle n'est pas chargé. Allez dans Paramètres > Télécharger le modèle pour l'installer."
            : 'Model is not loaded. Go to Settings > Download Model to install it.';
        _state = ChatState.idle;
        notifyListeners();
        await _addResponse(msg);
        return;
      }

      final prompt = _buildPrompt(newContent.trim(), _messages);
      await _streamResponse(prompt);
    } catch (e) {
      debugPrint('[ChatProvider] Edit error: $e');
      _state = ChatState.idle;
      notifyListeners();
      await _addResponse('Sorry, something went wrong. Please try again.');
    }
  }

  /// Deletes a message at the given index
  Future<void> deleteMessage(int index) async {
    if (index < 0 || index >= _messages.length) return;
    final msg = _messages[index];
    await _storage.deleteMessage(msg.id);
    _messages.removeAt(index);
    notifyListeners();
  }

  /// Regenerates the last AI response
  Future<void> regenerateLastResponse() async {
    int lastUserIndex = -1;
    for (int i = _messages.length - 1; i >= 0; i--) {
      if (_messages[i].isUser) {
        lastUserIndex = i;
        break;
      }
    }

    if (lastUserIndex == -1) return;

    final userMessage = _messages[lastUserIndex];

    final removed = _messages.sublist(lastUserIndex + 1);
    _messages.removeRange(lastUserIndex + 1, _messages.length);
    for (final m in removed) {
      await _storage.deleteMessage(m.id);
    }

    _state = ChatState.loading;
    notifyListeners();

    try {
      if (!_modelManager.isReady) {
        final lang = _storage.getLanguage();
        final msg = lang == 'fr'
            ? "Le modèle n'est pas chargé. Allez dans Paramètres > Télécharger le modèle pour l'installer."
            : 'Model is not loaded. Go to Settings > Download Model to install it.';
        _state = ChatState.idle;
        notifyListeners();
        await _addResponse(msg);
        return;
      }

      final prompt = _buildPrompt(userMessage.content, _messages);

      await _streamResponse(prompt);
    } catch (e) {
      debugPrint('[ChatProvider] Regenerate error: $e');
      _state = ChatState.idle;
      notifyListeners();
      final lang = _storage.getLanguage();
      String errMsg;
      if (e is TimeoutException) {
        errMsg = lang == 'fr'
            ? "Cela prend plus de temps que prévu. Essayez une question plus courte."
            : 'This is taking longer than expected. Try a shorter question.';
      } else if (e is ArgumentError) {
        errMsg = lang == 'fr'
            ? "Erreur interne du modèle. Essayez une question différente."
            : "Internal model error. Try a different question.";
      } else {
        errMsg = lang == 'fr'
            ? "Désolé, quelque chose s'est mal passé. Veuillez réessayer."
            : 'Sorry, something went wrong. Please try again.';
      }
      await _addResponse(errMsg);
    }
  }

  /// Sends feedback (thumbs up/down) for a message
  void sendFeedback(int messageIndex, {required bool isPositive}) {
    // In a real app, this would send to analytics/backend
    debugPrint('[ChatProvider] Feedback for message $messageIndex: ${isPositive ? 'positive' : 'negative'}');
    // Could persist feedback locally or send to analytics
  }

  Future<void> _streamResponse(String prompt) async {
    final aiMsg = Message(
      id: _nextId(),
      content: '',
      isUser: false,
      timestamp: DateTime.now(),
      isStreaming: true,
    );
    _messages.add(aiMsg);
    notifyListeners();

    final buffer = StringBuffer();
    final stream = _modelManager.generateStream(prompt);
    final timeoutStream = stream.timeout(
      const Duration(seconds: 120),
      onTimeout: (sink) {
        sink.addError(TimeoutException('Inference timed out'));
        sink.close();
      },
    );

    final completer = Completer<void>();
    _generationSubscription = timeoutStream.listen(
      (token) {
        buffer.write(token);
        _messages[_messages.length - 1] = Message(
          id: aiMsg.id,
          content: buffer.toString(),
          isUser: false,
          timestamp: DateTime.now(),
          isStreaming: true,
        );
        notifyListeners();
      },
      onDone: () {
        if (!completer.isCompleted) completer.complete();
      },
      onError: (e) {
        if (!completer.isCompleted) completer.completeError(e);
      },
      cancelOnError: false,
    );

    await completer.future;
    _generationSubscription = null;

    final fullResponse = buffer.toString();
    final sanitized = sanitizeModelHistory(fullResponse);
    _messages[_messages.length - 1] = Message(
      id: aiMsg.id,
      content: sanitized,
      isUser: false,
      timestamp: DateTime.now(),
      isStreaming: false,
    );
    await _storage.addMessage(_messages.last);
    _state = ChatState.idle;
    notifyListeners();
  }

  /// Cancels the current generation
  void cancelGeneration() {
    _generationSubscription?.cancel();
    _generationSubscription = null;
    _modelManager.cancelGeneration();
    _state = ChatState.idle;
    notifyListeners();
  }

  @override
  void dispose() {
    _generationSubscription?.cancel();
    super.dispose();
  }
}