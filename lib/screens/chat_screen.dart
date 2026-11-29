import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../config/model_config.dart';
import '../l10n/app_localizations.dart';
import '../providers/chat_provider.dart';
import '../providers/model_provider.dart';
import '../services/model_service.dart';
import '../theme/app_colors.dart';
import '../widgets/message_bubble.dart';
import '../widgets/typing_indicator.dart';
import 'download_screen.dart';
import 'settings_screen.dart';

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
  bool _showAttachSheet = false;
  OverlayEntry? _attachSheetEntry;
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
    _removeAttachSheet(updateState: false);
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

  void _onSend() {
    final text = _controller.text.trim();
    if (text.isEmpty) return;
    _controller.clear();
    _focusNode.unfocus();
    _provider.sendMessage(text);
  }

  void _onNewChat() {
    _provider.clearChat();
  }

  void _confirmClearChat() {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text(
          AppLocalizations.of(context)!.chatClearChat,
          style: const TextStyle(color: AppColors.textPrimary),
        ),
        content: Text(
          AppLocalizations.of(context)!.chatClearChatMessage,
          style: const TextStyle(color: AppColors.textSecondary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(
              AppLocalizations.of(context)!.chatCancel,
              style: const TextStyle(color: AppColors.textSecondary),
            ),
          ),
          TextButton(
            onPressed: () {
              _provider.clearChat();
              Navigator.pop(ctx);
            },
            child: Text(
              AppLocalizations.of(context)!.chatClear,
              style: const TextStyle(color: AppColors.errorText),
            ),
          ),
        ],
      ),
    );
  }

  void _onSuggestionTap(String prompt) {
    _controller.text = prompt;
    _controller.selection = TextSelection.fromPosition(
      TextPosition(offset: prompt.length),
    );
    _focusNode.requestFocus();
  }

  void _toggleAttachSheet() {
    if (_showAttachSheet) {
      _removeAttachSheet();
    } else {
      _showAttachSheetOverlay();
    }
  }

  void _showAttachSheetOverlay() {
    final overlay = Overlay.of(context);
    _attachSheetEntry = OverlayEntry(
      builder: (context) => _AttachSheet(
        onClose: _removeAttachSheet,
        onAttachTap: _onAttachTap,
      ),
    );
    overlay.insert(_attachSheetEntry!);
    setState(() => _showAttachSheet = true);
  }

  void _removeAttachSheet({bool updateState = true}) {
    _attachSheetEntry?.remove();
    _attachSheetEntry = null;
    if (updateState) setState(() => _showAttachSheet = false);
  }

  void _onAttachTap(String type) {
    _removeAttachSheet();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content:
            Text(AppLocalizations.of(context)!.chatAttachmentComingSoon(type)),
        duration: const Duration(seconds: 1),
        backgroundColor: AppColors.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),
    );
  }

  String _getGreeting(BuildContext context) {
    final hour = DateTime.now().hour;
    if (hour < 12) return AppLocalizations.of(context)!.chatGreetingMorning;
    if (hour < 17) return AppLocalizations.of(context)!.chatGreetingAfternoon;
    return AppLocalizations.of(context)!.chatGreetingEvening;
  }

  void _showModelOptions(BuildContext context, bool isError) {
    showModalBottomSheet(
      context: context,
      backgroundColor: AppColors.surface,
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
                isError ? 'Model Error' : 'Model Not Downloaded',
                style: const TextStyle(
                  color: AppColors.textPrimary,
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                isError
                    ? 'The AI model failed to load. Try reloading or re-downloading it.'
                    : 'Download the AI model to get real AI responses. Works fully offline after download.',
                style: const TextStyle(
                  color: AppColors.textSecondary,
                  fontSize: 14,
                ),
              ),
              const SizedBox(height: 20),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: () {
                    Navigator.pop(ctx);
                    Navigator.push(
                      context,
                      MaterialPageRoute(builder: (_) => const DownloadScreen()),
                    );
                  },
                  icon: Icon(isError ? Icons.refresh : Icons.download),
                  label: Text(isError
                      ? AppLocalizations.of(context)!.chatReloadModel
                      : AppLocalizations.of(context)!.chatDownloadModel),
                  style: FilledButton.styleFrom(
                    backgroundColor: AppColors.primary,
                    foregroundColor: AppColors.background,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton(
                  onPressed: () {
                    Navigator.pop(ctx);
                    Navigator.push(
                      context,
                      MaterialPageRoute(builder: (_) => const SettingsScreen()),
                    );
                  },
                  style: OutlinedButton.styleFrom(
                    side: const BorderSide(color: AppColors.divider),
                    padding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                  child: Text(
                    AppLocalizations.of(context)!.chatOpenSettings,
                  ),
                ),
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
      backgroundColor: AppColors.background,
      appBar: AppBar(
        backgroundColor: AppColors.background,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.menu_rounded),
          onPressed: () {
            Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const SettingsScreen()),
            );
          },
        ),
        title: Text(
          AppLocalizations.of(context)!.chatTitle,
          style: const TextStyle(
            color: AppColors.textPrimary,
            fontSize: 18,
            fontWeight: FontWeight.w600,
          ),
        ),
        centerTitle: true,
        actions: [
          IconButton(
            icon: const Icon(Icons.more_vert_rounded),
            onPressed: () {
              showModalBottomSheet(
                context: context,
                backgroundColor: AppColors.surface,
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
                            color: AppColors.textPrimary,
                            fontSize: 18,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const SizedBox(height: 8),
                        ListTile(
                          leading: const Icon(Icons.add_rounded,
                              color: AppColors.primary, size: 20),
                          title: Text(AppLocalizations.of(context)!.chatNewChat,
                              style: const TextStyle(
                                  color: AppColors.textPrimary, fontSize: 15)),
                          dense: true,
                          onTap: () {
                            Navigator.pop(ctx);
                            _onNewChat();
                          },
                        ),
                        ListTile(
                          leading: const Icon(Icons.settings_rounded,
                              color: AppColors.textSecondary, size: 20),
                          title: Text(
                              AppLocalizations.of(context)!.chatMenuSettings,
                              style: const TextStyle(
                                  color: AppColors.textPrimary, fontSize: 15)),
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
                              color: AppColors.errorText, size: 20),
                          title: Text(
                              AppLocalizations.of(context)!.chatClearChat,
                              style: const TextStyle(
                                  color: AppColors.errorText, fontSize: 15)),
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
            },
          ),
        ],
      ),
      body: Column(
        children: [
          Consumer<ModelProvider>(
            builder: (context, modelProvider, _) {
              if (modelProvider.currentModel.status == ModelStatus.error ||
                  modelProvider.currentModel.status == ModelStatus.loadFailed ||
                  modelProvider.currentModel.status == ModelStatus.corrupted ||
                  modelProvider.currentModel.status == ModelStatus.unverified) {
                return Container(
                  width: double.infinity,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                  color: AppColors.errorBg,
                  child: Row(
                    children: [
                      const Icon(Icons.error_outline,
                          color: AppColors.errorText, size: 18),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          AppLocalizations.of(context)!.chatModelErrorHint,
                          style: const TextStyle(
                              color: AppColors.errorText, fontSize: 13),
                        ),
                      ),
                      TextButton(
                        onPressed: () => _showModelOptions(context, true),
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 12, vertical: 4),
                          minimumSize: Size.zero,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        child: Text(
                            AppLocalizations.of(context)!.chatModelErrorAction,
                            style: const TextStyle(
                                color: AppColors.errorText,
                                fontWeight: FontWeight.bold,
                                fontSize: 13)),
                      ),
                    ],
                  ),
                );
              }
              if (modelProvider.currentModel.status == ModelStatus.missing ||
                  modelProvider.currentModel.status == ModelStatus.notLoaded) {
                return Container(
                  width: double.infinity,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                  color: AppColors.warningBg,
                  child: Row(
                    children: [
                      const Icon(Icons.cloud_download_rounded,
                          color: AppColors.warningText, size: 18),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          AppLocalizations.of(context)!
                              .chatModelNotDownloadedHint,
                          style: const TextStyle(
                              color: AppColors.warningText, fontSize: 13),
                        ),
                      ),
                      TextButton(
                        onPressed: () => _showModelOptions(context, false),
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 12, vertical: 4),
                          minimumSize: Size.zero,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        child: Text(
                            AppLocalizations.of(context)!
                                .chatModelDownloadAction,
                            style: const TextStyle(
                                color: AppColors.warningText,
                                fontWeight: FontWeight.bold,
                                fontSize: 13)),
                      ),
                    ],
                  ),
                );
              }
              if (modelProvider.currentModel.status ==
                  ModelStatus.downloading) {
                return Container(
                  width: double.infinity,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                  color: AppColors.downloadingBg,
                  child: Row(
                    children: [
                      const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: AppColors.primary,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        AppLocalizations.of(context)!.chatModelDownloading(
                          (modelProvider.currentModel.progress * 100)
                              .toStringAsFixed(0),
                          modelProvider.currentTier == ModelTier.lite
                              ? 'Lite'
                              : 'Standard',
                        ),
                        style: const TextStyle(
                          color: AppColors.downloadingText,
                          fontSize: 13,
                        ),
                      ),
                    ],
                  ),
                );
              }
              if (modelProvider.currentModel.status == ModelStatus.ready) {
                return Container(
                  width: double.infinity,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                  color: AppColors.primaryDim,
                  child: Text(
                    AppLocalizations.of(context)!.chatModelReady(
                      modelProvider.currentTier == ModelTier.lite
                          ? ModelConfig.liteModelName
                          : ModelConfig.stdModelName,
                    ),
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: AppColors.primary,
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                );
              }
              return const SizedBox.shrink();
            },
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
                          return MessageBubble(
                            message: msg,
                            index: index,
                            onRegenerate: () =>
                                _provider.regenerateLastResponse(),
                            onFeedback: (isPositive) => _provider
                                .sendFeedback(index, isPositive: isPositive),
                            onEdit: msg.isUser
                                ? () {
                                    _controller.text = msg.content;
                                    _controller.selection =
                                        TextSelection.fromPosition(
                                      TextPosition(offset: msg.content.length),
                                    );
                                    _focusNode.requestFocus();
                                    _provider.deleteMessage(index);
                                  }
                                : null,
                            onDelete: msg.isUser
                                ? () => _provider.deleteMessage(index)
                                : null,
                          );
                        }
                        return const TypingIndicator();
                      },
                    ),
                    // Stop generating pill
                    if (provider.state == ChatState.loading)
                      Positioned(
                        bottom: 100,
                        left: 0,
                        right: 0,
                        child: Center(
                          child: _StopGeneratingPill(
                            onStop: () => _provider.cancelGeneration(),
                          ),
                        ),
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

  Widget _buildLandingScreen() {
    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: 24),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const SizedBox(height: 40),
          // Mascot + greeting
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: AppColors.mascotBadgeBg,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Icon(
                  Icons.menu_book_rounded,
                  size: 24,
                  color: AppColors.mascotBadgeIcon,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _getGreeting(context),
                      style: const TextStyle(
                        fontSize: 24,
                        fontWeight: FontWeight.w500,
                        color: AppColors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      AppLocalizations.of(context)!.chatHowCanIHelp,
                      style: const TextStyle(
                        fontSize: 15,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 32),
          _buildSuggestionGrid(),
        ],
      ),
    );
  }

  Widget _buildSuggestionGrid() {
    final l10n = AppLocalizations.of(context)!;
    final suggestions = [
      _SuggestionItem(
        icon: Icons.lightbulb_outline_rounded,
        label: l10n.chatSuggestionExplainConcept,
        prompt: l10n.chatSuggestionExplainPrompt,
      ),
      _SuggestionItem(
        icon: Icons.summarize_rounded,
        label: l10n.chatSuggestionSummarize,
        prompt: l10n.chatSuggestionSummarizePrompt,
      ),
      _SuggestionItem(
        icon: Icons.quiz_rounded,
        label: l10n.chatSuggestionQuiz,
        prompt: l10n.chatSuggestionQuizPrompt,
      ),
      _SuggestionItem(
        icon: Icons.edit_note_rounded,
        label: l10n.chatSuggestionHelpWriteEssay,
        prompt: l10n.chatSuggestionHelpWriteEssayPrompt,
      ),
    ];

    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 2,
        crossAxisSpacing: 12,
        mainAxisSpacing: 12,
        childAspectRatio: 1.3,
      ),
      itemCount: suggestions.length,
      itemBuilder: (context, index) => _buildSuggestionCard(suggestions[index]),
    );
  }

  Widget _buildSuggestionCard(_SuggestionItem item) {
    return GestureDetector(
      onTap: () => _onSuggestionTap(item.prompt),
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: AppColors.suggestionChipBg,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: AppColors.primary.withValues(alpha: 0.15),
            width: 1,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              item.icon,
              color: AppColors.primary,
              size: 24,
            ),
            const SizedBox(height: 12),
            Text(
              item.label,
              style: const TextStyle(
                color: AppColors.textPrimary,
                fontSize: 14,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildInputBar() {
    return Consumer<ChatProvider>(
      builder: (context, provider, _) {
        final isLoading = provider.state == ChatState.loading;
        return Container(
          padding: EdgeInsets.only(
            left: 12,
            right: 12,
            top: 10,
            bottom: MediaQuery.of(context).padding.bottom + 10,
          ),
          decoration: BoxDecoration(
            color: AppColors.background,
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.15),
                blurRadius: 8,
                offset: const Offset(0, -2),
              ),
            ],
          ),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: AppColors.inputFill,
              borderRadius: BorderRadius.circular(28),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.1),
                  blurRadius: 4,
                  offset: const Offset(0, 1),
                ),
              ],
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                // Attach button
                IconButton(
                  icon: Icon(
                    _showAttachSheet ? Icons.close_rounded : Icons.add_rounded,
                    color: AppColors.textSecondary,
                  ),
                  onPressed: _toggleAttachSheet,
                ),
                // Text field
                Expanded(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 140),
                    child: TextField(
                      controller: _controller,
                      focusNode: _focusNode,
                      enabled: !isLoading,
                      textInputAction: TextInputAction.send,
                      onSubmitted: (_) => _onSend(),
                      maxLines: null,
                      minLines: 1,
                      decoration: InputDecoration(
                        hintText: isLoading
                            ? AppLocalizations.of(context)!.chatThinking
                            : AppLocalizations.of(context)!.chatAskAnything,
                        hintStyle:
                            const TextStyle(color: AppColors.textSecondary),
                        border: InputBorder.none,
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 4,
                          vertical: 12,
                        ),
                      ),
                      style: const TextStyle(color: AppColors.textPrimary),
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                // Send button
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: _controller.text.isEmpty
                        ? AppColors.disabledButton
                        : AppColors.primary,
                    shape: BoxShape.circle,
                  ),
                  child: IconButton(
                    icon: const Icon(
                      Icons.arrow_upward_rounded,
                      color: Colors.white,
                      size: 22,
                    ),
                    padding: EdgeInsets.zero,
                    onPressed: isLoading ? null : _onSend,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _StopGeneratingPill extends StatelessWidget {
  final VoidCallback onStop;

  const _StopGeneratingPill({required this.onStop});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onStop,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        decoration: BoxDecoration(
          color: AppColors.stopPillBg,
          borderRadius: BorderRadius.circular(24),
          border:
              Border.all(color: AppColors.stopPillText.withValues(alpha: 0.3)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.stop_rounded,
              size: 16,
              color: AppColors.stopPillText,
            ),
            const SizedBox(width: 8),
            Text(
              AppLocalizations.of(context)!.chatStopGenerating,
              style: const TextStyle(
                color: AppColors.stopPillText,
                fontSize: 13,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _AttachSheet extends StatelessWidget {
  final VoidCallback onClose;
  final Function(String) onAttachTap;

  const _AttachSheet({
    required this.onClose,
    required this.onAttachTap,
  });

  @override
  Widget build(BuildContext context) {
    return Positioned(
      bottom: 0,
      left: 0,
      right: 0,
      child: Material(
        color: Colors.transparent,
        child: GestureDetector(
          onTap: onClose,
          behavior: HitTestBehavior.translucent,
          child: Container(
            margin: EdgeInsets.only(
              bottom: MediaQuery.of(context).padding.bottom,
            ),
            child: _AttachSheetContent(
              onClose: onClose,
              onAttachTap: onAttachTap,
            ),
          ),
        ),
      ),
    );
  }
}

class _AttachSheetContent extends StatefulWidget {
  final VoidCallback onClose;
  final Function(String) onAttachTap;

  const _AttachSheetContent({
    required this.onClose,
    required this.onAttachTap,
  });

  @override
  State<_AttachSheetContent> createState() => _AttachSheetContentState();
}

class _AttachSheetContentState extends State<_AttachSheetContent>
    with SingleTickerProviderStateMixin {
  late AnimationController _controller;
  late Animation<Offset> _slideAnimation;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      duration: const Duration(milliseconds: 250),
      vsync: this,
    );
    _slideAnimation = Tween<Offset>(
      begin: const Offset(0, 1),
      end: Offset.zero,
    ).animate(CurvedAnimation(
      parent: _controller,
      curve: Curves.easeOutCubic,
    ));
    _controller.forward();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _close() async {
    await _controller.reverse();
    widget.onClose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final items = [
      _AttachItem(
        icon: Icons.photo_library_rounded,
        label: l10n.chatAttachmentPhoto,
        description: l10n.chatAttachmentPhotoHint,
        onTap: () => widget.onAttachTap('Photo'),
      ),
      _AttachItem(
        icon: Icons.camera_alt_rounded,
        label: l10n.chatAttachmentCamera,
        description: l10n.chatAttachmentCameraHint,
        onTap: () => widget.onAttachTap('Camera'),
      ),
      _AttachItem(
        icon: Icons.insert_drive_file_rounded,
        label: l10n.chatAttachmentFile,
        description: l10n.chatAttachmentFileHint,
        onTap: () => widget.onAttachTap('File'),
      ),
      _AttachItem(
        icon: Icons.mic_rounded,
        label: l10n.chatAttachmentVoice,
        description: l10n.chatAttachmentVoiceHint,
        onTap: () => widget.onAttachTap('Voice'),
        comingSoon: true,
      ),
    ];

    return SlideTransition(
      position: _slideAnimation,
      child: GestureDetector(
        onTap: () {}, // Prevent tap from closing
        child: Container(
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.3),
                blurRadius: 16,
                offset: const Offset(0, -4),
              ),
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Drag handle
              Container(
                margin: const EdgeInsets.only(top: 12),
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: AppColors.divider,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text(
                          AppLocalizations.of(context)!.chatAddToChat,
                          style: const TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w600,
                            color: AppColors.textPrimary,
                          ),
                        ),
                        const Spacer(),
                        IconButton(
                          icon: const Icon(Icons.close_rounded,
                              color: AppColors.textSecondary),
                          onPressed: _close,
                        ),
                      ],
                    ),
                    const SizedBox(height: 20),
                    // 2x2 grid
                    GridView.builder(
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      gridDelegate:
                          const SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: 2,
                        crossAxisSpacing: 12,
                        mainAxisSpacing: 12,
                        childAspectRatio: 1.1,
                      ),
                      itemCount: items.length,
                      itemBuilder: (context, index) =>
                          _buildAttachTile(items[index]),
                    ),
                    const SizedBox(height: 24),
                    // Recent section
                    Row(
                      children: [
                        Text(
                          AppLocalizations.of(context)!.chatRecent,
                          style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: AppColors.textSecondary,
                          ),
                        ),
                        const Spacer(),
                        TextButton(
                          onPressed: _close,
                          child: Text(
                            AppLocalizations.of(context)!.chatClearAll,
                            style: const TextStyle(
                              color: AppColors.primary,
                              fontSize: 13,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Container(
                      height: 60,
                      decoration: BoxDecoration(
                        color: AppColors.background,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Center(
                        child: Text(
                          AppLocalizations.of(context)!.chatNoRecentAttachments,
                          style: const TextStyle(
                            color: AppColors.textSecondary,
                            fontSize: 13,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildAttachTile(_AttachItem item) {
    return GestureDetector(
      onTap: item.comingSoon
          ? () {
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content:
                      Text(AppLocalizations.of(context)!.chatVoiceComingSoon),
                  duration: const Duration(seconds: 1),
                  backgroundColor: AppColors.surface,
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8)),
                ),
              );
            }
          : () {
              _close();
              item.onTap();
            },
      child: Container(
        decoration: BoxDecoration(
          color: item.comingSoon
              ? AppColors.disabledButton
              : AppColors.suggestionChipBg,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: item.comingSoon
                ? Colors.transparent
                : AppColors.primary.withValues(alpha: 0.15),
            width: 1,
          ),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              item.icon,
              color: item.comingSoon ? AppColors.textMuted : AppColors.primary,
              size: 28,
            ),
            const SizedBox(height: 8),
            Text(
              item.label,
              style: TextStyle(
                color: item.comingSoon
                    ? AppColors.textMuted
                    : AppColors.textPrimary,
                fontSize: 14,
                fontWeight: FontWeight.w500,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              item.description,
              style: TextStyle(
                color: item.comingSoon
                    ? AppColors.textMuted
                    : AppColors.textSecondary,
                fontSize: 11,
              ),
            ),
            if (item.comingSoon) ...[
              const SizedBox(height: 4),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: AppColors.warningBg,
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Text(
                  AppLocalizations.of(context)!.chatComingSoon,
                  style: const TextStyle(
                    color: AppColors.warningText,
                    fontSize: 10,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _AttachItem {
  final IconData icon;
  final String label;
  final String description;
  final VoidCallback onTap;
  final bool comingSoon;

  const _AttachItem({
    required this.icon,
    required this.label,
    required this.description,
    required this.onTap,
    this.comingSoon = false,
  });
}

class _SuggestionItem {
  final IconData icon;
  final String label;
  final String prompt;

  const _SuggestionItem({
    required this.icon,
    required this.label,
    required this.prompt,
  });
}
