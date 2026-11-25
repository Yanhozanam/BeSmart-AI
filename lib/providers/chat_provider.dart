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
  final StorageService _storage;
  final ModelManager _modelManager;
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

  /// Incremented whenever the chat is cleared. A write that started under an
  /// older epoch is removed instead of leaving an invisible orphan on disk.
  int _chatEpoch = 0;

  List<Message> get messages => _messages;
  ChatState get state => _state;

  /// True while a response is being generated, including the short window
  /// before the stream subscription is created.
  bool get isGenerating =>
      _state == ChatState.loading || _activeMessageId != null;

  ChatProvider({StorageService? storage, ModelManager? modelManager})
      : _storage = storage ?? StorageService(),
        _modelManager = modelManager ?? ModelManager() {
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

    // Claim the generation slot synchronously, before the first await. The
    // user-message write below suspends, and any sendMessage() that runs in
    // that window must observe isGenerating == true and be rejected.
    _userCancelled = false;
    _state = ChatState.loading;
    final generationId = ++_generationId;
    _messages.add(userMsg);
    notifyListeners();

    // The slot is claimed synchronously. From here until the finally below,
    // the manager must refuse any operation that would replace or remove the
    // live model, including the window before the stream is subscribed.
    _modelManager.beginGeneration();
    try {
      try {
        await _storage.addMessage(userMsg);
      } catch (e) {
        // Keep the turn in memory and let the answer continue. The message is
        // flagged so the UI can offer Retry; storage failure never escapes.
        logDebug('[ChatProvider] Failed to persist user message: $e');
        _markSaveFailed(userMsg.id);
      }

      // A cancel (or a newer generation) may have superseded this one while the
      // write was in flight; it must never touch the newer generation's state.
      if (_generationId != generationId) return;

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
          _state = ChatState.idle;
          notifyListeners();
          await _addResponse(_notReadyMessage());
          return;
        }

        // The user turn is already the last entry in `_messages`; it must be
        // written by _buildPrompt once, not also replayed as history.
        final prompt =
            _buildPrompt(input, _messages.sublist(0, _messages.length - 1));

        await _streamResponse(prompt, generationId: generationId);
      } catch (e) {
        if (_generationId != generationId) return;
        await _handleGenerationError(e, generationId: generationId);
      }
    } finally {
      _modelManager.endGeneration();
    }
  }

  Future<void> _addResponse(String content) async {
    final epoch = _chatEpoch;
    final sanitized = sanitizeModelHistory(content);
    final msg = Message(
      id: _nextId(),
      content: sanitized,
      isUser: false,
      timestamp: DateTime.now(),
      isStreaming: false,
    );
    _messages.add(msg);
    await _persist(msg, epoch: epoch);
    notifyListeners();
  }

  /// Persists [message] unless the chat was cleared while the write was in
  /// flight. The compensating delete keeps storage consistent with the list.
  Future<void> _persist(Message message, {required int epoch}) async {
    try {
      await _storage.addMessage(message);
    } catch (e) {
      logDebug('[ChatProvider] Failed to persist ${message.id}: $e');
      _markSaveFailed(message.id);
      return;
    }
    if (epoch != _chatEpoch) {
      try {
        await _storage.deleteMessage(message.id);
      } catch (e) {
        logDebug('[ChatProvider] Failed to drop superseded write: $e');
      }
    }
  }

  void _markSaveFailed(String id) {
    final index = _messages.indexWhere((m) => m.id == id);
    if (index == -1) return;
    _messages[index] = _messages[index].copyWith(saveFailed: true);
    if (!_disposed) notifyListeners();
  }

  /// Retries the storage write for the message at [index] after a failed
  /// persist. Success clears [Message.saveFailed]; failure keeps it set so the
  /// UI can offer Retry again. Never throws.
  Future<void> retrySave(int index) async {
    if (index < 0 || index >= _messages.length) return;
    final message = _messages[index];
    if (!message.saveFailed) return;
    try {
      await _storage.addMessage(message);
      final current = _messages.indexWhere((m) => m.id == message.id);
      if (current == -1) return;
      _messages[current] = _messages[current].copyWith(saveFailed: false);
      if (!_disposed) notifyListeners();
    } catch (e) {
      logDebug('[ChatProvider] Retry save failed for ${message.id}: $e');
      // Keep the flag set; the caller may retry again.
    }
  }

  /// Sends the user turn "Continue" when the last message is an assistant
  /// reply that was stopped. Uses the normal send path, including its busy
  /// slot, so it is refused while another answer is generating.
  Future<void> continueResponse() async {
    if (_messages.isEmpty) return;
    final last = _messages.last;
    if (last.isUser || !last.wasStopped) return;
    await sendMessage('Continue');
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
      logDebug('[ChatProvider] Raw prompt #${_promptLogCount + 1}: $prompt');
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

  /// What to say when nothing can answer yet.
  ///
  /// While the startup load is running, telling the student to download the
  /// model would be wrong: the file may already be installing or loading.
  String _notReadyMessage() {
    final lang = _storage.getLanguage();
    if (_modelManager.info.status == ModelStatus.notLoaded) {
      return lang == 'fr'
          ? 'Le modèle est encore en cours de chargement. Patientez un instant, puis réessayez.'
          : 'The AI model is still loading. Wait a moment, then try again.';
    }
    return lang == 'fr'
        ? "Le modèle n'est pas chargé. Allez dans Paramètres > Télécharger le modèle pour l'installer."
        : 'Model is not loaded. Go to Settings > Download Model to install it.';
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
    // Anything already in flight belongs to the conversation being discarded.
    _chatEpoch++;
    // Cancelling first finalizes/drops the in-flight streaming message so the
    // stream listener can never write into a cleared list. It is awaited so
    // the finalize write lands before the box is cleared.
    if (isGenerating) {
      await cancelGeneration();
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

    _userCancelled = false;
    _state = ChatState.loading;
    final generationId = _generationId;
    notifyListeners();

    _modelManager.beginGeneration();
    try {
      try {
        if (!_modelManager.isReady) {
          _state = ChatState.idle;
          notifyListeners();
          await _addResponse(_notReadyMessage());
          return;
        }

        // The edited turn is the last entry in `_messages`; exclude it from the
        // history so it is not written twice.
        final prompt = _buildPrompt(
          newContent.trim(),
          _messages.sublist(0, _messages.length - 1),
        );
        await _streamResponse(prompt);
      } catch (e) {
        await _handleGenerationError(e, generationId: generationId);
      }
    } finally {
      _modelManager.endGeneration();
    }
  }

  /// Deletes a message at the given index
  Future<void> deleteMessage(int index) async {
    if (index < 0 || index >= _messages.length) return;
    // An in-flight response may reference the conversation; cancel it first.
    // Cancelling can mutate the list, so re-validate and remove by ID.
    if (isGenerating) {
      await cancelGeneration();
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

    _userCancelled = false;
    _state = ChatState.loading;
    final generationId = _generationId;
    notifyListeners();

    _modelManager.beginGeneration();
    try {
      try {
        if (!_modelManager.isReady) {
          _state = ChatState.idle;
          notifyListeners();
          await _addResponse(_notReadyMessage());
          return;
        }

        // Everything after the last user turn was removed above, and the turn
        // itself is passed explicitly; history stops before it.
        final prompt = _buildPrompt(
          userMessage.content,
          _messages.sublist(0, lastUserIndex),
        );

        await _streamResponse(prompt);
      } catch (e) {
        await _handleGenerationError(e, generationId: generationId);
      }
    } finally {
      _modelManager.endGeneration();
    }
  }

  /// Sends feedback (thumbs up/down) for a message
  void sendFeedback(int messageIndex, {required bool isPositive}) {
    // In a real app, this would send to analytics/backend
    logDebug('[ChatProvider] Feedback for message $messageIndex: ${isPositive ? 'positive' : 'negative'}');
    // Could persist feedback locally or send to analytics
  }

  Future<void> _streamResponse(String prompt, {int? generationId}) async {
    // `sendMessage` passes the identity it claimed synchronously. Other
    // entry points (edit/regenerate) inherit the current generation.
    final generation = generationId ?? _generationId;
    final aiMsg = Message(
      id: _nextId(),
      content: '',
      isUser: false,
      timestamp: DateTime.now(),
      isStreaming: true,
    );
    _messages.add(aiMsg);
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
        if (_generationId == generation) {
          _modelManager.cancelGeneration();
        }
        sink.addError(TimeoutException('Inference timed out'));
        sink.close();
      },
    );

    _generationSubscription = timeoutStream.listen(
      (token) {
        // Discard tokens from a superseded generation (e.g. after a cancel
        // that allowed a new one to start) so stale output can never corrupt
        // the active buffer or message list.
        if (_generationId != generation) return;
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
      if (_generationId == generation) {
        _generationSubscription?.cancel();
        _generationSubscription = null;
        _activeCompleter = null;
        // Every generation that finishes — by success or by error — clears
        // the cancel latch so it cannot leak into the next one.
        _userCancelled = false;
      }
    }

    if (_disposed) return;
    if (_generationId == generation) {
      // Awaited: the generation is not complete until the finalized message is
      // durably written. A storage failure propagates to the caller's error
      // handling rather than becoming an unhandled async error.
      await _finalizeStreamingMessage(persist: true);
      _state = ChatState.idle;
      notifyListeners();
    }
  }

  /// Cancels the current generation, keeping any partial response as a
  /// finished message so the student does not silently lose output.
  ///
  /// Returns only after the partial response's persistence attempt completes,
  /// so callers such as [clearChat] can rely on write ordering.
  Future<void> cancelGeneration() async {
    // Capture what this cancel owns before suspending. A newer generation can
    // claim these fields while the finalize write is in flight, and it must
    // not be completed or reset by an older cancel.
    final cancelledGeneration = _generationId;
    final completer = _activeCompleter;

    _userCancelled = true;
    _generationId++;
    _generationSubscription?.cancel();
    _generationSubscription = null;
    _modelManager.cancelGeneration();
    try {
      await _finalizeStreamingMessage(persist: true, stopped: true);
    } catch (e) {
      // Cancellation must still complete. The failure is reported rather than
      // lost; the in-memory message already holds the partial text.
      logDebug('[ChatProvider] Failed to persist cancelled response: $e');
    }
    if (identical(_activeCompleter, completer)) {
      _activeCompleter = null;
    }
    if (completer != null && !completer.isCompleted) {
      completer.complete();
    }
    // Only return the UI to idle if nothing newer has taken over.
    if (_generationId == cancelledGeneration + 1) {
      _userCancelled = false;
      _state = ChatState.idle;
      notifyListeners();
    }
  }

  /// Marks the in-flight streaming message as finished.
  ///
  /// Persists any partial content when [persist] is set; drops the placeholder
  /// entirely when nothing usable was generated. Safe to call multiple times —
  /// only the first call has an effect. Returns true when a message was
  /// finalized. When the write fails the exception propagates to the caller so
  /// the existing error path reports it.
  /// [stopped] marks the reply as cut short, so a reloaded chat can show that
  /// the text is partial rather than a finished answer.
  Future<bool> _finalizeStreamingMessage({
    required bool persist,
    bool stopped = false,
  }) async {
    final epoch = _chatEpoch;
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

    final msg = _messages[index].copyWith(
      content: content,
      isStreaming: false,
      wasStopped: stopped,
    );
    _messages[index] = msg;
    if (persist && !_disposed) {
      await _persist(msg, epoch: epoch);
    }
    if (!_disposed) notifyListeners();
    return true;
  }

  /// Shared handling for generation failures: keeps any partial output,
  /// resets state, and adds a human-readable error response.
  Future<void> _handleGenerationError(Object e, {int? generationId}) async {
    // A newer generation (or a cancel) owns the state now; this failure must
    // not touch it.
    if (generationId != null && _generationId != generationId) return;
    if (_userCancelled) {
      // Cancellation already finalized this generation. Clear the latch and
      // make sure the UI never stays on 'loading' because of it.
      _userCancelled = false;
      _state = ChatState.idle;
      notifyListeners();
      return;
    }
    logDebug('[ChatProvider] Generation error: $e');
    _state = ChatState.idle;
    try {
      await _finalizeStreamingMessage(persist: true, stopped: true);
    } catch (finalizeError) {
      logDebug(
          '[ChatProvider] Failed to persist partial response: $finalizeError');
    }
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
    _generationId++;
    _generationSubscription?.cancel();
    _generationSubscription = null;
    _modelManager.cancelGeneration();
    final completer = _activeCompleter;
    _activeCompleter = null;
    if (completer != null && !completer.isCompleted) {
      completer.complete();
    }
    super.dispose();
  }
}