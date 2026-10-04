# Community release plan

*Written 4 Oct 2026. A plan only: no code has changed. Facts are checked against SUB/WAVE v1.16.0 (`reference/subwave`) and this repo at commit `9bfd122` plus the uncommitted Phase 5 work.*

The goal is to publish this app to the SUB/WAVE community. This document covers four questions:

1. How to make the ops bridge optional.
2. Which Equinox-specific values need to become settings.
3. How to comply with the community rule about admin passwords.
4. Whether to publish as open source on GitHub or on the App Store.

## Summary

- **The admin-password rule is the deciding issue.** The `/apps` directory says: "No app should ever ask you for your station's admin password." This app's value is operator control, and at v1.16.0 every operator route needs that password. Sub Wave's own native app already covers listeners well, so a public-only version would add little.
- **Recommended path:**
  1. Ask the Sub Wave maintainers before listing.
  2. Propose scoped app tokens upstream.
  3. Meanwhile, offer the bridge as an operator-side credential holder, if the maintainers agree it satisfies the rule.
- **The bridge is already mostly optional.** Phases 1–4 work without it. What's left is making it describe its own capabilities, and taking container names and RunPod out of the code.
- **Publish open source on GitHub first,** from a fresh repository with private Equinox material removed. Then a TestFlight public beta. The App Store only once the auth question is settled and API drift is manageable: Sub Wave released 12 minor versions between 5 Aug and 14 Sep 2026.

## 1. Making the bridge optional

### What needs the bridge today

| Feature | Without the bridge | With the bridge |
|---|---|---|
| Live, Producer, Stats, Debug Tiers 1–3, Monitor | Works (Sub Wave API only) | Same |
| Debug Tiers 4–5 (container and stack restarts) | Disabled, with a "set up the bridge" note | Works |
| Container state, health, uptime, stopped containers | Running containers only, from `/system` | Full list |
| RunPod endpoint health | Not shown | Shown |
| Listener countries on connections | Not shown | Shown when real IPs arrive |

In the code, every bridge feature is already gated on `OpsBridgeClient.isConfigured` (`EquinoxControl/Networking/OpsBridgeClient.swift`). Without a bridge URL and token, the app never contacts one.

### What to change

1. **Capability discovery.** Add a bridge route such as `GET /capabilities` (authenticated), returning which modules are on (`docker`, `runpod`, `geoip`) and the container roles it manages. The app shows only what the bridge reports, instead of assuming Equinox's set.
2. **Container names come from the bridge, by role.** The bridge's allowlist (`ops-bridge/bridge.mjs` `ALLOWED`, `STACK_ORDER`) and the app's ladder (`EquinoxControl/Debug/RestartLadder.swift` `container`) hard-code Equinox's names. Generalise this:
   - **Role-based config:** the bridge takes a mapping in `.env` (for example `ROLE_CONTROLLER=sub-wave-controller`), with defaults that match upstream `docker-compose.yml`.
   - **Generated proxy template:** the haproxy template is generated from the same list at startup instead of being hand-edited. Today's two-layer allowlist depends on the two lists matching.
   - **App ladder from roles:** the app builds the Tier 4–5 rows from the roles the bridge reports. A station without a TTS adapter simply has no "Restart TTS adapter" row.
3. **Deployment shapes.** Upstream has three:
   - **Default compose:** what the bridge assumes today.
   - **BYO-proxy compose:** container names may differ, so the role mapping covers it.
   - **All-in-one image:** Unraid, one container. There's nothing to restart individually; the bridge should report only `stack` there, or Docker off.

   A bare-metal install has no Docker at all, so the Docker module is off and the bridge offers GeoIP and RunPod only, or isn't worth installing.
4. **RunPod becomes an optional module.** It exists because Equinox's "remote" TTS engine is a RunPod endpoint behind a custom adapter. Other stations' "remote" engine can be anything. Keep it, but off unless `RUNPOD_API_KEY` is set, and label it in the app as "Remote voice endpoint (RunPod)" only when present.
5. **GeoIP: propose it upstream instead.** Sub Wave already has a listener-country chain for beacons (`broadcast/listener-country.ts`, with an optional offline MMDB at `GEOIP_DB_PATH`). Adding `country` to `/listeners/connections` rows using that same chain would remove this module's reason to exist, and would help the web admin too. Until then, keep it in the bridge.
6. **Ship the bridge as its own versioned release,** with a compatibility note ("bridge 1.x works with app 1.x"). The single-file, zero-dependency form is a strength for community operators: there's nothing to build and little to audit.

## 2. Equinox-specific values that must become settings

The app already reads most station behaviour from the server: timezone, stream mount, buffer, pause policy, shows and personas. These are what's still Equinox-specific.

### Values in the app

| Value | Where | Becomes |
|---|---|---|
| Public URL `https://equinoxradio.app/api` | `Settings/AppSettings.swift` (`defaultPublicURL`) | First-run setup: "Station address". No default |
| LAN URL `http://192.168.2.11:7700/api` | `Settings/AppSettings.swift`, `Settings/SettingsView.swift` | Optional per-station setting, empty by default |
| Bridge URL and port `7720` | `Settings/SettingsView.swift` prompt; `ops-bridge/docker-compose.yml` | Per-station setting; the port goes into the bridge's `.env` |
| Container names | `Debug/RestartLadder.swift`, `ops-bridge/bridge.mjs`, `haproxy.cfg.template` | Bridge roles (§1) |
| RunPod endpoint `ot8rqceudp6niq` | `ops-bridge/.env.example`, `bridge.mjs` default | Bridge `.env` only, no default |
| TTS engine labels: `remote` → "RunPod", `cloud` → "ElevenLabs" | `Debug/DebugPanels.swift`, `Stats/StatsView.swift` | Neutral labels ("Remote", "Cloud: <provider>" from `/debug.tts.spoken.provider`) |
| Fallback timezone `Australia/Melbourne` | `Support/Formatting.swift`, `Stats/StatsModel.swift` | The phone's timezone until the station reports one |
| Name "Equinox Control" and "Equinox Radio" | `RootView.swift`, `Support/AppLock.swift`, `Monitor/*.swift`, `Support/Formatting.swift` | The app's community name; the station name from `/state.station.name` |
| Brand colours (indigo, pink, amber) | `Support/Theme.swift` | Neutral app chrome, plus the station's own theme from the public `/themes` route (as Sub Wave's native app does with its theme tokens) |
| Bundle ID `app.equinoxradio.EquinoxControl`, Keychain service, Monitor user agent `EquinoxControl/…` | `project.pbxproj`, `Support/Keychain.swift`, `Support/MonitorIdentity.swift` | A community bundle ID and names (choose with §4) |
| Display name "SUB/WAVE Admin" | `project.pbxproj` | Needs the maintainer's permission to use the SUB/WAVE name (§4) |
| "Built against SUB/WAVE v1.16.0" | `Settings/SettingsView.swift`, `Models/LiveModels.swift` | A tested-version range, shown with the station's version if it ever exposes one (v1.16.0 has no version route) |

### Equinox-specific wording to rewrite

- **Audience caption:** "the landing page doesn't send the session beacon yet" (`Stats/StatsView.swift`). This is Equinox's landing page. Make it generic: "Counts sessions from players that send the beacon."
- **Proxy notes:** "proxy Changes 2–3 are parked" (`Stats/StatsView.swift`), "the proxy proposal" (`Live/LiveFeeds.swift`), and code comments naming `PROXY_PROPOSAL`. Replace with a generic "addresses behind a proxy show as 'via proxy'".
- **Ladder note:** "The fallback is off at Equinox" (`Debug/RestartLadder.swift`). Read `/debug.tts.fallback.enabled` and word it from that.
- **Audit caption:** "kept on Docker1" (`Debug/DebugPanels.swift`). Use "kept on the bridge's host".
- **Proxy-hop guess:** `ListenerDisplay.isProxyHop` treats every private IP as a proxy hop. That's right at Equinox, but wrong for a LAN listener on another station. Use the station's own `trustedProxies` from `/listeners/connections` instead.

### Multi-station

Sub Wave's own app supports several stations. A community operator console should too. Each station profile holds its URLs, credentials or token, bridge settings, and cached policy. Keychain items are keyed per station, and the admin lockout state is per station.

### Material that must not be published

- **Station data in fixtures:** `Fixtures/*.json` are real Equinox responses. IPs are redacted, but they still contain listener request text, likes, show and persona names, and library details. Replace them with synthetic fixtures generated from a throwaway station before publishing. Keep the real ones private.
- **Private docs:** `EQUINOX_ADMIN_SPEC.md`, `docs/PROXY_PROPOSAL.md` and parts of `docs/API_MAP.md` describe Equinox's home network: LAN IPs, host paths, container layout and the redacted admin username. Split out a generic API map; keep the rest private.
- **Git history:** the history contains all of the above. Publish from a fresh repository, or a filtered history, not this one.
- **Apple team ID:** the development team ID `TTU8ANZ72W` is in `project.pbxproj`. It isn't a secret, but community builds should use their own team ID.

## 3. The admin-password rule

### What the rule says, and where

> "These are built and maintained by their authors, not by us. A listing is not a review. **No app should ever ask you for your station's admin password**, and there is a report link on the page if one does."

This is from the SUB/WAVE news post "Put your app on the shelf" (3 Aug 2026), `web/content/news/2026-08-03-put-your-app-on-the-shelf.md`, line 31, announcing the `/apps` directory.

### Why it's hard for this app

- **No alternative credential.** At v1.16.0 there are three auth classes (`docs/api.md`): public, station (the listener password, which gates only `GET /similar-tracks`), and admin (HTTP Basic, one `ADMIN_USER`/`ADMIN_PASS` pair). There are no scoped, revocable or per-app tokens.
- **What needs admin in this app:**
  - **Live tab:** slot time left, the why-panel's intent and script, connections, requests and likes.
  - **Producer tab:** Skip, Pick next and Takeover. Only "Sounds like this" is station-gated.
  - **Stats tab:** all of it.
  - **Debug tab:** all of it.

  Public routes cover the rest of the Live tab, the Monitor, and listener requests.
- **The listener side is already served.** Sub Wave's own native app (`app/`, iOS and Android) is multi-station and has background audio, lock screen, CarPlay, a Live Activity, requests and schedule. A public-only version of this app would mostly duplicate it.

### A relevant precedent

Sub Wave's own MCP server, built in the upstream repo and listed on `/apps`, does need the admin password. The operator puts it in environment variables on their own machine (`SUBWAVE_ADMIN_USER`, `SUBWAVE_ADMIN_PASS`; `mcp-subwave/README.md`). So "ask" plausibly means an app's UI collecting the password, not an operator configuring their own service. **That's our reading, not the maintainers'. Confirm it with them.**

### Options

| Option | How it works | Complies? | Value | Effort and risk |
|---|---|---|---|---|
| **A. Public-only build** | Ship only what public routes allow: Live (partial), Monitor, schedule, requests | Yes | Low (overlaps the official app) | Low |
| **B. Scoped app tokens upstream** | Contribute named, revocable tokens to Sub Wave, created in the admin UI, with scopes such as `read`, `producer` and `ops`, and their own lockout bucket. The app asks for a token, never the password | Yes, and it fixes the rule's cause for every app | High | Needs maintainer buy-in; a real controller change (auth middleware, settings schema, admin UI, docs). PRs target `develop` |
| **C. Bridge holds the password** | The operator puts the admin password in the bridge's `.env` on their own server. The bridge exposes an allowlisted subset of admin routes to the app, behind its own bearer token. The app never sees the password | Probably, by the MCP precedent. Ask first | High, works today | Makes the bridge required for operator features (against §1's goal); the bridge becomes a privileged proxy needing a careful route allowlist |
| **D. Ask for the password anyway, don't list** | Publish the source; operators who build it enter their own password | No, by the rule's wording | High, for the few who build it | Can't be listed; reputational risk if it spreads |

### Recommendation

1. **First, open a GitHub discussion on `perminder-klair/subwave`.** Describe the operator console and ask two things:
   - Does an operator-deployed credential holder (option C) satisfy the rule?
   - Would the project accept scoped app tokens (option B), and in what shape?
2. **Aim for B.** Offer to write it. It's the only option that's clearly compliant *and* useful, and every future operator app benefits.
3. **If the maintainers accept C, use it in the meantime.** The credential lives only on the operator's server, as with the MCP server.
4. **Ship A only as a fallback,** if neither B nor C is acceptable. In that case, consider not publishing at all rather than duplicating the official app.
5. **Equinox's own build stays as it is,** for Equinox only, and is never listed.

## 4. GitHub (open source) versus the App Store

| | Open source on GitHub | App Store |
|---|---|---|
| **Who can install** | Anyone with a Mac, Xcode and an Apple ID who builds it. Self-hosting operators are exactly that audience | Anyone with an iPhone |
| **Cost** | Free. A free Apple ID's builds expire after 7 days; a paid account ($99/yr) gives one-year builds and TestFlight | $99/yr developer programme |
| **Review** | None | App Review on every update. Reviewers need a working demo station and a way in (a credential or token), which ties back to §3 |
| **Name and branding** | Still needs permission to use "SUB/WAVE" in the name | Guideline 5.2 (IP): another project's name needs written permission. "SUB/WAVE Admin" may be rejected without it; "<Name> for SUB/WAVE" is safer, with permission |
| **Privacy** | A README statement | A privacy policy URL, App Privacy labels, and justification for the Local Network, Face ID and background-audio uses |
| **Keeping up with Sub Wave** | Users rebuild when needed; issues and PRs from other operators | Every API change risks a broken app in users' hands and one-star reviews. Sub Wave shipped 12 minor versions between 5 Aug and 14 Sep 2026 |
| **Listing on `/apps`** | Yes: the submission form needs a name, link and kind; icons hosted on GitHub | Yes, the same way |
| **Licence** | Choose one. Sub Wave is MIT, and MIT keeps it simple for contributors | Store distribution is compatible with MIT |

### Recommendation

1. **GitHub first.** Use a fresh public repository, MIT, with the §2 clean-up done (synthetic fixtures, no private docs, neutral branding, multi-station). Add a README, `SECURITY.md`, and CI for the Swift tests and the bridge's `node --test`.
2. **TestFlight public beta next,** once the auth question is settled. It reaches non-developers (a public link, up to 10,000 testers, builds last 90 days) with a lighter review, and shows whether API drift is manageable.
3. **App Store last,** and only when all of these hold:
   - Scoped tokens or an accepted alternative exist, so reviewers and users never handle the admin password.
   - Permission to use the SUB/WAVE name is in writing.
   - There's a demo station for App Review.
   - There's a way to detect and warn about unsupported Sub Wave versions.

## Open questions for Michael

1. Do you want to approach the Sub Wave maintainers, or would you like me to draft the GitHub discussion post?
2. Are you willing to maintain an upstream contribution (scoped tokens) through review on `develop`?
3. What should the community app be called? Ask the maintainers about using the SUB/WAVE name before settling on it.
4. Should Equinox's own build stay in this repository, with the community version in a new one? That's my recommendation, and it keeps the private history private.
