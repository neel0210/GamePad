# PokePad Remote — Install & Release Guide

## First Connection in Under 3 Minutes

### 1. Install the Mac Host (1 min)
1. Download `PokePadHost.dmg` from GitHub Releases (or build with `./mac-host/scripts/build_dmg.sh`).
2. Drag **PokePad Host.app** into `/Applications` and launch it (it appears in your menu bar).
3. On first run, grant:
   - **Screen Recording** (*System Settings → Privacy & Security → Screen Recording*)
   - **Accessibility** (*System Settings → Privacy & Security → Accessibility*)
   - **Local Network** (click Allow when prompted)

### 2. Sideload the Android APK (1 min)
1. Download `app-release.apk` (or `app-debug.apk`) onto your Android 8.0+ phone.
2. Open the `.apk` file and allow **"Install unknown apps"** for your browser/file manager if prompted.
3. Launch **PokePad Remote**.

### 3. Pair & Play (1 min)
1. On your Mac menu bar icon, click **Start Host** → **Pair Phone** to show the 6-digit PIN & QR code.
2. On Android, tap your Mac in **Available Mac Hosts** (or enter its IP in **Manual Mac IP**), enter the 6-digit PIN, and tap **Play**.

---

## Release Signing (Maintainers)

### Android Keystore (Never Commit!)
Generate a release keystore once locally:
```bash
keytool -genkeypair -v -keystore release.jks -alias pokepad \
  -keyalg RSA -keysize 2048 -validity 10000
```
Create `android-app/keystore.properties` (already in `.gitignore`):
```properties
storeFile=../release.jks
storePassword=YOUR_STORE_PASSWORD
keyAlias=pokepad
keyPassword=YOUR_KEY_PASSWORD
```
Build the signed release APK:
```bash
cd android-app
./gradlew assembleRelease
```

### macOS Signing & Notarization
```bash
export DEVELOPER_ID_APP="Developer ID Application: Your Name (TEAMID)"
export NOTARY_KEYCHAIN_PROFILE="pokepad-notary"
cd mac-host
./scripts/build_dmg.sh
```
