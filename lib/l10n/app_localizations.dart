import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:intl/intl.dart' as intl;

import 'app_localizations_en.dart';
import 'app_localizations_fr.dart';

// ignore_for_file: type=lint

/// Callers can lookup localized strings with an instance of AppLocalizations
/// returned by `AppLocalizations.of(context)`.
///
/// Applications need to include `AppLocalizations.delegate()` in their app's
/// `localizationDelegates` list, and the locales they support in the app's
/// `supportedLocales` list. For example:
///
/// ```dart
/// import 'l10n/app_localizations.dart';
///
/// return MaterialApp(
///   localizationsDelegates: AppLocalizations.localizationsDelegates,
///   supportedLocales: AppLocalizations.supportedLocales,
///   home: MyApplicationHome(),
/// );
/// ```
///
/// ## Update pubspec.yaml
///
/// Please make sure to update your pubspec.yaml to include the following
/// packages:
///
/// ```yaml
/// dependencies:
///   # Internationalization support.
///   flutter_localizations:
///     sdk: flutter
///   intl: any # Use the pinned version from flutter_localizations
///
///   # Rest of dependencies
/// ```
///
/// ## iOS Applications
///
/// iOS applications define key application metadata, including supported
/// locales, in an Info.plist file that is built into the application bundle.
/// To configure the locales supported by your app, you’ll need to edit this
/// file.
///
/// First, open your project’s ios/Runner.xcworkspace Xcode workspace file.
/// Then, in the Project Navigator, open the Info.plist file under the Runner
/// project’s Runner folder.
///
/// Next, select the Information Property List item, select Add Item from the
/// Editor menu, then select Localizations from the pop-up menu.
///
/// Select and expand the newly-created Localizations item then, for each
/// locale your application supports, add a new item and select the locale
/// you wish to add from the pop-up menu in the Value field. This list should
/// be consistent with the languages listed in the AppLocalizations.supportedLocales
/// property.
abstract class AppLocalizations {
  AppLocalizations(String locale) : localeName = intl.Intl.canonicalizedLocale(locale.toString());

  final String localeName;

  static AppLocalizations? of(BuildContext context) {
    return Localizations.of<AppLocalizations>(context, AppLocalizations);
  }

  static const LocalizationsDelegate<AppLocalizations> delegate = _AppLocalizationsDelegate();

  /// A list of this localizations delegate along with the default localizations
  /// delegates.
  ///
  /// Returns a list of localizations delegates containing this delegate along with
  /// GlobalMaterialLocalizations.delegate, GlobalCupertinoLocalizations.delegate,
  /// and GlobalWidgetsLocalizations.delegate.
  ///
  /// Additional delegates can be added by appending to this list in
  /// MaterialApp. This list does not have to be used at all if a custom list
  /// of delegates is preferred or required.
  static const List<LocalizationsDelegate<dynamic>> localizationsDelegates = <LocalizationsDelegate<dynamic>>[
    delegate,
    GlobalMaterialLocalizations.delegate,
    GlobalCupertinoLocalizations.delegate,
    GlobalWidgetsLocalizations.delegate,
  ];

  /// A list of this localizations delegate's supported locales.
  static const List<Locale> supportedLocales = <Locale>[
    Locale('en'),
    Locale('fr')
  ];

  /// Application title.
  ///
  /// In en, this message translates to:
  /// **'BeSmart'**
  String get appTitle;

  /// Shown while the model is being loaded at startup.
  ///
  /// In en, this message translates to:
  /// **'Getting BeSmart ready…'**
  String get appStartupLoading;

  /// Shown when the startup load exceeds the slow threshold.
  ///
  /// In en, this message translates to:
  /// **'Taking longer than usual'**
  String get appStartupSlowLoad;

  /// Retry action for the startup slow-load hint.
  ///
  /// In en, this message translates to:
  /// **'Retry'**
  String get appStartupRetry;

  /// Chat greeting for hours before noon.
  ///
  /// In en, this message translates to:
  /// **'Good morning'**
  String get chatGreetingMorning;

  /// Chat greeting for afternoon hours.
  ///
  /// In en, this message translates to:
  /// **'Good afternoon'**
  String get chatGreetingAfternoon;

  /// Chat greeting for evening hours.
  ///
  /// In en, this message translates to:
  /// **'Good evening'**
  String get chatGreetingEvening;

  /// Empty-state question shown before the first message.
  ///
  /// In en, this message translates to:
  /// **'How can I help you study today?'**
  String get chatHowCanIHelp;

  /// Input placeholder while a generation is streaming.
  ///
  /// In en, this message translates to:
  /// **'BeSmart is thinking...'**
  String get chatThinking;

  /// Input placeholder before any generation.
  ///
  /// In en, this message translates to:
  /// **'Ask anything...'**
  String get chatAskAnything;

  /// Stop button label while generating.
  ///
  /// In en, this message translates to:
  /// **'Stop generating'**
  String get chatStopGenerating;

  /// Menu label that clears the whole conversation.
  ///
  /// In en, this message translates to:
  /// **'Clear all'**
  String get chatClearAll;

  /// Menu label that starts a new conversation.
  ///
  /// In en, this message translates to:
  /// **'New Chat'**
  String get chatNewChat;

  /// Menu label that opens the settings screen.
  ///
  /// In en, this message translates to:
  /// **'Open Settings'**
  String get chatOpenSettings;

  /// Clear-chat confirmation dialog title.
  ///
  /// In en, this message translates to:
  /// **'Clear Chat'**
  String get chatClearChat;

  /// Clear-chat confirmation dialog body.
  ///
  /// In en, this message translates to:
  /// **'Delete all messages? This cannot be undone.'**
  String get chatClearChatMessage;

  /// Cancel label used across dialogs and actions.
  ///
  /// In en, this message translates to:
  /// **'Cancel'**
  String get chatCancel;

  /// Clear-chat confirmation confirm button label.
  ///
  /// In en, this message translates to:
  /// **'Clear'**
  String get chatClear;

  /// Delete action label (message list / dialogs).
  ///
  /// In en, this message translates to:
  /// **'Delete'**
  String get chatDelete;

  /// Snackbar text for the voice input entry.
  ///
  /// In en, this message translates to:
  /// **'Voice input coming soon'**
  String get chatVoiceComingSoon;

  /// Snackbar text for an unsupported attachment type.
  ///
  /// In en, this message translates to:
  /// **'{type} attachment coming soon'**
  String chatAttachmentComingSoon(Object type);

  /// Empty-state copy when the user has no saved attachments.
  ///
  /// In en, this message translates to:
  /// **'No recent attachments'**
  String get chatNoRecentAttachments;

  /// Suggestion chip label that asks for an explanation.
  ///
  /// In en, this message translates to:
  /// **'Explain a concept'**
  String get chatSuggestionExplainConcept;

  /// Prompt sent by the explain suggestion chip.
  ///
  /// In en, this message translates to:
  /// **'Explain the concept of '**
  String get chatSuggestionExplainPrompt;

  /// Suggestion chip label that asks for a summary.
  ///
  /// In en, this message translates to:
  /// **'Summarize this text'**
  String get chatSuggestionSummarize;

  /// Prompt sent by the summarize suggestion chip.
  ///
  /// In en, this message translates to:
  /// **'Summarize the following: '**
  String get chatSuggestionSummarizePrompt;

  /// Suggestion chip label that asks for quizzing.
  ///
  /// In en, this message translates to:
  /// **'Quiz me on a topic'**
  String get chatSuggestionQuiz;

  /// Prompt sent by the quiz suggestion chip.
  ///
  /// In en, this message translates to:
  /// **'Quiz me on the topic of '**
  String get chatSuggestionQuizPrompt;

  /// Suggestion chip label that asks for an essay.
  ///
  /// In en, this message translates to:
  /// **'Help me write an essay'**
  String get chatSuggestionHelpWriteEssay;

  /// Prompt sent by the essay suggestion chip.
  ///
  /// In en, this message translates to:
  /// **'Help me write an essay about '**
  String get chatSuggestionHelpWriteEssayPrompt;

  /// Label of the user message header.
  ///
  /// In en, this message translates to:
  /// **'Message'**
  String get chatMessageLabel;

  /// Edit action label on a chat message.
  ///
  /// In en, this message translates to:
  /// **'Edit'**
  String get chatEditMessage;

  /// Delete-message confirmation dialog title.
  ///
  /// In en, this message translates to:
  /// **'Delete message?'**
  String get chatDeleteMessage;

  /// Delete-message confirmation dialog body.
  ///
  /// In en, this message translates to:
  /// **'This cannot be undone.'**
  String get chatDeleteMessageContent;

  /// Regenerate action label on a chat message.
  ///
  /// In en, this message translates to:
  /// **'Regenerate'**
  String get chatRegenerate;

  /// Copy action label on a chat message.
  ///
  /// In en, this message translates to:
  /// **'Copy'**
  String get chatCopy;

  /// Snackbar text after copying a chat message.
  ///
  /// In en, this message translates to:
  /// **'Copied to clipboard'**
  String get chatCopiedToClipboard;

  /// Chat banner title while the model entered an error state.
  ///
  /// In en, this message translates to:
  /// **'Model Error'**
  String get chatModelError;

  /// Chat banner title while no model is installed.
  ///
  /// In en, this message translates to:
  /// **'Model Not Downloaded'**
  String get chatModelNotDownloaded;

  /// Body of the chat model-error dialog.
  ///
  /// In en, this message translates to:
  /// **'The AI model failed to load. Try reloading or re-downloading it.'**
  String get chatModelErrorMessage;

  /// Body of the chat model-not-downloaded dialog.
  ///
  /// In en, this message translates to:
  /// **'Download the AI model to get real AI responses. Works fully offline after download.'**
  String get chatModelNotDownloadedMessage;

  /// Dialog action that reloads the failed model.
  ///
  /// In en, this message translates to:
  /// **'Reload Model'**
  String get chatReloadModel;

  /// Dialog action that opens the download screen.
  ///
  /// In en, this message translates to:
  /// **'Download Model'**
  String get chatDownloadModel;

  /// Chat status line while a model download is running.
  ///
  /// In en, this message translates to:
  /// **'Downloading {tier} model... {progress}%'**
  String chatModelDownloading(Object tier, Object progress);

  /// Chat status line shown when the model is ready.
  ///
  /// In en, this message translates to:
  /// **'{modelName} ready'**
  String chatModelReady(Object modelName);

  /// Primary action of the chat model-error banner.
  ///
  /// In en, this message translates to:
  /// **'Fix'**
  String get chatModelErrorAction;

  /// Primary action of the chat model-not-downloaded banner.
  ///
  /// In en, this message translates to:
  /// **'Download'**
  String get chatModelDownloadAction;

  /// Cancel label for download actions.
  ///
  /// In en, this message translates to:
  /// **'Cancel'**
  String get downloadCancel;

  /// Download cancel confirmation dialog title.
  ///
  /// In en, this message translates to:
  /// **'Cancel download?'**
  String get downloadCancelDownload;

  /// Body of the download cancel confirmation dialog.
  ///
  /// In en, this message translates to:
  /// **'The download will be cancelled and you can retry later.'**
  String get downloadCancelDownloadMessage;

  /// Confirm button of the download cancel dialog.
  ///
  /// In en, this message translates to:
  /// **'Keep downloading'**
  String get downloadKeepDownloading;

  /// Retry action label for failed downloads.
  ///
  /// In en, this message translates to:
  /// **'Retry'**
  String get downloadRetryButton;

  /// Verify-existing-file action label.
  ///
  /// In en, this message translates to:
  /// **'Verify existing file'**
  String get downloadVerifyExisting;

  /// Download screen status while the model is being set up.
  ///
  /// In en, this message translates to:
  /// **'Setting up BeSmart'**
  String get downloadSettingUp;

  /// Download screen status while the model is preparing.
  ///
  /// In en, this message translates to:
  /// **'Preparing your AI model...\nMake sure you\'re connected to good WiFi.'**
  String get downloadPreparingModel;

  /// Warning about large downloads, with the human readable size passed in.
  ///
  /// In en, this message translates to:
  /// **'Large download (~{size}). WiFi strongly recommended.'**
  String downloadLargeDownload(Object size);

  /// Download screen status while verifying the installed file.
  ///
  /// In en, this message translates to:
  /// **'Verifying the installed model...\nThis checks the file already on your phone.'**
  String get downloadVerifying;

  /// Message for a download whose result could not be loaded.
  ///
  /// In en, this message translates to:
  /// **'Model downloaded but could not be loaded.\nYour device may not have enough memory.'**
  String get downloadLoadFailed;

  /// Message for a failed model integrity check.
  ///
  /// In en, this message translates to:
  /// **'The installed model failed its integrity check.\nTap Retry to download a clean copy.'**
  String get downloadIntegrityFailed;

  /// Message for an interrupted download.
  ///
  /// In en, this message translates to:
  /// **'Download interrupted.\nTap Retry to try again.'**
  String get downloadInterrupted;

  /// Status line shown while a download is in progress.
  ///
  /// In en, this message translates to:
  /// **'Please wait, BeSmart is getting ready.\nMake sure you are connected to good WiFi.'**
  String get downloadPleaseWait;

  /// Cancel action label for the verification step.
  ///
  /// In en, this message translates to:
  /// **'Cancel verification'**
  String get downloadCancelVerification;

  /// Received and total download sizes.
  ///
  /// In en, this message translates to:
  /// **'{received} / {total}'**
  String downloadProgressSize(Object received, Object total);

  /// Download progress percentage.
  ///
  /// In en, this message translates to:
  /// **'{percent}%'**
  String downloadProgressPercent(Object percent);

  /// App bar title of the chat screen.
  ///
  /// In en, this message translates to:
  /// **'Study with BeSmart'**
  String get chatTitle;

  /// Menu section header of the chat bottom sheet.
  ///
  /// In en, this message translates to:
  /// **'Menu'**
  String get chatMenu;

  /// Menu entry that opens the settings screen.
  ///
  /// In en, this message translates to:
  /// **'Settings'**
  String get chatMenuSettings;

  /// Coming soon badge for an unavailable attach option.
  ///
  /// In en, this message translates to:
  /// **'Coming soon'**
  String get chatComingSoon;

  /// Title of the attach sheet.
  ///
  /// In en, this message translates to:
  /// **'Add to chat'**
  String get chatAddToChat;

  /// Section header for recent attachments.
  ///
  /// In en, this message translates to:
  /// **'Recent'**
  String get chatRecent;

  /// Chat model-error banner line.
  ///
  /// In en, this message translates to:
  /// **'Model error — tap to fix'**
  String get chatModelErrorHint;

  /// Chat model-not-downloaded banner line.
  ///
  /// In en, this message translates to:
  /// **'Model not downloaded — need AI?'**
  String get chatModelNotDownloadedHint;

  /// Attach tile label for photos.
  ///
  /// In en, this message translates to:
  /// **'Photo'**
  String get chatAttachmentPhoto;

  /// Attach tile description for photos.
  ///
  /// In en, this message translates to:
  /// **'Choose from gallery'**
  String get chatAttachmentPhotoHint;

  /// Attach tile label for the camera.
  ///
  /// In en, this message translates to:
  /// **'Camera'**
  String get chatAttachmentCamera;

  /// Attach tile description for the camera.
  ///
  /// In en, this message translates to:
  /// **'Take a photo'**
  String get chatAttachmentCameraHint;

  /// Attach tile label for files.
  ///
  /// In en, this message translates to:
  /// **'File'**
  String get chatAttachmentFile;

  /// Attach tile description for files.
  ///
  /// In en, this message translates to:
  /// **'Attach a document'**
  String get chatAttachmentFileHint;

  /// Attach tile label for voice.
  ///
  /// In en, this message translates to:
  /// **'Voice'**
  String get chatAttachmentVoice;

  /// Attach tile description for voice.
  ///
  /// In en, this message translates to:
  /// **'Record voice message'**
  String get chatAttachmentVoiceHint;

  /// Title of the onboarding page about offline mode.
  ///
  /// In en, this message translates to:
  /// **'Works Offline'**
  String get onboardingWorksOffline;

  /// Body of the offline mode page.
  ///
  /// In en, this message translates to:
  /// **'No internet? No problem.'**
  String get onboardingNoInternet;

  /// Body of the offline mode page.
  ///
  /// In en, this message translates to:
  /// **'No internet? No problem.\nBeSmart runs entirely on your phone.\nNo data charges, no tracking.'**
  String get onboardingNoProblem;

  /// Title of the privacy page.
  ///
  /// In en, this message translates to:
  /// **'Your Data Stays Private'**
  String get onboardingDataStaysPrivate;

  /// Body of the privacy page.
  ///
  /// In en, this message translates to:
  /// **'All AI processing happens on-device.\nNothing leaves your phone.\nNo account needed — just download and go.'**
  String get onboardingAllAIProcessing;

  /// Title of the model choice page.
  ///
  /// In en, this message translates to:
  /// **'Choose Your Model'**
  String get onboardingChooseModel;

  /// Next button label on the onboarding carousel.
  ///
  /// In en, this message translates to:
  /// **'Next'**
  String get onboardingNext;

  /// Continue button label on the onboarding carousel.
  ///
  /// In en, this message translates to:
  /// **'Continue'**
  String get onboardingContinueButton;

  /// Subtitle of the model choice page.
  ///
  /// In en, this message translates to:
  /// **'Pick the size that fits your phone'**
  String get onboardingPickModelSize;

  /// Recommended badge for a tier card.
  ///
  /// In en, this message translates to:
  /// **'Recommended'**
  String get onboardingRecommended;

  /// Description of the Lite tier card.
  ///
  /// In en, this message translates to:
  /// **'BeSmart Lite — Fast, lightweight'**
  String get onboardingLiteDescription;

  /// Tier name in the Lite model choice card.
  ///
  /// In en, this message translates to:
  /// **'Lite Tier'**
  String get onboardingLiteTier;

  /// Tier name in the Standard model choice card.
  ///
  /// In en, this message translates to:
  /// **'Standard Tier'**
  String get onboardingStandardTier;

  /// Model name and display size in onboarding.
  ///
  /// In en, this message translates to:
  /// **'{modelName} • {size}'**
  String onboardingModelSize(Object modelName, Object size);

  /// Description of the Standard tier card.
  ///
  /// In en, this message translates to:
  /// **'BeSmart Standard — Smarter, better reasoning'**
  String get onboardingStandardDescription;

  /// RAM requirement line for the Lite tier.
  ///
  /// In en, this message translates to:
  /// **'3 GB+ RAM'**
  String get onboardingLiteRam;

  /// RAM requirement line for the Standard tier.
  ///
  /// In en, this message translates to:
  /// **'4 GB+ RAM'**
  String get onboardingStandardRam;

  /// Storage requirement line for the Lite tier.
  ///
  /// In en, this message translates to:
  /// **'1.5 GB+ storage'**
  String get onboardingLiteStorage;

  /// Storage requirement line for the Standard tier.
  ///
  /// In en, this message translates to:
  /// **'5 GB+ storage'**
  String get onboardingStandardStorage;

  /// Warning line for the Standard tier requirement.
  ///
  /// In en, this message translates to:
  /// **'Standard tier requires 4 GB+ RAM and 5 GB+ storage.'**
  String get onboardingStandardRequires;

  /// Section header for the language settings.
  ///
  /// In en, this message translates to:
  /// **'Language'**
  String get settingsLanguage;

  /// Settings screen title.
  ///
  /// In en, this message translates to:
  /// **'Settings'**
  String get settingsTitle;

  /// Debug information section heading.
  ///
  /// In en, this message translates to:
  /// **'Debug Info'**
  String get settingsDebugInfo;

  /// Label for the active tier in debug details.
  ///
  /// In en, this message translates to:
  /// **'Active Tier'**
  String get settingsDebugActiveTier;

  /// Label for the model path in debug details.
  ///
  /// In en, this message translates to:
  /// **'Model Path'**
  String get settingsDebugModelPath;

  /// Label for model file presence in debug details.
  ///
  /// In en, this message translates to:
  /// **'File Exists'**
  String get settingsDebugFileExists;

  /// Label for the file size in debug details.
  ///
  /// In en, this message translates to:
  /// **'File Size'**
  String get settingsDebugFileSize;

  /// Label for the expected file size in debug details.
  ///
  /// In en, this message translates to:
  /// **'Expected Size'**
  String get settingsDebugExpectedSize;

  /// File size and formatted size value in debug details.
  ///
  /// In en, this message translates to:
  /// **'{bytes} bytes ({size})'**
  String settingsDebugSizeValue(Object bytes, Object size);

  /// Label for the model size check in debug details.
  ///
  /// In en, this message translates to:
  /// **'Matches Size'**
  String get settingsDebugMatchesSize;

  /// Formats one debug detail row.
  ///
  /// In en, this message translates to:
  /// **'{label}: {value}'**
  String settingsDebugRow(Object label, Object value);

  /// Displayed application version.
  ///
  /// In en, this message translates to:
  /// **'BeSmart v1.0.0'**
  String get settingsVersion;

  /// Lite model name.
  ///
  /// In en, this message translates to:
  /// **'Lite'**
  String get settingsLite;

  /// Standard model name.
  ///
  /// In en, this message translates to:
  /// **'Standard'**
  String get settingsStandard;

  /// RAM requirement for Lite.
  ///
  /// In en, this message translates to:
  /// **'3 GB+ RAM'**
  String get settingsLiteRam;

  /// RAM requirement for Standard.
  ///
  /// In en, this message translates to:
  /// **'4 GB+ RAM'**
  String get settingsStandardRam;

  /// Storage requirement for Lite.
  ///
  /// In en, this message translates to:
  /// **'1.5 GB+ storage'**
  String get settingsLiteStorage;

  /// Storage requirement for Standard.
  ///
  /// In en, this message translates to:
  /// **'5 GB+ storage'**
  String get settingsStandardStorage;

  /// Badge on the selected active model.
  ///
  /// In en, this message translates to:
  /// **'Active'**
  String get settingsActive;

  /// Model name and display size on a tier card.
  ///
  /// In en, this message translates to:
  /// **'{modelName} • {size}'**
  String settingsModelSize(Object modelName, Object size);

  /// Description of the Lite tier.
  ///
  /// In en, this message translates to:
  /// **'BeSmart Lite — Fast, lightweight'**
  String get settingsLiteDescription;

  /// Description of the Standard tier.
  ///
  /// In en, this message translates to:
  /// **'BeSmart Standard — Smarter, better reasoning'**
  String get settingsStandardDescription;

  /// Status for an unverified model.
  ///
  /// In en, this message translates to:
  /// **'Model needs a clean download'**
  String get settingsCleanDownloadRequired;

  /// Confirm model tier switch action.
  ///
  /// In en, this message translates to:
  /// **'Switch'**
  String get settingsSwitchAction;

  /// Message shown when switching is refused during generation.
  ///
  /// In en, this message translates to:
  /// **'Wait for the current answer to finish, then switch tiers.'**
  String get settingsWaitForAnswer;

  /// Generic dialog confirmation action.
  ///
  /// In en, this message translates to:
  /// **'OK'**
  String get commonOK;

  /// Confirmation message before deleting a model.
  ///
  /// In en, this message translates to:
  /// **'Remove the downloaded {tier} model? You will need to download it again before chatting.'**
  String settingsDeleteModelConfirmation(Object tier);

  /// Title shown when model deletion fails.
  ///
  /// In en, this message translates to:
  /// **'Delete failed'**
  String get settingsDeleteFailed;

  /// Message listing files that could not be deleted.
  ///
  /// In en, this message translates to:
  /// **'These files could not be removed:\n{files}'**
  String settingsDeleteFailedMessage(Object files);

  /// Message shown when the active model cannot be deleted.
  ///
  /// In en, this message translates to:
  /// **'This model is currently in use. Wait for the current answer to finish, or switch tiers before deleting it.'**
  String get settingsDeleteModelBusyMessage;

  /// Label of the English language radio tile.
  ///
  /// In en, this message translates to:
  /// **'English'**
  String get settingsEnglish;

  /// Label of the French language radio tile.
  ///
  /// In en, this message translates to:
  /// **'Français'**
  String get settingsFrench;

  /// Section header for the model tier selector.
  ///
  /// In en, this message translates to:
  /// **'Model Tier'**
  String get settingsModelTier;

  /// Section header for the model management actions.
  ///
  /// In en, this message translates to:
  /// **'Model Management'**
  String get settingsModelManagement;

  /// Section header for data and chat clearing actions.
  ///
  /// In en, this message translates to:
  /// **'Data'**
  String get settingsData;

  /// Clear-chat confirmation dialog title.
  ///
  /// In en, this message translates to:
  /// **'Clear Chat'**
  String get settingsClearChat;

  /// Clear-chat confirmation dialog body.
  ///
  /// In en, this message translates to:
  /// **'Delete all messages? This cannot be undone.'**
  String get settingsClearChatMessage;

  /// Tier label for the Lite tier.
  ///
  /// In en, this message translates to:
  /// **'Lite Tier'**
  String get settingsLiteTier;

  /// Tier label for the Standard tier.
  ///
  /// In en, this message translates to:
  /// **'Standard Tier'**
  String get settingsStandardTier;

  /// Primary action label for downloading a model.
  ///
  /// In en, this message translates to:
  /// **'Download Model'**
  String get settingsDownloadModel;

  /// Primary action label for deleting a model.
  ///
  /// In en, this message translates to:
  /// **'Delete Model'**
  String get settingsDeleteModel;

  /// Dialog title shown when deleting the active model.
  ///
  /// In en, this message translates to:
  /// **'Model in use'**
  String get settingsDeleteModelInUse;

  /// Dialog title for switching the model tier.
  ///
  /// In en, this message translates to:
  /// **'Switch Model Tier'**
  String get settingsSwitchModelTier;

  /// Body of the switch-tier confirmation dialog.
  ///
  /// In en, this message translates to:
  /// **'Switch from {currentTier} to {newTier}? This will delete the {currentTier} model ({currentSize}) and download the {newTier} model ({newSize}). You\'ll need to wait for the download.'**
  String settingsSwitchConfirmation(Object currentTier, Object newTier, Object currentSize, Object newSize);

  /// Dialog title of the resource warning.
  ///
  /// In en, this message translates to:
  /// **'Resource Warning'**
  String get settingsResourceWarning;

  /// Body of the resource warning dialog.
  ///
  /// In en, this message translates to:
  /// **'Standard tier requires 4 GB+ RAM and 5 GB+ free storage. Your device may not meet these requirements. Continue anyway?'**
  String get settingsResourceWarningMessage;

  /// Retry action label for download failures.
  ///
  /// In en, this message translates to:
  /// **'Retry'**
  String get settingsRetryDownload;

  /// Status line shown when the model is ready.
  ///
  /// In en, this message translates to:
  /// **'{tier} model ready'**
  String settingsModelReady(Object tier);

  /// Status line shown when no model is downloaded.
  ///
  /// In en, this message translates to:
  /// **'{tier} model not downloaded'**
  String settingsModelNotDownloaded(Object tier);

  /// Status line shown while a model is downloading.
  ///
  /// In en, this message translates to:
  /// **'Downloading {tier} model... {progress}%'**
  String settingsDownloadingModel(Object tier, Object progress);

  /// Status line shown when a download failed.
  ///
  /// In en, this message translates to:
  /// **'Download failed'**
  String get settingsDownloadFailed;

  /// Stopped
  String get chatStopped;

  /// Continue
  String get chatContinue;

  /// Not saved
  String get chatNotSaved;

  /// Retry
  String get chatRetry;

  /// Model not ready
  String get chatStatusNotReady;

  /// {model} · offline
  String chatStatusOffline(String model);

  /// Send
  String get chatSend;

  /// Loading the model…
  String get chatModelLoading;

  /// Editing your message
  String get chatEditing;

  /// Not enough free storage
  String get downloadLowStorage;
}

class _AppLocalizationsDelegate extends LocalizationsDelegate<AppLocalizations> {
  const _AppLocalizationsDelegate();

  @override
  Future<AppLocalizations> load(Locale locale) {
    return SynchronousFuture<AppLocalizations>(lookupAppLocalizations(locale));
  }

  @override
  bool isSupported(Locale locale) => <String>['en', 'fr'].contains(locale.languageCode);

  @override
  bool shouldReload(_AppLocalizationsDelegate old) => false;
}

AppLocalizations lookupAppLocalizations(Locale locale) {


  // Lookup logic when only language code is specified.
  switch (locale.languageCode) {
    case 'en': return AppLocalizationsEn();
    case 'fr': return AppLocalizationsFr();
  }

  throw FlutterError(
    'AppLocalizations.delegate failed to load unsupported locale "$locale". This is likely '
    'an issue with the localizations generation tool. Please file an issue '
    'on GitHub with a reproducible sample app and the gen-l10n configuration '
    'that was used.'
  );
}
