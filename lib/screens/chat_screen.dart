import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../theme/app_tokens.dart';
import '../config/model_config.dart';
import '../l10n/app_localizations.dart';
import '../providers/chat_provider.dart';
import '../providers/model_provider.dart';
import '../services/model_service.dart';
import '../widgets/message_bubble.dart';
import '../widgets/app_header.dart';
import '../widgets/pip.dart';
import '../widgets/composer.dart';
import '../widgets/empty_chat.dart';
import '../widgets/model_banner.dart';
import 'download_screen.dart';
import 'settings_screen.dart';
import '../widgets/clear_chat_dialog.dart';

class ChatScreen extends StatefulWidget {
  const ChatScreen({super.key});

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  final TextEditingController _controller = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  final FocusNode _focusNode = FocusNode();
  late ChatProvider _provider;
  bool _userScrolledUp = false;

  @override
  void initState() {
    super.initState();
    _provider = context.read<ChatProvider>();
    _provider.addListener(_onProviderChange);
    _controller.addListener(_onTextChanged);
    _scrollController.addListener(_onScroll);
  }

  @override
  void dispose() {
    _provider.removeListener(_onProviderChange);
    _controller.removeListener(_onTextChanged);
    _scrollController.removeListener(_onScroll);
    _controller.dispose();
    _scrollController.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scrollController.hasClients) return;
    final maxScroll = _scrollController.position.maxScrollExtent;
    final currentScroll = _scrollController.position.pixels;
    _userScrolledUp = (maxScroll - currentScroll) > 100;
  }

  void _onProviderChange() {
    if (_provider.messages.isNotEmpty && !_userScrolledUp) {
      _scrollToBottom();
    }
  }

  void _onTextChanged() {
    setState(() {});
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOut,
        );
      }
    });
  }

  /// The message being edited. Nothing is changed until Send.
  String? _editingId;

  void _onSend() {
    final text = _controller.text.trim();
    if (text.isEmpty || _provider.isGenerating) return;
    _controller.clear();
    _focusNode.unfocus();
    final editingId = _editingId;
    if (editingId != null) {
      setState(() => _editingId = null);
      final index = _provider.messages.indexWhere((m) => m.id == editingId);
      if (index >= 0) {
        _provider.editMessage(index, text);
        return;
      }
    }
    _provider.sendMessage(text);
  }

  void _cancelEdit() {
    _controller.clear();
    setState(() => _editingId = null);
  }

  void _onNewChat() {
    // Starting over deletes the history, so ask first.
    if (_provider.messages.isEmpty) return;
    _confirmClearChat();
  }

  void _confirmClearChat() {
    final l10n = AppLocalizations.of(context)!;
    showClearChatDialog(
      context,
      title: l10n.chatClearChat,
      message: l10n.chatClearChatMessage,
      onConfirm: () => _provider.clearChat(),
    );
  }

  void _onSuggestionTap(String prompt) {
    _controller.text = prompt;
    _controller.selection = TextSelection.fromPosition(
      TextPosition(offset: prompt.length),
    );
    _focusNode.requestFocus();
  }

  String _getGreeting(BuildContext context) {
    final hour = DateTime.now().hour;
    if (hour < 12) return AppLocalizations.of(context)!.chatGreetingMorning;
    if (hour < 17) return AppLocalizations.of(context)!.chatGreetingAfternoon;
    return AppLocalizations.of(context)!.chatGreetingEvening;
  }

  PreferredSizeWidget _buildHeader(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final model = context.watch<ModelProvider>();
    final ready = model.currentModel.status == ModelStatus.ready;
    return AppHeader(
      title: l10n.chatTitle,
      status: ready
          ? l10n.chatStatusOffline(
              model.currentTier == ModelTier.lite ? 'Lite' : 'Standard',
            )
          : l10n.chatStatusNotReady,
      ready: ready,
      onMenu: () {
        Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => const SettingsScreen()),
        );
      },
      onMore: () => _showChatMenu(context),
    );
  }

  void _showChatMenu(BuildContext context) {
              showModalBottomSheet(
                context: context,
                backgroundColor: AppTokens.cSurface,
                shape: const RoundedRectangleBorder(
                  borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
                ),
                builder: (ctx) => SafeArea(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          AppLocalizations.of(context)!.chatMenu,
                          style: const TextStyle(
                            color: AppTokens.cText,
                            fontSize: 18,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const SizedBox(height: 8),
                        ListTile(
                          leading: const Icon(Icons.add_rounded,
                              color: AppTokens.cAccent, size: 20),
                          title: Text(AppLocalizations.of(context)!.chatNewChat,
                              style: const TextStyle(
                                  color: AppTokens.cText, fontSize: 15)),
                          dense: true,
                          onTap: () {
                            Navigator.pop(ctx);
                            _onNewChat();
                          },
                        ),
                        ListTile(
                          leading: const Icon(Icons.settings_rounded,
                              color: AppTokens.cTextMuted, size: 20),
                          title: Text(
                              AppLocalizations.of(context)!.chatMenuSettings,
                              style: const TextStyle(
                                  color: AppTokens.cText, fontSize: 15)),
                          dense: true,
                          onTap: () {
                            Navigator.pop(ctx);
                            Navigator.push(
                              context,
                              MaterialPageRoute(
                                  builder: (_) => const SettingsScreen()),
                            );
                          },
                        ),
                        ListTile(
                          leading: const Icon(Icons.delete_outline_rounded,
                              color: AppTokens.cDanger, size: 20),
                          title: Text(
                              AppLocalizations.of(context)!.chatClearChat,
                              style: const TextStyle(
                                  color: AppTokens.cDanger, fontSize: 15)),
                          dense: true,
                          onTap: () {
                            Navigator.pop(ctx);
                            _confirmClearChat();
                          },
                        ),
                      ],
                    ),
                  ),
                ),
              );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTokens.cBg,
      appBar: _buildHeader(context),
      body: Column(
        children: [
          // No "not downloaded" banner while the model is only still loading.
          ValueListenableBuilder<bool>(
            valueListenable: context.read<ModelProvider>().loading,
            builder: (context, loadingModel, _) =>
                loadingModel ? const SizedBox.shrink() : _buildBanner(),
          ),
          Expanded(
            child: Consumer<ChatProvider>(
              builder: (context, provider, _) {
                final messages = provider.messages;
                final isLoading = provider.state == ChatState.loading;
                final hasStreamingMessage =
                    messages.isNotEmpty && messages.last.isStreaming;
                if (messages.isEmpty) {
                  return _buildLandingScreen();
                }
                return Stack(
                  children: [
                    ListView.builder(
                      controller: _scrollController,
                      padding: const EdgeInsets.only(top: 8, bottom: 8),
                      itemCount: messages.length +
                          (isLoading && !hasStreamingMessage ? 1 : 0),
                      itemBuilder: (context, index) {
                        if (index < messages.length) {
                          final msg = messages[index];
                          final isLast = index == messages.length - 1;
                          final isLastReply =
                              isLast && !msg.isUser && !provider.isGenerating;
                          return MessageBubble(
                            message: msg,
                            onRegenerate: isLastReply
                                ? () => _provider.regenerateLastResponse()
                                : null,
                            onContinue: isLastReply && msg.wasStopped
                                ? () => _provider.continueResponse()
                                : null,
                            onRetrySave: msg.saveFailed
                                ? () => _provider.retrySave(index)
                                : null,
                            onEdit: msg.isUser
                                ? () {
                                    setState(() => _editingId = msg.id);
                                    _controller.text = msg.content;
                                    _controller.selection =
                                        TextSelection.fromPosition(
                                      TextPosition(offset: msg.content.length),
                                    );
                                    _focusNode.requestFocus();
                                  }
                                : null,
                            onDelete: msg.isUser
                                ? () => _provider.deleteMessage(index)
                                : null,
                          );
                        }
                        return const Padding(
                          padding: EdgeInsets.all(16),
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: Pip(state: PipState.thinking),
                          ),
                        );
                      },
                    ),
                  ],
                );
              },
            ),
          ),
          _buildInputBar(),
        ],
      ),
    );
  }

  Widget _buildBanner() {
    return Consumer<ModelProvider>(
      builder: (context, models, _) {
        final l10n = AppLocalizations.of(context)!;
        void openDownload() {
          Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => const DownloadScreen()),
          );
        }

        switch (models.currentModel.status) {
          case ModelStatus.error:
          case ModelStatus.loadFailed:
          case ModelStatus.corrupted:
          case ModelStatus.unverified:
            return ModelBanner(
              icon: Icons.error_outline,
              title: l10n.chatModelError,
              message: l10n.chatModelErrorMessage,
              actionLabel: l10n.chatModelErrorAction,
              onAction: openDownload,
            );
          case ModelStatus.missing:
          case ModelStatus.notLoaded:
            return ModelBanner(
              icon: Icons.cloud_download_rounded,
              title: l10n.chatModelNotDownloaded,
              message: l10n.chatModelNotDownloadedMessage,
              actionLabel: l10n.chatModelDownloadAction,
              onAction: openDownload,
            );
          case ModelStatus.downloading:
            return ModelBanner(
              icon: Icons.downloading_rounded,
              title: l10n.chatModelDownloading(
                (models.currentModel.progress * 100).toStringAsFixed(0),
                models.currentTier == ModelTier.lite ? 'Lite' : 'Standard',
              ),
            );
          case ModelStatus.ready:
            return const SizedBox.shrink();
        }
      },
    );
  }

  Widget _buildLandingScreen() {
    final l10n = AppLocalizations.of(context)!;
    return EmptyChat(
      greeting: _getGreeting(context),
      subtitle: l10n.chatHowCanIHelp,
      onPick: _onSuggestionTap,
      suggestions: [
        Suggestion(Icons.lightbulb_outline_rounded,
            l10n.chatSuggestionExplainConcept, l10n.chatSuggestionExplainPrompt),
        Suggestion(Icons.summarize_rounded, l10n.chatSuggestionSummarize,
            l10n.chatSuggestionSummarizePrompt),
        Suggestion(Icons.quiz_rounded, l10n.chatSuggestionQuiz,
            l10n.chatSuggestionQuizPrompt),
        Suggestion(Icons.edit_note_rounded, l10n.chatSuggestionHelpWriteEssay,
            l10n.chatSuggestionHelpWriteEssayPrompt),
      ],
    );
  }

  Widget _buildInputBar() {
    return ValueListenableBuilder<bool>(
      valueListenable: context.read<ModelProvider>().loading,
      builder: (context, loadingModel, _) => Consumer<ChatProvider>(
        builder: (context, provider, _) {
          final composer = Composer(
            controller: _controller,
            focusNode: _focusNode,
            generating: provider.state == ChatState.loading,
            blockedReason: loadingModel
                ? AppLocalizations.of(context)!.chatModelLoading
                : null,
            onSend: _onSend,
            onStop: () => _provider.cancelGeneration(),
          );
          if (_editingId == null) return composer;
          final l10n = AppLocalizations.of(context)!;
          return Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        l10n.chatEditing,
                        style: const TextStyle(color: AppTokens.cTextMuted),
                      ),
                    ),
                    TextButton(
                      onPressed: _cancelEdit,
                      child: Text(l10n.chatCancel),
                    ),
                  ],
                ),
              ),
              composer,
            ],
          );
        },
      ),
    );
  }
}
