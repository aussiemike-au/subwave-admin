# Privacy policy: Station Admin for SubWave

_Last updated: 24 December 2026_

Station Admin for SubWave ("the app") is an independent iPhone and Android app for people who run
their own SubWave internet radio station. This policy explains what the app does with information.

## The short version

The app collects nothing about you. It has no accounts, no analytics, no advertising and no
tracking. It only talks to the radio station you point it at.

## What the app stores on your device

- **Your station's address** (and an optional home-network address), so it knows where to connect.
- **A pairing token** issued by your station when you pair the device. It is kept in the iOS Keychain
  or Android Keystore and is only ever sent to your station. You can revoke it at any time from your
  station's web admin, or by tapping **Unpair** in the app.
- **App preferences**, such as refresh intervals, and a short local log of restart actions you took.
- **An optional ops-bridge address and token**, only if you set one up for your own home network.

None of this leaves your device except to go to your own station (or your own ops bridge).

## What the app sends, and to whom

- **Your station:** the app requests the station's public and admin information (what's on air, the
  queue, listener counts and similar) and sends the actions you choose (for example skip, play a jingle
  or start a takeover). Your station is run by you, so this information stays with you.
- **The stream:** if you use the built-in monitor, the app plays your station's audio stream like any
  other listener.
- **Nobody else.** The app does not send data to the app's developer or any third party.

## Information about your listeners

Depending on your station's settings and the permissions you pair with, the app can show listener
information your station already holds, such as listener counts, approximate countries and, with the
admin permission, connection details. This is shown on your device only and is not stored or shared
by the app.

## Children

The app is a tool for radio station operators and is not directed at children.

## Changes

If this policy changes, the new version will be published at this address with a new date.

## Contact

Questions about this policy: open an issue at
https://github.com/aussiemike-au/subwave-admin/issues
