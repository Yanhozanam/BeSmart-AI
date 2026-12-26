// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for French (`fr`).
class AppLocalizationsFr extends AppLocalizations {
  AppLocalizationsFr([String locale = 'fr']) : super(locale);

  @override
  String get appTitle => 'BeSmart';

  @override
  String get appStartupLoading => 'BeSmart se prépare…';

  @override
  String get appStartupSlowLoad => 'Prend plus de temps que d\'habitude';

  @override
  String get appStartupRetry => 'Réessayer';

  @override
  String get chatGreetingMorning => 'Bonjour';

  @override
  String get chatGreetingAfternoon => 'Bon après-midi';

  @override
  String get chatGreetingEvening => 'Bonsoir';

  @override
  String get chatHowCanIHelp => 'Comment puis-je vous aider à étudier aujourd\'hui ?';

  @override
  String get chatThinking => 'BeSmart réfléchit...';

  @override
  String get chatAskAnything => 'Demandez n\'importe quoi...';

  @override
  String get chatStopGenerating => 'Arrêter la génération';

  @override
  String get chatClearAll => 'Tout effacer';

  @override
  String get chatNewChat => 'Nouvelle discussion';

  @override
  String get chatOpenSettings => 'Ouvrir les paramètres';

  @override
  String get chatClearChat => 'Effacer la discussion';

  @override
  String get chatClearChatMessage => 'Supprimer tous les messages ? Cette action est irréversible.';

  @override
  String get chatCancel => 'Annuler';

  @override
  String get chatClear => 'Effacer';

  @override
  String get chatDelete => 'Supprimer';

  @override
  String get chatVoiceComingSoon => 'La saisie vocale arrive';

  @override
  String chatAttachmentComingSoon(Object type) {
    return 'L\'ajout de $type arrive';
  }

  @override
  String get chatNoRecentAttachments => 'Aucune pièce jointe récente';

  @override
  String get chatSuggestionExplainConcept => 'Expliquer un concept';

  @override
  String get chatSuggestionExplainPrompt => 'Expliquez le concept de ';

  @override
  String get chatSuggestionSummarize => 'Résumer ce texte';

  @override
  String get chatSuggestionSummarizePrompt => 'Résumez le suivant : ';

  @override
  String get chatSuggestionQuiz => 'Interrogez-moi sur un sujet';

  @override
  String get chatSuggestionQuizPrompt => 'Interrogez-moi sur le sujet de ';

  @override
  String get chatSuggestionHelpWriteEssay => 'Aidez-moi à écrire une dissertation';

  @override
  String get chatSuggestionHelpWriteEssayPrompt => 'Aidez-moi à écrire une dissertation sur ';

  @override
  String get chatMessageLabel => 'Message';

  @override
  String get chatEditMessage => 'Modifier';

  @override
  String get chatDeleteMessage => 'Supprimer le message ?';

  @override
  String get chatDeleteMessageContent => 'Cette action est irréversible.';

  @override
  String get chatRegenerate => 'Régénérer';

  @override
  String get chatCopy => 'Copier';

  @override
  String get chatCopiedToClipboard => 'Copié dans le presse-papiers';

  @override
  String get chatModelError => 'Erreur de modèle';

  @override
  String get chatModelNotDownloaded => 'Modèle non téléchargé';

  @override
  String get chatModelErrorMessage => 'Le modèle IA n\'a pas pu charger. Essayez de le recharger ou de le retélécharger.';

  @override
  String get chatModelNotDownloadedMessage => 'Téléchargez le modèle IA pour obtenir de vraies réponses IA. Fonctionne entièrement hors ligne après le téléchargement.';

  @override
  String get chatReloadModel => 'Recharger le modèle';

  @override
  String get chatDownloadModel => 'Télécharger le modèle';

  @override
  String chatModelDownloading(Object tier, Object progress) {
    return 'Téléchargement du modèle $tier... $progress%';
  }

  @override
  String chatModelReady(Object modelName) {
    return '$modelName prêt';
  }

  @override
  String get chatModelErrorAction => 'Corriger';

  @override
  String get chatModelDownloadAction => 'Télécharger';

  @override
  String get downloadCancel => 'Annuler';

  @override
  String get downloadCancelDownload => 'Annuler le téléchargement ?';

  @override
  String get downloadCancelDownloadMessage => 'Le téléchargement sera annulé et vous pourrez le réessayer plus tard.';

  @override
  String get downloadKeepDownloading => 'Continuer le téléchargement';

  @override
  String get downloadRetryButton => 'Réessayer';

  @override
  String get downloadVerifyExisting => 'Vérifier le fichier existant';

  @override
  String get downloadSettingUp => 'BeSmart se prépare';

  @override
  String get downloadPreparingModel => 'Le modèle IA se prépare...\nAssurez-vous d\'être connecté au bon réseau WiFi.';

  @override
  String downloadLargeDownload(Object size) {
    return 'Téléchargement important (~$size). WiFi fortement recommandé.';
  }

  @override
  String get downloadVerifying => 'Vérification du modèle installé...\nCela vérifie le fichier déjà présent sur votre téléphone.';

  @override
  String get downloadLoadFailed =>
      'Modèle téléchargé mais impossible à charger.\nTouchez Réessayer.';

  @override
  String get downloadIntegrityFailed => 'Le modèle installé a échoué à son contrôle d\'intégrité.\nAppuyez sur « Réessayer » pour télécharger une copie propre.';

  @override
  String get downloadInterrupted => 'Téléchargement interrompu.\nAppuyez sur « Réessayer » pour réessayer.';

  @override
  String get downloadPleaseWait => 'Veuillez patienter, BeSmart se prépare.\nAssurez-vous d’etre connecté au bon réseau WiFi.';

  @override
  String get downloadCancelVerification => 'Annuler la vérification';

  @override
  String downloadProgressSize(Object received, Object total) {
    return '$received / $total';
  }

  @override
  String downloadProgressPercent(Object percent) {
    return '$percent %';
  }

  @override
  String get chatTitle => '�tudier avec BeSmart';

  @override
  String get chatMenu => 'Menu';

  @override
  String get chatMenuSettings => 'Param�tres';

  @override
  String get chatComingSoon => 'Bientôt disponible';

  @override
  String get chatAddToChat => 'Ajouter à la discussion';

  @override
  String get chatRecent => 'Récent';

  @override
  String get chatModelErrorHint => 'Erreur de modèle — appuyez pour corriger';

  @override
  String get chatModelNotDownloadedHint => 'Modèle non téléchargé — besoin d\'IA ?';

  @override
  String get chatAttachmentPhoto => 'Photo';

  @override
  String get chatAttachmentPhotoHint => 'Choisir dans la galerie';

  @override
  String get chatAttachmentCamera => 'Appareil photo';

  @override
  String get chatAttachmentCameraHint => 'Prendre une photo';

  @override
  String get chatAttachmentFile => 'Fichier';

  @override
  String get chatAttachmentFileHint => 'Joindre un document';

  @override
  String get chatAttachmentVoice => 'Voix';

  @override
  String get chatAttachmentVoiceHint => 'Enregistrer un message vocal';

  @override
  String get onboardingWorksOffline => 'Fonctionne hors ligne';

  @override
  String get onboardingNoInternet => 'Pas d\'internet ? Aucun problème.';

  @override
  String get onboardingNoProblem => 'Pas d\'internet ? Aucun problème.\nBeSmart fonctionne entièrement sur votre téléphone.\nAucun frais de données, aucun suivi.';

  @override
  String get onboardingDataStaysPrivate => 'Vos données restent privées';

  @override
  String get onboardingAllAIProcessing => 'Toute l\'IA se passe sur l\'appareil.\nRien ne quitte votre téléphone.\nAucun compte nécessaire — téléchargez et allez.';

  @override
  String get onboardingChooseModel => 'Choisissez votre modèle';

  @override
  String get onboardingNext => 'Suivant';

  @override
  String get onboardingContinueButton => 'Continuer';

  @override
  String get onboardingPickModelSize => 'Choisissez la taille qui correspond à votre téléphone';

  @override
  String get onboardingRecommended => 'Recommandé';

  @override
  String get onboardingLiteDescription => 'BeSmart Lite — Rapide, léger';

  @override
  String get onboardingLiteTier => 'Niveau Lite';

  @override
  String get onboardingStandardTier => 'Niveau Standard';

  @override
  String onboardingModelSize(Object modelName, Object size) {
    return '$modelName • $size';
  }

  @override
  String get onboardingStandardDescription => 'BeSmart Standard — Plus intelligent, meilleur raisonnement';

  @override
  String get onboardingLiteRam => '3 Go+ RAM';

  @override
  String get onboardingStandardRam => '4 Go+ RAM';

  @override
  String get onboardingLiteStorage => '1,5 Go+ stockage';

  @override
  String get onboardingStandardStorage => '5 Go+ stockage';

  @override
  String get onboardingStandardRequires => 'Le niveau Standard nécessite 4 Go de RAM et 5 Go de stockage.';

  @override
  String get settingsLanguage => 'Langue';

  @override
  String get settingsTitle => 'Paramètres';

  @override
  String get settingsDebugInfo => 'Infos de débogage';

  @override
  String get settingsDebugActiveTier => 'Niveau actif';

  @override
  String get settingsDebugModelPath => 'Chemin du modèle';

  @override
  String get settingsDebugFileExists => 'Fichier présent';

  @override
  String get settingsDebugFileSize => 'Taille du fichier';

  @override
  String get settingsDebugExpectedSize => 'Taille attendue';

  @override
  String settingsDebugSizeValue(Object bytes, Object size) {
    return '$bytes octets ($size)';
  }

  @override
  String get settingsDebugMatchesSize => 'Taille conforme';

  @override
  String settingsDebugRow(Object label, Object value) {
    return '$label : $value';
  }

  @override
  String get settingsVersion => 'BeSmart v1.0.0';

  @override
  String get settingsLite => 'Lite';

  @override
  String get settingsStandard => 'Standard';

  @override
  String get settingsLiteRam => 'RAM : 3 Go ou plus';

  @override
  String get settingsStandardRam => 'RAM : 4 Go ou plus';

  @override
  String get settingsLiteStorage => 'Stockage : 1,5 Go ou plus';

  @override
  String get settingsStandardStorage => 'Stockage : 5 Go ou plus';

  @override
  String get settingsActive => 'Actif';

  @override
  String settingsModelSize(Object modelName, Object size) {
    return '$modelName � $size';
  }

  @override
  String get settingsLiteDescription => 'BeSmart Lite — Rapide et léger';

  @override
  String get settingsStandardDescription => 'BeSmart Standard — Plus performant, meilleur raisonnement';

  @override
  String get settingsCleanDownloadRequired => 'Le modèle doit être téléchargé à nouveau';

  @override
  String get settingsSwitchAction => 'Changer';

  @override
  String get settingsWaitForAnswer => 'Attendez la fin de la réponse en cours avant de changer de niveau.';

  @override
  String get commonOK => 'OK';

  @override
  String settingsDeleteModelConfirmation(Object tier) {
    return 'Supprimer le modèle $tier téléchargé ? Vous devrez le télécharger à nouveau avant de discuter.';
  }

  @override
  String get settingsDeleteFailed => 'Échec de la suppression';

  @override
  String settingsDeleteFailedMessage(Object files) {
    return 'Impossible de supprimer ces fichiers :\n$files';
  }

  @override
  String get settingsDeleteModelBusyMessage => 'Ce modèle est en cours d\'utilisation. Attendez la fin de la réponse ou changez de niveau avant de le supprimer.';

  @override
  String get settingsEnglish => 'Anglais';

  @override
  String get settingsFrench => 'Fran�ais';

  @override
  String get settingsModelTier => 'Niveau de modèle';

  @override
  String get settingsModelManagement => 'Gestion du modèle';

  @override
  String get settingsData => 'Données';

  @override
  String get settingsClearChat => 'Effacer la discussion';

  @override
  String get settingsClearChatMessage => 'Supprimer tous les messages ? Cette action est irréversible.';

  @override
  String get settingsLiteTier => 'Niveau Lite';

  @override
  String get settingsStandardTier => 'Niveau Standard';

  @override
  String get settingsDownloadModel => 'Télécharger le modèle';

  @override
  String get settingsDeleteModel => 'Supprimer le modèle';

  @override
  String get settingsDeleteModelInUse => 'Modèle en cours d\'utilisation';

  @override
  String get settingsSwitchModelTier => 'Changer de niveau de modèle';

  @override
  String settingsSwitchConfirmation(Object currentTier, Object newTier, Object currentSize, Object newSize) {
    return 'Passer de $currentTier à $newTier ? Cela supprimera le modèle $currentTier ($currentSize) et téléchargera le modèle $newTier ($newSize). Vous devrez attendre le téléchargement.';
  }

  @override
  String get settingsResourceWarning => 'Avertissement de ressources';

  @override
  String get settingsResourceWarningMessage => 'Le niveau Standard nécessite 4 Go de RAM et 5 Go de stockage libre. Votre appareil peut ne pas remplir ces conditions. Continuer quand même ?';

  @override
  String get settingsRetryDownload => 'Réessayer';

  @override
  String settingsModelReady(Object tier) {
    return 'Modèle $tier prêt';
  }

  @override
  String settingsModelNotDownloaded(Object tier) {
    return 'Modèle $tier non téléchargé';
  }

  @override
  String settingsDownloadingModel(Object tier, Object progress) {
    return 'Téléchargement du modèle $tier... $progress%';
  }

  @override
  String get settingsDownloadFailed => 'Échec du téléchargement';

  @override
  String get chatStopped => 'Interrompu';

  @override
  String get chatContinue => 'Continuer';

  @override
  String get chatNotSaved => 'Non enregistré';

  @override
  String get chatRetry => 'Réessayer';

  @override
  String get chatStatusNotReady => 'Modèle non prêt';

  @override
  String chatStatusOffline(String model) {
    return '$model · hors ligne';
  }

  @override
  String get chatSend => 'Envoyer';

  @override
  String get chatModelLoading => 'Chargement du modèle…';

  @override
  String get chatEditing => 'Modification de votre message';

  @override
  String get downloadLowStorage => 'Espace de stockage insuffisant. Libérez de la place, puis touchez Réessayer.';
}
