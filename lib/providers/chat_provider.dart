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
  String? _activeMessageId;
  StringBuffer? _activeBuffer;
  Completer<void>? _activeCompleter;
  int _generationId = 0;
  bool _userCancelled = false;
  bool _disposed = false;

  List<Message> get messages => _messages;
  ChatState get state => _state;

  /// True while a response is being generated, including the short window
  /// before the stream subscription is created.
  bool get isGenerating =>
      _state == ChatState.loading || _activeMessageId != null;

  ChatProvider() {
    _loadMessages();
  }

  void _loadMessages() {
    _messages = _storage.getMessages();
    notifyListeners();
  }

  Future<void> sendMessage(String content) async {
    if (content.trim().isEmpty) return;
    if (isGenerating) return;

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
      await _handleGenerationError(e);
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
    // Cancelling first finalizes/drops the in-flight streaming message so the
    // stream listener can never write into a cleared list.
    if (isGenerating) {
      cancelGeneration();
    }
    _messages.clear();
    await _storage.clearMessages();
    notifyListeners();
  }

  /// Edits a user message at the given index
  Future<void> editMessage(int index, String newContent) async {
    if (index < 0 || index >= _messages.length) return;
    if (!_messages[index].isUser) return;
    if (isGenerating) return;
    if (newContent.trim().isEmpty) return;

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
      await _handleGenerationError(e);
    }
  }

  /// Deletes a message at the given index
  Future<void> deleteMessage(int index) async {
    if (index < 0 || index >= _messages.length) return;
    // An in-flight response may reference the conversation; cancel it first.
    // Cancelling can mutate the list, so re-validate and remove by ID.
    if (isGenerating) {
      cancelGeneration();
      if (index >= _messages.length) return;
    }
    final msg = _messages[index];
    await _storage.deleteMessage(msg.id);
    _messages.removeWhere((m) => m.id == msg.id);
    notifyListeners();
  }

  /// Regenerates the last AI response
  Future<void> regenerateLastResponse() async {
    if (isGenerating) return;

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
      await _handleGenerationError(e);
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
    final generationId = _generationId;
    final buffer = StringBuffer();
    _activeMessageId = aiMsg.id;
    _activeBuffer = buffer;
    _userCancelled = false;
    final completer = Completer<void>();
    _activeCompleter = completer;
    notifyListeners();

    final stream = _modelManager.generateStream(prompt);
    final timeoutStream = stream.timeout(
      const Duration(seconds: 120),
      onTimeout: (sink) {
        sink.addError(TimeoutException('Inference timed out'));
        sink.close();
      },
    );

    _generationSubscription = timeoutStream.listen(
      (token) {
        // Discard tokens from a superseded generation (e.g. after a cancel
        // that allowed a new one to start) so stale output can never corrupt
        // the active buffer or message list.
        if (_generationId != generationId) return;
        buffer.write(token);
        final index = _messages.indexWhere((m) => m.id == aiMsg.id);
        if (index == -1) return;
        _messages[index] = _messages[index].copyWith(
          content: buffer.toString(),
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

    try {
      await completer.future;
    } finally {
      // Only clean up if this is still the active generation. A superseded
      // generation's continuation must not cancel/null the shared fields now
      // owned by a newer generation (e.g. a send issued right after a cancel).
      if (_generationId == generationId) {
        _generationSubscription?.cancel();
        _generationSubscription = null;
        _activeCompleter = null;
      }
    }

    if (_disposed) return;
    if (_generationId == generationId) {
      _finalizeStreamingMessage(persist: true);
      _state = ChatState.idle;
      notifyListeners();
    }
  }

  /// Cancels the current generation, keeping any partial response as a
  /// finished message so the student does not silently lose output.
  void cancelGeneration() {
    _userCancelled = true;
    _generationId++;
    _generationSubscription?.cancel();
    _generationSubscription = null;
    _modelManager.cancelGeneration();
    _finalizeStreamingMessage(persist: true);
    final completer = _activeCompleter;
    if (completer != null && !completer.isCompleted) {
      completer.complete();
    }
    _state = ChatState.idle;
    notifyListeners();
  }

  /// Marks the in-flight streaming message as finished.
  ///
  /// Persists any partial content when [persist] is set; drops the placeholder
  /// entirely when nothing usable was generated. Safe to call multiple times —
  /// only the first call has an effect. Returns true when a message was
  /// finalized.
  bool _finalizeStreamingMessage({required bool persist}) {
    final id = _activeMessageId;
    final buffer = _activeBuffer;
    _activeMessageId = null;
    _activeBuffer = null;
    if (id == null) return false;

    final index = _messages.indexWhere((m) => m.id == id);
    if (index == -1) return false;

    final content = sanitizeModelHistory(buffer?.toString() ?? '');
    if (content.isEmpty) {
      // Nothing useful was generated; remove the placeholder.
      _messages.removeAt(index);
      if (!_disposed) notifyListeners();
      return false;
    }

    final msg = _messages[index].copyWith(content: content, isStreaming: false);
    _messages[index] = msg;
    if (persist && !_disposed) {
      _storage.addMessage(msg);
    }
    if (!_disposed) notifyListeners();
    return true;
  }

  /// Shared handling for generation failures: keeps any partial output,
  /// resets state, and adds a human-readable error response.
  Future<void> _handleGenerationError(Object e) async {
    if (_userCancelled) return;
    debugPrint('[ChatProvider] Generation error: $e');
    _state = ChatState.idle;
    _finalizeStreamingMessage(persist: true);
    notifyListeners();
    final lang = _storage.getLanguage();
    String errMsg;
    if (e is TimeoutException) {
      errMsg = lang == 'fr'
          ? 'Cela prend plus de temps que prévu. Essayez une question plus courte.'
          : 'This is taking longer than expected. Try a shorter question.';
    } else if (e is ArgumentError) {
      errMsg = lang == 'fr'
          ? 'Erreur interne du modèle. Essayez une question différente.'
          : 'Internal model error. Try a different question.';
    } else {
      errMsg = lang == 'fr'
          ? "Désolé, quelque chose s'est mal passé. Veuillez réessayer."
          : 'Sorry, something went wrong. Please try again.';
    }
    await _addResponse(errMsg);
  }

  @override
  void dispose() {
    _disposed = true;
    _generationSubscription?.cancel();
    final completer = _activeCompleter;
    if (completer != null && !completer.isCompleted) {
      completer.complete();
    }
    super.dispose();
  }
}