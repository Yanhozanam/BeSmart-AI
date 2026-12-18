# Release signing (one-time setup, about 10 minutes)

Why: every APK must be signed with the **same permanent key**. Without it, Android
refuses to install a new version over an old one ("App not installed").

## 1. Create your key (on your own computer, once)

Open a terminal (PowerShell) in any folder. `keytool` comes with Android Studio / Java:

```
keytool -genkeypair -v -keystore besmart-release.jks -alias besmart -keyalg RSA -keysize 2048 -validity 10000
```

Choose a strong password (use the same for the store and the key if asked). Answer the questions
with your details. **Back up `besmart-release.jks` and the password in two safe places
(for example a USB stick and your private email). If you lose them, you can never update the app
for people who installed it.** Never commit the file to GitHub.

## 2. Turn the key into text (PowerShell)

```
[Convert]::ToBase64String([IO.File]::ReadAllBytes("besmart-release.jks")) | Set-Clipboard
```

## 3. Add 4 secrets in GitHub

Repository -> Settings -> Secrets and variables -> Actions -> New repository secret:

| Secret name | Value |
|---|---|
| `ANDROID_KEYSTORE_BASE64` | paste the text from step 2 |
| `ANDROID_KEYSTORE_PASSWORD` | your keystore password |
| `ANDROID_KEY_ALIAS` | `besmart` |
| `ANDROID_KEY_PASSWORD` | your key password |

## 4. Done

The next build signs the APK with your key. The release notes show "Signed with: release key"
and include SHA-256 checksums so students can verify the file.

Note: phones that have an older (debug-signed) build must uninstall it once.
Uninstalling also deletes the downloaded model, so tell students before the first signed release.
