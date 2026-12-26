// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for English (`en`).
class AppLocalizationsEn extends AppLocalizations {
  AppLocalizationsEn([String locale = 'en']) : super(locale);

  @override
  String get appTitle => 'BeSmart';

  @override
  String get appStartupLoading => 'Getting BeSmart ready…';

  @override
  String get appStartupSlowLoad => 'Taking longer than usual';

  @override
  String get appStartupRetry => 'Retry';

  @override
  String get chatGreetingMorning => 'Good morning';

  @override
  String get chatGreetingAfternoon => 'Good afternoon';

  @override
  String get chatGreetingEvening => 'Good evening';

  @override
  String get chatHowCanIHelp => 'How can I help you study today?';

  @override
  String get chatThinking => 'BeSmart is thinking...';

  @override
  String get chatAskAnything => 'Ask anything...';

  @override
  String get chatStopGenerating => 'Stop generating';

  @override
  String get chatClearAll => 'Clear all';

  @override
  String get chatNewChat => 'New Chat';

  @override
  String get chatOpenSettings => 'Open Settings';

  @override
  String get chatClearChat => 'Clear Chat';

  @override
  String get chatClearChatMessage => 'Delete all messages? This cannot be undone.';

  @override
  String get chatCancel => 'Cancel';

  @override
  String get chatClear => 'Clear';

  @override
  String get chatDelete => 'Delete';

  @override
  String get chatVoiceComingSoon => 'Voice input coming soon';

  @override
  String chatAttachmentComingSoon(Object type) {
    return '$type attachment coming soon';
  }

  @override
  String get chatNoRecentAttachments => 'No recent attachments';

  @override
  String get chatSuggestionExplainConcept => 'Explain a concept';

  @override
  String get chatSuggestionExplainPrompt => 'Explain the concept of ';

  @override
  String get chatSuggestionSummarize => 'Summarize this text';

  @override
  String get chatSuggestionSummarizePrompt => 'Summarize the following: ';

  @override
  String get chatSuggestionQuiz => 'Quiz me on a topic';

  @override
  String get chatSuggestionQuizPrompt => 'Quiz me on the topic of ';

  @override
  String get chatSuggestionHelpWriteEssay => 'Help me write an essay';

  @override
  String get chatSuggestionHelpWriteEssayPrompt => 'Help me write an essay about ';

  @override
  String get chatMessageLabel => 'Message';

  @override
  String get chatEditMessage => 'Edit';

  @override
  String get chatDeleteMessage => 'Delete message?';

  @override
  String get chatDeleteMessageContent => 'This cannot be undone.';

  @override
  String get chatRegenerate => 'Regenerate';

  @override
  String get chatCopy => 'Copy';

  @override
  String get chatCopiedToClipboard => 'Copied to clipboard';

  @override
  String get chatModelError => 'Model Error';

  @override
  String get chatModelNotDownloaded => 'Model Not Downloaded';

  @override
  String get chatModelErrorMessage => 'The AI model failed to load. Try reloading or re-downloading it.';

  @override
  String get chatModelNotDownloadedMessage => 'Download the AI model to get real AI responses. Works fully offline after download.';

  @override
  String get chatReloadModel => 'Reload Model';

  @override
  String get chatDownloadModel => 'Download Model';

  @override
  String chatModelDownloading(Object tier, Object progress) {
    return 'Downloading $tier model... $progress%';
  }

  @override
  String chatModelReady(Object modelName) {
    return '$modelName ready';
  }

  @override
  String get chatModelErrorAction => 'Fix';

  @override
  String get chatModelDownloadAction => 'Download';

  @override
  String get downloadCancel => 'Cancel';

  @override
  String get downloadCancelDownload => 'Cancel download?';

  @override
  String get downloadCancelDownloadMessage => 'The download will be cancelled and you can retry later.';

  @override
  String get downloadKeepDownloading => 'Keep downloading';

  @override
  String get downloadRetryButton => 'Retry';

  @override
  String get downloadVerifyExisting => 'Verify existing file';

  @override
  String get downloadSettingUp => 'Setting up BeSmart';

  @override
  String get downloadPreparingModel => 'Preparing your AI model...\nMake sure you\'re connected to good WiFi.';

  @override
  String downloadLargeDownload(Object size) {
    return 'Large download (~$size). WiFi strongly recommended.';
  }

  @override
  String get downloadVerifying => 'Verifying the installed model...\nThis checks the file already on your phone.';

  @override
  String get downloadLoadFailed =>
      'Model downloaded but could not be loaded.\nTap Retry to try again.';

  @override
  String get downloadIntegrityFailed => 'The installed model failed its integrity check.\nTap Retry to download a clean copy.';

  @override
  String get downloadInterrupted => 'Download interrupted.\nTap Retry to try again.';

  @override
  String get downloadPleaseWait => 'Please wait, BeSmart is getting ready.\nMake sure you are connected to good WiFi.';

  @override
  String get downloadCancelVerification => 'Cancel verification';

  @override
  String downloadProgressSize(Object received, Object total) {
    return '$received / $total';
  }

  @override
  String downloadProgressPercent(Object percent) {
    return '$percent%';
  }

  @override
  String get chatTitle => 'Study with BeSmart';

  @override
  String get chatMenu => 'Menu';

  @override
  String get chatMenuSettings => 'Settings';

  @override
  String get chatComingSoon => 'Coming soon';

  @override
  String get chatAddToChat => 'Add to chat';

  @override
  String get chatRecent => 'Recent';

  @override
  String get chatModelErrorHint => 'Model error — tap to fix';

  @override
  String get chatModelNotDownloadedHint => 'Model not downloaded — need AI?';

  @override
  String get chatAttachmentPhoto => 'Photo';

  @override
  String get chatAttachmentPhotoHint => 'Choose from gallery';

  @override
  String get chatAttachmentCamera => 'Camera';

  @override
  String get chatAttachmentCameraHint => 'Take a photo';

  @override
  String get chatAttachmentFile => 'File';

  @override
  String get chatAttachmentFileHint => 'Attach a document';

  @override
  String get chatAttachmentVoice => 'Voice';

  @override
  String get chatAttachmentVoiceHint => 'Record voice message';

  @override
  String get onboardingWorksOffline => 'Works Offline';

  @override
  String get onboardingNoInternet => 'No internet? No problem.';

  @override
  String get onboardingNoProblem => 'No internet? No problem.\nBeSmart runs entirely on your phone.\nNo data charges, no tracking.';

  @override
  String get onboardingDataStaysPrivate => 'Your Data Stays Private';

  @override
  String get onboardingAllAIProcessing => 'All AI processing happens on-device.\nNothing leaves your phone.\nNo account needed — just download and go.';

  @override
  String get onboardingChooseModel => 'Choose Your Model';

  @override
  String get onboardingNext => 'Next';

  @override
  String get onboardingContinueButton => 'Continue';

  @override
  String get onboardingPickModelSize => 'Pick the size that fits your phone';

  @override
  String get onboardingRecommended => 'Recommended';

  @override
  String get onboardingLiteDescription => 'BeSmart Lite — Fast, lightweight';

  @override
  String get onboardingLiteTier => 'Lite Tier';

  @override
  String get onboardingStandardTier => 'Standard Tier';

  @override
  String onboardingModelSize(Object modelName, Object size) {
    return '$modelName • $size';
  }

  @override
  String get onboardingStandardDescription => 'BeSmart Standard — Smarter, better reasoning';

  @override
  String get onboardingLiteRam => '3 GB+ RAM';

  @override
  String get onboardingStandardRam => '4 GB+ RAM';

  @override
  String get onboardingLiteStorage => '1.5 GB+ storage';

  @override
  String get onboardingStandardStorage => '5 GB+ storage';

  @override
  String get onboardingStandardRequires => 'Standard tier requires 4 GB+ RAM and 5 GB+ storage.';

  @override
  String get settingsLanguage => 'Language';

  @override
  String get settingsTitle => 'Settings';

  @override
  String get settingsDebugInfo => 'Debug Info';

  @override
  String get settingsDebugActiveTier => 'Active Tier';

  @override
  String get settingsDebugModelPath => 'Model Path';

  @override
  String get settingsDebugFileExists => 'File Exists';

  @override
  String get settingsDebugFileSize => 'File Size';

  @override
  String get settingsDebugExpectedSize => 'Expected Size';

  @override
  String settingsDebugSizeValue(Object bytes, Object size) {
    return '$bytes bytes ($size)';
  }

  @override
  String get settingsDebugMatchesSize => 'Matches Size';

  @override
  String settingsDebugRow(Object label, Object value) {
    return '$label: $value';
  }

  @override
  String get settingsVersion => 'BeSmart v1.0.0';

  @override
  String get settingsLite => 'Lite';

  @override
  String get settingsStandard => 'Standard';

  @override
  String get settingsLiteRam => '3 GB+ RAM';

  @override
  String get settingsStandardRam => '4 GB+ RAM';

  @override
  String get settingsLiteStorage => '1.5 GB+ storage';

  @override
  String get settingsStandardStorage => '5 GB+ storage';

  @override
  String get settingsActive => 'Active';

  @override
  String settingsModelSize(Object modelName, Object size) {
    return '$modelName • $size';
  }

  @override
  String get settingsLiteDescription => 'BeSmart Lite — Fast, lightweight';

  @override
  String get settingsStandardDescription => 'BeSmart Standard — Smarter, better reasoning';

  @override
  String get settingsCleanDownloadRequired => 'Model needs a clean download';

  @override
  String get settingsSwitchAction => 'Switch';

  @override
  String get settingsWaitForAnswer => 'Wait for the current answer to finish, then switch tiers.';

  @override
  String get commonOK => 'OK';

  @override
  String settingsDeleteModelConfirmation(Object tier) {
    return 'Remove the downloaded $tier model? You will need to download it again before chatting.';
  }

  @override
  String get settingsDeleteFailed => 'Delete failed';

  @override
  String settingsDeleteFailedMessage(Object files) {
    return 'These files could not be removed:\n$files';
  }

  @override
  String get settingsDeleteModelBusyMessage => 'This model is currently in use. Wait for the current answer to finish, or switch tiers before deleting it.';

  @override
  String get settingsEnglish => 'English';

  @override
  String get settingsFrench => 'Français';

  @override
  String get settingsModelTier => 'Model Tier';

  @override
  String get settingsModelManagement => 'Model Management';

  @override
  String get settingsData => 'Data';

  @override
  String get settingsClearChat => 'Clear Chat';

  @override
  String get settingsClearChatMessage => 'Delete all messages? This cannot be undone.';

  @override
  String get settingsLiteTier => 'Lite Tier';

  @override
  String get settingsStandardTier => 'Standard Tier';

  @override
  String get settingsDownloadModel => 'Download Model';

  @override
  String get settingsDeleteModel => 'Delete Model';

  @override
  String get settingsDeleteModelInUse => 'Model in use';

  @override
  String get settingsSwitchModelTier => 'Switch Model Tier';

  @override
  String settingsSwitchConfirmation(Object currentTier, Object newTier, Object currentSize, Object newSize) {
    return 'Switch from $currentTier to $newTier? This will delete the $currentTier model ($currentSize) and download the $newTier model ($newSize). You\'ll need to wait for the download.';
  }

  @override
  String get settingsResourceWarning => 'Resource Warning';

  @override
  String get settingsResourceWarningMessage => 'Standard tier requires 4 GB+ RAM and 5 GB+ free storage. Your device may not meet these requirements. Continue anyway?';

  @override
  String get settingsRetryDownload => 'Retry';

  @override
  String settingsModelReady(Object tier) {
    return '$tier model ready';
  }

  @override
  String settingsModelNotDownloaded(Object tier) {
    return '$tier model not downloaded';
  }

  @override
  String settingsDownloadingModel(Object tier, Object progress) {
    return 'Downloading $tier model... $progress%';
  }

  @override
  String get settingsDownloadFailed => 'Download failed';

  @override
  String get chatStopped => 'Stopped';

  @override
  String get chatContinue => 'Continue';

  @override
  String get chatNotSaved => 'Not saved';

  @override
  String get chatRetry => 'Retry';

  @override
  String get chatStatusNotReady => 'Model not ready';

  @override
  String chatStatusOffline(String model) {
    return '$model · offline';
  }

  @override
  String get chatSend => 'Send';

  @override
  String get chatModelLoading => 'Loading the model…';

  @override
  String get chatEditing => 'Editing your message';

  @override
  String get downloadLowStorage => 'Not enough free storage. Free some space, then tap Retry.';
}
