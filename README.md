# Station Admin for SubWave

Run your [SubWave](https://github.com/perminder-klair/subwave) internet radio station from your phone.
Native apps for **iPhone** (SwiftUI) and **Android** (Kotlin, Jetpack Compose).

See what's on air and what's coming next, shape the next mix, fire your jingles at exactly the right
moment, take over the schedule with a show, and keep an eye on listeners and station health,
all without opening a laptop.

> Station Admin is an independent app. It isn't made by, or affiliated with, the SubWave developers.

## Get the app

- **iPhone:** join the public beta on TestFlight: **https://testflight.apple.com/join/pX9NszKK**
- **Android:** in testing on Google Play, coming soon. Open an issue if you'd like to help test.

Free and open source. No accounts, no ads, no tracking ([privacy policy](PRIVACY.md)).

<p align="center">
  <img src="docs/screenshots/ios-live.png" width="200" alt="Live: show, slot timer and now playing">
  <img src="docs/screenshots/ios-seams.png" width="200" alt="Seams: shape the next mix">
  <img src="docs/screenshots/ios-producer.png" width="200" alt="Producer: skip, pick next, takeover and jingle pads">
  <img src="docs/screenshots/ios-stats.png" width="200" alt="Stats: listeners over 24 hours">
</p>

## What it does

**Live**
- What's on air: the show, host, slot countdown, now playing with artwork, progress, genre, BPM and key.
- Why the DJ picked the track, the queue, recently played, and the booth feed (everything the DJ said on air).
- Listeners now and at peak, sessions by country, requests and likes.

**Seams: shape the next mix**
- Shows the next transition: the two tracks, when it happens and the BPM gap.
- Tap a style to tell the mixer how the next track comes in (crossfade, sweep, blend, dissolve, chop)
  or how the current one goes out (washout, loop). Touch and hold any style to hear what it does.

**Producer**
- **Skip** the current track, or **pick next** from five suggestions (show playlist, sounds-like, new, or search).
- **Takeover**: put any show on air now for a set time, with a warning if the current track would
  run past it.
- **Jingle pads** for your station's own sound effects. Tap to play over the music now, or touch and hold
  to time it: in 30 s, 1 min, 2 min, at the end of this track, or just after the next one starts.

**Stats**: listeners over 1 hour to 60 days, sessions by day, countries, referrers, requests, likes,
and how the station's AI and voice are performing.

**Debug**: Doctor health checks and a **restart ladder** from least to most disruptive. Every step says
exactly what listeners will hear, and the disruptive ones need Face ID or a screen lock plus press-and-hold.

**Monitor**: listen to your own stream from any tab, with what you're hearing and how far behind live it is.

## Getting started

You need a SubWave station on **v1.38 or later**.

1. Open the app and enter your station's address (for example `myradio.app`, or a LAN address like
   `http://192.168.1.20:7700`).
2. In your station's web admin go to **System → Connect → Access → Pair a device**, tick
   **read, air, shows and stream**, and make a pairing code.
3. Type the 6 digits into the app within 5 minutes.

The phone gets its own key, so no admin password is stored on it, and you can revoke it from the web
admin at any time. A setup wizard walks through all of this, with pictures, on first launch.

<p align="center">
  <img src="docs/screenshots/ios-setup-welcome.png" width="200" alt="Setup wizard">
  <img src="docs/screenshots/android-pair.png" width="200" alt="Pairing guide (Android)">
  <img src="docs/screenshots/android-seam-info.png" width="200" alt="Touch and hold a style to see what it does (Android)">
  <img src="docs/screenshots/ios-debug.png" width="200" alt="Debug: health and restart ladder">
</p>

### What each permission is for

| Scope | Lets the phone |
|---|---|
| `read` | See what's on air, the queue, seams, listener countries and stats |
| `air` | Shape mixes, skip, pick next and play jingles |
| `shows` | Start and end takeovers |
| `stream` | Restart the mixer and start or stop the stream |
| `admin` (optional) | See live connections, Doctor results and other private station details |

## Privacy and security

- Pairing uses a per-device token, stored in the iOS Keychain or the Android Keystore.
- The app talks only to your station (and, if you set it up, your own LAN ops bridge). No analytics, no
  third-party services.
- The app can be locked behind Face ID, Touch ID or your screen lock.
- Admin polling never retries a rejected sign-in, so it can't lock you out of your own station.

## Building

**iOS**: open `EquinoxControl.xcodeproj` in Xcode 26 or later, and run the `EquinoxControl` scheme.
Tests: `xcodebuild test -scheme EquinoxControl -destination 'platform=iOS Simulator,name=iPhone 17 Pro'`.

**Android**: in `android/`, with JDK 17 and the Android SDK:

```sh
./gradlew :app:assembleDebug        # debug build
./gradlew :app:testDebugUnitTest    # unit tests
./gradlew :app:assembleQa           # release-like (shrunk) build, debug-signed
```

Release builds read the signing key's path from an untracked `android/keystore.properties`
(`storeFile=…`, `keyAlias=…`) and the passwords from the `EQX_STORE_PASSWORD` / `EQX_KEY_PASSWORD`
environment variables. See [`android/PORTING.md`](android/PORTING.md) for how the Android code maps to iOS.

## Repository layout

| Path | What's there |
|---|---|
| `EquinoxControl/` | iOS app (SwiftUI) |
| `EquinoxControlTests/` | iOS tests |
| `android/` | Android app (Kotlin, Compose) |
| `Fixtures/` | Captured station responses used by tests on both platforms |
| `ops-bridge/` | Optional LAN-only Docker helper for container restarts |
| `docs/` | API map, design notes and screenshots |
