# Android port of Equinox Admin (SUB/WAVE Admin)

Native Kotlin + Jetpack Compose port of the iOS app in `../EquinoxControl`.
Started 24 Dec 2026. Package: `app.equinoxradio.admin` (debug builds: `.debug`).

## Toolchain (Mac)
- JDK: `/opt/homebrew/opt/openjdk@17` (Homebrew, keg-only: set `JAVA_HOME`).
- SDK: `~/Library/Android/sdk` (platform 36, build-tools 36.0.0, emulator, `system-images;android-36;google_apis;arm64-v8a`).
  Setup script: `~/android-setup.sh`, log `~/android-setup.log`. AVDs: `EquinoxPhone`, `EquinoxTablet`.
- Versions: AGP 9.5.3, Kotlin 2.5.0, Compose BOM 2026.12.00, Media3 1.11.2, OkHttp 5.5.1, kotlinx.serialization 1.13.0.
- Jack Road Neighbours (Expo/EAS) is a separate app in the same Play Console; nothing shared but the account.

## Mapping (iOS → Android)
| iOS | Android |
|---|---|
| Models/*.swift | data/Models.kt, data/Json.kt |
| Networking/AdminAccess, Keychain | net/AdminAccess.kt, net/SecureStore.kt (Android Keystore AES-GCM) |
| Networking/SubWaveClient | net/SubWaveClient.kt (OkHttp, suspend) |
| Networking/OpsBridgeClient, CountryLookup | net/OpsBridgeClient.kt |
| Settings/AppSettings | AppSettings.kt (SharedPreferences + Compose state) |
| Setup/* | ui/setup/ |
| Live/* | ui/live/ |
| Producer/* | ui/producer/ |
| Stats/* | ui/stats/ |
| Debug/* | ui/debug/ |
| Settings/SettingsView | ui/settings/ |
| Monitor/* | monitor/ (Media3 ExoPlayer + MediaSessionService) |
| Support/AppLock | AppLock.kt (BiometricPrompt, device credential fallback) |

State holders are plain classes with Compose `mutableStateOf`, polled from
`LaunchedEffect` while a screen is visible (mirrors iOS `.task(id:)`).

## Release signing
`android/keystore.properties` (git-ignored) holds `storeFile` and `keyAlias`;
passwords come from `EQX_STORE_PASSWORD` / `EQX_KEY_PASSWORD` env vars. Michael creates the keystore himself.
