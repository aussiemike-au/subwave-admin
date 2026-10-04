# Equinox Radio Admin App: Build Spec

*Working title: **Equinox Control**. Owner: Michael Wilson. Written 3 Oct 2026 against SUB/WAVE **v1.16.0** (tag `v1.16.0`, commit `8f4c74d`), which is what the station runs. Upstream is `github.com/perminder-klair/subwave`, cloned at `reference/subwave` (git-ignored). Always read source at the tag, not `main`: they were the same commit on 3 Oct 2026, but `main` will move on.*

*Updated 3 Oct 2026 after Phase 0 (discovery). Corrections are folded in below. `docs/API_MAP.md` is the detailed, source-cited reference, and wins on any conflict.*

---

## 1. Goal

A native iPhone app (SwiftUI) for running Equinox Radio without the Sub Wave web admin. Single user (Michael) for now; Android may follow, so keep the API layer clean and documented.

Four tabs, plus Settings:

| Tab | Purpose | Interaction |
|---|---|---|
| **Live** | What is happening on air, in detail | Read-only |
| **Producer** | Big, thumb-friendly controls | On-air actions, each confirmed |
| *(every tab)* | **Monitor** mini-player above the tab bar | Play/stop the live stream (§5.5) |
| **Stats** | Listening and station stats | Read-only |
| **Debug** | The web debug portal, plus a restart ladder | Confirmed controls, least to most disruptive |

---

## 2. Station facts

- Public URL: `https://equinoxradio.app` (Cloudflare tunnel → `equinox-web` nginx on `192.168.2.11:7710` → Sub Wave Caddy on `:7700`).
- LAN URL: `http://192.168.2.11:7700` (needs `NSAllowsLocalNetworking` in ATS).
- Stream: `<site root>/stream.mp3` (Caddy → Icecast). It is **not** under `/api`; `/api/stream.mp3` would reach the controller. Take the mount from `/now-playing.stream.mount`.
- Caddy strips `/api`: every controller route below is reached as `/api/<route>`.
- Containers (from upstream compose): `sub-wave-caddy`, `sub-wave-broadcast` (Liquidsoap + Icecast), `sub-wave-controller` (API + DJ brain), `sub-wave-web` (Next.js UI), `sub-wave-docker-proxy`, `sub-wave-analyzer` (**on by default**, lean image; CLAP sounds-alike needs `ANALYZER_HEAVY=1`, which is off at Equinox), and optional `sub-wave-tts-heavy` (not running). Michael's `~/subwave/docker-compose.override.yml` adds the TTS adapter as **`subwave-tts-adapter`** (note: no hyphen after "sub"). It's on the stack's default network, at `http://tts-adapter:8080/speak` internally and `127.0.0.1:8095` on the host only.
- Front door: `~/equinox-web/` runs container `equinox-web` (nginx, `:7710`). It serves the landing page and proxies everything else to `192.168.2.11:7700`. cloudflared runs as a container on Docker1 and reaches nginx through the host port.
- Voices: RunPod serverless endpoint `ot8rqceudp6niq` (Tom, Emma) through the TTS adapter (Sub Wave's "remote" engine), with ElevenLabs as the cloud fallback. **The Piper fallback is currently disabled** (`tts.fallback.enabled: false`), so there is no last resort today. On 3 Oct 2026 the remote engine showed p95 latency of about 125 s and a 2.6% fallback rate.
- Every route, `/health` included, returns **503 `{status:"starting"}`** with `Retry-After: 1` while the controller boots. Treat this as "restarting", not "down".
- Timezone: render every timestamp in the station timezone (`timezone` field on `/now-playing`, `/state`, `/schedule`), not the phone's.

---

## 3. Authentication: read this first

- Admin routes use **HTTP Basic** with the single `ADMIN_USER` / `ADMIN_PASS` pair (`controller/src/middleware/auth.ts`). There are no API tokens or scoped keys.
- **Lockout:** 10 failed attempts → **15-minute lockout per client IP**.
  - **Any admin request without a valid Basic header counts as a failure**, including one with no header at all. Never send an admin request before credentials exist.
  - The failure counter **never decays**. It resets only on a successful login or when a lockout expires.
  - During a lockout every admin request gets **429** with `Retry-After`, **even with the correct password**.
  - **Confirmed in Phase 0:** behind cloudflared → nginx → Caddy, *every* public-URL client currently appears as one IP (`172.21.0.1`). That made the lockout shared with the web console. **Fixed 3 Oct 2026** with `TRUST_CF_CONNECTING_IP=1` (`docs/PROXY_PROPOSAL.md` Change 1), so each public-URL client now has its own bucket. In LAN mode the phone is keyed by its own LAN IP.
  - The app must **never auto-retry** a 401. On 401, stop all admin polling and show a re-enter-credentials banner. On 429, show a lockout countdown from `Retry-After` and send nothing.
  - Validate credentials once with `GET /api/settings` (that's what the web admin does). It's heavy (it loads the library and opens a Liquidsoap telnet connection), so don't poll it.
- Store credentials in the **Keychain** (`kSecAttrAccessibleWhenUnlockedThisDeviceOnly`). Never log them, never put them in URLs.
- Gate the app with Face ID on launch, and again before any Tier 3+ Debug action.
- Public routes (no auth): `/health`, `/now-playing`, `/state`, `/schedule`, `/personas`, `/dj`, `/session`, `/cover/:id`, `/persona-avatar/:id`, and `POST /beacon` (plus others the app doesn't need; see the API map).
- **Station gate:** `/similar-tracks` is open while the station is public. When `privacy.privatePlayer` or `privacy.listenerAuth` is on, it needs the listener password (`x-station-auth`), **not** Basic.
- During development, keep secrets in environment variables or `~/.netrc`, never in the repo or in chat.

---

## 4. API map (verified in source at v1.16.0)

Paths are shown without the `/api` prefix. **Auth:** P = public, A = admin.

### 4.1 Live state

| Route | Auth | Use | Notes |
|---|---|---|---|
| `GET /now-playing` | P | Header and now-playing card | `nowPlaying` (+ `genres`, `bpm`, `musicalKey`, `moods`, `energy`, `duration` = playable span; **no start time**, so use `/state.current.startedAt`), `context` (weather, clock, `activeShow`…), `dj`, `activeShow` (persona + guests with avatar URLs), `session`, **`listeners` = `{current, peak}`** (an object, not a number), `streamOnline`, `streamBitrate`, `stream` (`mount`, `format`, `bitrate`, `bufferSeconds`, …), `llmTokens`, `timezone`. `context.activeShow` is the full show definition **including `playlistIds`**, but its `persona.avatar` is a raw filename. Use only the top-level `activeShow` avatars |
| `GET /state` | P | Queue and history | `current`, `upcoming[]`, `history[]` (≤50; each: `subsonic_id`, `title`, `artist`, `album`, `requestedBy`, `source`, `startedAt`, `endedAt`, `queuedAt`, `sent`, and `block`/`stemSeam` only when present), `nextTransition`, `djLog[]` (50), `autoPick`, `autoLink`, `pickerBusy`, `streamIdle` (paused, nobody listening), `musicStarved` + `musicStarvedSince` (emergency loop on air) |
| `GET /session` | P | Booth feed | `session` {`id`, `kind`, `key`, `startedAt`, `show`} or `null`, + last 120 `messages` `{t, role, kind, text, meta}`. `role` is `event \| dj \| track \| segment`. **What the DJ said on air is `segment`**; `dj` is pick reasoning (API map, Discrepancies 16) |
| `GET /schedule` | P | Show list, week grid, active takeover | `shows[]` {`id`, `name`, `topic`, `moods`, `personaId`, `guestPersonaIds`}, `personas[]`, `schedule` (7×24 grid), `override` (live takeover or null), `timezone` |
| `GET /schedule/next-change` | A | Time left in the slot | Next grid change within a 12 h horizon: `minutes`, `expiresAt`, `nextChangeAt` (epoch ms), `source` (`schedule \| maximum \| ceiling`) |
| `GET /debug` | A | "Why this track" | `queue.current.intent`, `queue.current.introScript`, `queue.upcoming[].aiPicked` (upcoming rows have **no id**, so match by position). **Expensive: about 1.2 MB per call live** (mostly `llm.recentCalls`), with a 1 s server cache. Poll only while visible, every **≥10 s**, and not on cellular unless the user opts in |
| `GET /requests` | A | Listener requests and outcomes | Last 50, persisted across restarts |
| `GET /listeners/connections` | A | Who's connected right now | `count`, `connections[]` {`ip`, `mount`, `userAgent`, `connectedSeconds`, `connections`}, `trustedProxies` (describes only what Icecast trusts). 502 = couldn't reach Icecast admin (different from "nobody listening"). Slow (up to about 8 s). **Every IP currently reads `172.21.0.1`** until `docs/PROXY_PROPOSAL.md` Changes 2–3 land |
| `GET /likes` | A | Listener likes | `totals`, `top` (20), `recent` (`?limit` ≤100) |

**djLog:** each entry is `{id, kind, message, meta, t}`. **`id` is a decimal number** (`Date.now() + Math.random()`), so decode it as `Double`. `kind` is free-form; decode unknown kinds leniently. Kinds worth surfacing as "why": `picker`, `ai-pick`, `intent`, `queued`, `request`, `request-guard`, `dedup-skip`, `blocked`, `scheduler`, `mix`, `error`, `warn`. Also seen live: `playing`, `station-id`, `link`, `programme-feature`, `library-deep-cut`, `hourly-check`.

**Cover art:** `/cover/<subsonic_id>`. **Avatars:** the feeds return `/persona-avatar/<id>` without `/api`; prefix it.

### 4.2 Producer controls

| Route | Auth | Body | Notes |
|---|---|---|---|
| `POST /dj/skip` | A | — | Commits the queued pick first, then skips. Returns `{ok, pending, committed}`. If `pending && !committed`, the auto-playlist may fill the slot; tell the user |
| `POST /dj/queue-track` | A | `{id, title, artist, album, duration, …}` (an admin track row; `id` and `title` required) | Queues as `requestedBy: 'studio'`. **Appends to the end of `upcoming`.** Returns `{ok, track, queuePosition}`. 400 = missing `id`/`title`; 409 = blocklisted |
| `DELETE /dj/queue/:subsonicId` | A | — | Removes the first `upcoming` match by `subsonic_id`. Returns `{removed:true}`. **A `sent: true` item can often still be removed:** the server tries to pull it back from Liquidsoap first. 409 `{reason}` is `already-playing` (truly locked in) or `not-queued` (already gone); 502 = other failure |
| `GET /dj/search?q=&limit=&offset=` | A | — | `q` required; `limit` 1–100. Returns `{results, hasMore}`: queue-ready rows (`blockedBy` marks blocked ones) |
| `GET /dj/recent?limit=` | A | — | Recently added tracks (`limit` ≤50) |
| `GET /dj/playlists` | A | — | Navidrome playlists `{id, name, songCount}` |
| `GET /playlists/:id` | A | — | Playlist `entries[]` with library tags. **These use `durationSec`, not `duration`**, so map the field before `queue-track` |
| `GET /similar-tracks?id=&limit=` | station gate (§3) | — | CLAP sound-alikes. **Always 200** with `{seed, results, reason, message}`; `reason` is `ok \| no-audio-index \| seed-not-found \| seed-not-analysed \| no-neighbours`. **Live it returns `no-audio-index`** (heavy analyzer off), so hide "Sounds like this" unless `reason == ok` and show `message` |
| `GET /settings` | A | — | Full show definitions (`shows[].playlistIds`, filters). Not needed for the pinned playlist (use `now-playing.context.activeShow.playlistIds`) |
| `POST /schedule/override` | A | `{showId, until:'fixed', minutes}` or `{showId, until:'schedule-change'}` | `showId: null` = Default programming. `minutes` integer **15–720**, and **must be omitted** with `schedule-change`. Returns `{override{showId, startedAt, expiresAt}}`. Re-POST replaces a live takeover. Lands at the **next track boundary**. 400 `{error, fieldErrors}`; 404 = unknown show |
| `DELETE /schedule/override` | A | — | Cancel takeover (idempotent) |

**"Pick next from 5" flow** (no single endpoint exists, so the app composes one):

1. Build 5 candidates from a source the user picks:
   - **Show playlist:** the active show's pinned playlist via `now-playing.context.activeShow.playlistIds` → `/playlists/:id`, excluding recent `history` and `upcoming`, random 5.
   - **Sounds like this:** `/similar-tracks?id=<current>&limit=5`. Only offer this when `reason == ok`; it's unavailable at Equinox today.
   - **New in library:** `/dj/recent`.
   - **Search:** `/dj/search`.
2. User taps one and confirms, choosing **Play next** or **Play now**.
3. For **every** `upcoming` item, including `sent: true` ones, call `DELETE /dj/queue/:subsonic_id`. Treat 409 `already-playing` as locked in and 409 `not-queued` as already gone. Remember what was removed: if the flow is abandoned after this step, re-queue those items.
4. `POST /dj/queue-track` with the chosen row (map `durationSec` → `duration` for playlist rows).
5. For **Play now**, `POST /dj/skip`.
6. Refresh `/state` and report honestly. If a `sent` item was locked in, say "*X* is already loaded and will play first; your pick follows it."

### 4.3 Stats

| Route | Auth | Notes |
|---|---|---|
| `GET /stats` | A | Rollups of LLM (calls, latency vs `agentTimeoutMs`, tokens, budget), TTS (engine and fallback rates: shows RunPod "remote" → ElevenLabs "cloud" fallbacks), djLog, requests. **LLM and TTS are rolling windows of the last 120 calls since boot**, so a controller restart resets them. `requests` and `llm.budget` (a per-UTC-day tally) survive restarts |
| `GET /listeners?sinceMinutes=` | A | Listener-count time series `{current, samples[{t, count}]}`, 5 min to 7 days |
| `GET /audience?sinceMinutes=` | A | Sessions, `countries`, `referrers`, `paths`, `days` (UTC days); 60 min to 90 days, but **only 60 days are kept**, so label the 90 d view accordingly |
| `GET /library/history?limit=&offset=` | A | Durable play log (≤200 per page); better than `/state.history` for stats |
| `GET /listeners/connections` | A | Live table (see 4.1) |
| `GET /likes` | A | Likes |

**Data-quality caveats to show in the UI and investigate (don't change server config without asking Michael):**

- **Audience data comes only from `POST /api/beacon`**, which Sub Wave's own player sends once per session. **Confirmed in Phase 0:** the landing page at `~/equinox-web/site/index.html` plays `/stream.mp3` directly and never sends it, so landing-page listeners are missing from countries and referrers. The fix (a JSON `fetch`, not a `sendBeacon` string) is in `docs/API_MAP.md` → `POST /beacon`, waiting for Michael. Until then, label audience stats "Sub Wave player and apps only".
- **Connection IPs: confirmed in Phase 0.** Every connection shows `172.21.0.1` (the `subwave_default` gateway), because nginx reaches Caddy by hairpinning through host port `:7700` and Caddy only trusts Cloudflare ranges. The same issue makes the admin lockout shared (§3). The fix is in `docs/PROXY_PROPOSAL.md`: (1) `TRUST_CF_CONNECTING_IP=1` (applied and verified 3 Oct 2026, so the lockout is no longer shared); (2) nginx sets `X-Forwarded-For` from `CF-Connecting-IP`; (3) Caddy trusts only `172.21.0.1/32`. (2) and (3) are parked. Until (2) and (3) land, the app should show connection IPs as "via proxy" rather than as real addresses.
- `/listeners/connections` has **no country**. Per-connection country needs a GeoIP lookup in the ops bridge (§6), which is only useful once real IPs arrive.

### 4.4 Debug

| Route | Auth | Notes |
|---|---|---|
| `GET /debug` | A | Same payload as the web Debug page: `nowPlaying` (Liquidsoap's view), `queue`, `icecast`, `mounts.list[]` (configured vs live per mount), `liquidsoapLog` (last 100 lines), `llm` (provider, model, budget, voice, clock, talkAir, jingleRotate, handover, recentCalls), `tts` (routing, silent-fallback flag, recentCalls), `library`, `subsonic`, `context`, `session`, `boundaryHandoff`, `config` |
| `GET /system` | A | Per-container CPU/memory (`cpuPct`, `memUsed`, `memLimit`, `memPct`) + host totals (via the read-only docker proxy); `dockerAvailable`. **Running containers only, with no state or uptime**, so a stopped container just disappears. Container status comes from the bridge |
| `GET /doctor/summary`, `GET /doctor/last` | A | Built-in health checks, read-only |
| `GET /doctor`, `GET /doctor/stream` (SSE) | A | **An action despite being a GET:** it runs every check, overwrites `doctor-last.json`, discards the last LLM review, and runs a live web search (paid API credit). Only call it from the **Run Doctor** button. Read the SSE with `URLSession.bytes` (EventSource can't send Basic auth) |
| `GET /doctor/navidrome` | A | Cached ~20 s Navidrome ping; safe to poll |
| `GET /sessions` | A | Archived DJ sessions |
| `GET /health` | P | `{status:'on-air'}`, or 503 `starting` while the controller boots |
| `POST /dj/refresh-playlist` | A | Rebuild the fallback auto-playlist |
| `POST /auto-pick` | A | `{on: bool}` → `{autoPick}`. AI picking on or off. **In memory only: reverts to on when the controller restarts** |
| `POST /dj/auto-link` | A | `{on: bool}` → `{autoLink}`. Between-track DJ links on or off. **Also reverts to on when the controller restarts** |
| `POST /restart-mixer` | A | Restart Liquidsoap. Brief dead air, covered by the Icecast burst buffer + `emergency.mp3` |
| `POST /stream-stop` / `POST /stream-start` | A | Icecast output off/on; the mixer keeps running. **Off air** |
| `POST /debug/subsonic/reset` | A | Zero the Navidrome call tracker |

**Sub Wave cannot restart its own containers.** The bundled `docker-socket-proxy` (`tecnativa/docker-socket-proxy:0.3.0`) is deliberately GET-only (`CONTAINERS=1`; `POST` is off by the image default). **Do not loosen it.** Container restarts go through the ops bridge (§6).

---

## 5. Screens

### 5.1 Live (read-only)

- **Status strip:** On air / Off air (`streamOnline`), Paused, nobody listening (`streamIdle`), DJ paused, nobody listening (`llm.pauseWhenEmpty` from the credential check + 0 listeners; this is the one Equinox uses, API map Discrepancies 17), Emergency loop (`musicStarved` with "since"), listener count, active takeover badge with countdown.
- **Show card:** show name, host avatar + guests, topic, **time left in slot** (`/schedule/next-change`, or the takeover `expiresAt` if one is live), AI-pick / auto-link state, picker busy.
- **Now playing:** cover, title/artist/album/year, genre, BPM, key, energy, moods, progress bar (`duration` + `current.startedAt`; operator view = live edge, so don't subtract `bufferSeconds`), source badge (AI pick / request / studio / block), stem-blend seam badge, `nextTransition`.
- **Why this track:** when the current track isn't an AI pick, say why first (e.g. "Auto playlist: AI picking is paused because nobody's listening", "Auto playlist fallback", "Listener request from …"). Then `intent` and `introScript`, and the `picker` / `ai-pick` / `intent` djLog lines matched to this track by title. Older picks are labelled "Earlier picks", never as reasons for this track.
- **Up next:** `upcoming[]` with source badges, `requestedBy`, and a lock icon when `sent`. When it's empty because the DJ is paused, say "Nothing queued: DJ paused while nobody's listening".
- **Recently played:** `history[]` with times.
- **Booth feed:** `/session` messages with `role == "segment"` (what Tom and Emma said on air, newest first). Other roles, including `dj` pick reasoning, go in a "show all" view.
- **Listeners and interactions:** count, live connections (device/app parsed from user agent, mount, time connected), recent requests with outcome, recent likes.
- **Polling:** `/now-playing` + `/state` every 5 s; `/session` 10 s; connections 15 s; requests and likes 30 s. `/debug` only for the why-panel, **≥10 s**, visible-only, and off on cellular unless the user enables it (about 1.2 MB per call). Pause everything in the background.

### 5.2 Producer

Large, square, high-contrast tiles. Every on-air action gets a confirmation sheet and a success or failure haptic, then shows the server's actual result.

1. **Skip.** Confirm → `POST /dj/skip`. Show what's next, and warn when `pending && !committed`.
2. **Pick next (choose from 5).** Source picker (Show playlist · Sounds like this · New · Search), five big cards with cover art, **Shuffle again**, Play next / Play now. Use the flow in §4.2. Hide "Sounds like this" while `/similar-tracks` reports anything other than `ok`.
3. **Takeover.** Grid of all shows (from `/schedule`: name, host avatar, topic) plus **Default programming**. Tap a show, then a duration sheet: **1 h · 2 h · 3 h · 4 h · Until the schedule changes · Custom** (15–720 min, 15-min steps). Confirm → `POST /schedule/override`. While a takeover is live, show a banner with time left and **End takeover** (`DELETE`). Mention that it lands at the next track boundary.
   - **Track-length warnings.** The takeover's clock starts when it's requested, but it only goes on air, and only gives way, at a track boundary. Equinox has `fadeAtShowEnd` off, and that fade never applies to the track already playing anyway. So, with a 60 s tolerance (the server's `BOUNDARY_TOLERANCE_SEC`):
     - **Before starting**, from the current track's end (`/state.current.startedAt` + `/now-playing.duration`): warn when the takeover would start late and get less air ("starts at 10:42 and gets about 25 min"), or would **never air** because the track outlasts the whole window. The never-air warning offers **Skip this track first**, behind the usual skip confirmation (what plays next). The warning then re-checks against the new current track, which was picked for the old show and may be long too.
     - **While live** (Producer banner and Live show card): warn when the current track ends after `expiresAt`, so the show overruns ("runs until 11:58, about 1 h 6 min past its end").

*Later, not v1:* DJ say, run skill, air jingle/SFX, auto-pick toggle.

### 5.5 Monitor (on every tab)

A mini-player pinned above the tab bar on every tab.

- **Playback:** AVPlayer on `<site root>/stream.mp3`, with audio session `.playback`. Background audio needs **Background Modes → Audio** (`UIBackgroundModes` = `audio`). Stop tears the player down, and Play starts a fresh item, so it always rejoins the live edge (a live stream can't resume where it paused).
- **Lock screen and Control Centre:** `MPNowPlayingInfoCenter` with title, artist, album, cover art from `/cover/<id>`, and `IsLiveStream`. `MPRemoteCommandCenter` play, pause (= stop), stop and toggle; skip and seek are disabled. Stop on an audio interruption and resume if the system says so. Stop when headphones are unplugged.
- **"You're hearing" vs live edge:** every listener sits `stream.bufferSeconds` (22 s) behind `/now-playing`. The bar shows the `/state` track that was on air that long ago ("You're hearing · ~22 s behind live"), and the live-edge title underneath when it has moved on. The stream does carry ICY titles, but AVPlayer doesn't deliver them to `AVPlayerItemMetadataOutput` for this mount, so they aren't used (API map Discrepancies 18). While playing, the bar polls `/now-playing` + `/state` every 10 s (public routes only), in the background too.
- **Own connection:** the Monitor sends `User-Agent: EquinoxControl/<version> (monitor; <install id>)`, with a random 8-character id per install. The Live tab labels the matching `/listeners/connections` row "You · this iPhone", and the listener count reads "now, including you" while playing. IPs can't do this until PROXY_PROPOSAL Changes 2–3 land.
- **Side effect:** with `llm.pauseWhenEmpty` on, the Monitor counts as a listener, so starting it wakes the DJ (LLM picks resume). The bar says so while stopped.

### 5.3 Stats

- **One range row** at the top scopes the whole tab: **1 h · 24 h · 7 d · 30 d · 60 d**. `/listeners` keeps only 7 days, so at 30 d and 60 d the listener chart shows the last 7 and says so. `/audience` keeps 60 days. The tab refreshes every 60 s up to 24 h and every 5 min beyond (7 days of listener samples is about 10,000 rows). A refetch dims the previous render instead of blanking it.
- **Listeners:** now and peak, plus a Swift Charts step line (2 px, 10% wash) of the **highest count per bucket** (1 min / 5 min / 1 h). The peak is labelled, drag to read any time, and a "Show as table" twin lists hourly or daily peaks.
- **Audience:** sessions, a sessions-per-UTC-day column chart (busiest day labelled), and ranked bars for countries (flag + name), referrers ("Direct", "iOS app", "Home network", …) and pages. The tail beyond 8 folds into "Other". Caption: "Sub Wave player and apps only" until the landing page sends the beacon; at 60 d, "only 60 days are kept".
- **Live connections:** device, mount, address ("via proxy" until Changes 2–3), time connected, and "You" on the Monitor's own row. Country waits for the bridge's GeoIP (Phase 5).
- **Interactions:** requests (count, picked %, typical wait, by path) from `/stats.requests`, and likes (total, top 5) from `/likes`.
- **Station brain:** LLM calls, latency p50/p95, a p95-vs-`agentTimeoutMs` meter, tokens, today's budget (a meter when capped, otherwise "no cap"), and calls by kind. TTS calls, latency, fallback rate (status colour + icon when RunPod fell back), and calls by engine. Caption: "last 120 calls since the controller last restarted; budget is today's tally (UTC)".
- **Chart rules** (dataviz method): one data hue (brand pink, validated against the indigo surface), hairline grids, text in ink tokens, status colours only for meaning, every value reachable without hover. Ranked bars carry their values at the tip; when every value is equal, they become a plain list.

### 5.4 Debug

*Built in Phase 4 (Tiers 1–3).*

- **Polling:** only while the tab is visible. `/debug` at most every 10 s, and paused on cellular unless allowed in Settings; `/state` 10 s; `/system` 15 s; `/doctor/summary` and `/doctor/navidrome` 30 s; `/doctor/last` once.
- **Health card:** Doctor overall plus ok/warn/fail/skip counts, Navidrome reachability, and **Run Doctor**. Run Doctor is confirmed first (it overwrites the last report and runs a paid web search) and streams sections live from `/doctor/stream`.
- **Panels** (collapsible): stream and mounts (mixer title, Icecast, configured vs live per mount); LLM (model, toggles, handover, today's tokens, recent calls); voice routing (persona, requested vs speaking engine, a red **falling back** warning when `spoken.fellBack`, an amber warning when `fallback.enabled` is false); jingle rotate; library and Navidrome endpoints; context and weather; session and handover; containers (`/system`, running only); the last Doctor report; the Liquidsoap log tail (full view is monospace, searchable, selectable, with Copy); and the **action log** (this phone only, last 100, timestamped).
- **Ladder rules as built:** every step goes through one `StationControl` protocol. Tests and fixture-driven simulator runs use `DryRunStation`, which never touches the network. After each action the app polls `/health` + `/now-playing` every 2 s, up to 60 s for steps expected to recover (restart mixer, start broadcast), or for a few seconds otherwise. 503 `starting` shows as "Coming back…".

**Read-only panels** mirroring the web Debug page: stream and mounts, Icecast, LLM, TTS routing (with a clear "falling back" warning, and a warning when `tts.fallback.enabled` is false), library and Subsonic, context and weather, session and handover, jingle rotate, container CPU/memory (`/system`), Doctor summary with **Run Doctor** (confirmed: it runs a paid web search), Liquidsoap log tail (monospace, searchable, copyable).

**Restart ladder:** colour-coded from least to most disruptive. Every step needs a confirmation that says exactly what listeners will hear. Tier 3+ also needs Face ID plus press-and-hold. After each action, poll `/health` and `/now-playing` and show recovery status. Treat 503 `starting` as "coming back", not a failure. Log every action locally with a timestamp.

| Tier | Action | Route | Listener impact |
|---|---|---|---|
| 1 | Rebuild fallback playlist | `POST /dj/refresh-playlist` | None |
| 1 | Reset Subsonic tracker | `POST /debug/subsonic/reset` | None |
| 1 | AI picking off/on, DJ links off/on | `POST /auto-pick`, `/dj/auto-link` | Behaviour change only |
| 2 | Restart mixer (Liquidsoap) | `POST /restart-mixer` | A few seconds of emergency audio |
| 3 | Stop / start broadcast | `POST /stream-stop`, `/stream-start` | **Off air** until started |
| 4 | Restart TTS adapter | bridge → `subwave-tts-adapter` | DJ voice briefly unavailable |
| 4 | Restart controller | bridge → `sub-wave-controller` | DJ brain and API down ~10–30 s; **LLM/TTS stats wiped; AI picking and DJ links revert to on** |
| 5 | Restart broadcast container | bridge → `sub-wave-broadcast` | **All listeners disconnected** |
| 5 | Restart entire Sub Wave stack | bridge, ordered | **Full outage** until back |

---

## 6. Ops bridge (Tier 4–5, GeoIP, RunPod)

*Built in Phase 5: source and deploy steps in `ops-bridge/` (README there). Deployed by Michael to `~/equinox-ops-bridge/` on Docker1.*

A small purpose-built service on Docker1, because Sub Wave can't restart containers and the phone must not hold a Docker socket or the RunPod key.

- **Form (Docker1 convention):** one mounted `bridge.mjs` on `node:22-alpine`, with **zero npm dependencies**, `env_file`, `mem_limit` and log rotation, like `subwave-tts-adapter`.
- **Docker access:** its **own** `tecnativa/docker-socket-proxy:0.3.0` on an internal network with no ports. Its haproxy template is replaced to allow only listing containers, inspecting the allowlisted ones, and restarting them. The stock `POST=1` would open create and delete too, so the spec's original `POST=1` was tightened. The bridge's own code enforces the same **hard allowlist**: `sub-wave-caddy`, `sub-wave-broadcast`, `sub-wave-controller`, `sub-wave-web`, `sub-wave-analyzer`, `sub-wave-docker-proxy`, `subwave-tts-adapter`. Restart only.
- **Endpoints:** `GET /health` (public, says nothing), `GET /containers` (status, health, uptime, restart count, including stopped and missing containers, plus the station's `/health`), `POST /containers/:name/restart` (waits for healthy; the controller and Caddy also wait for the station's `/health` = on-air), `POST /stack/restart` (controller → broadcast → caddy → web, health between steps, stops at the first failure, one at a time), `GET /runpod/health`, `POST /geoip`, `GET /audit`.
- **GeoIP:** DB-IP "IP to Country Lite" CSV (free, monthly, CC BY 4.0, so the app shows "IP geolocation by DB-IP"), streamed into typed arrays (IPv6 keyed by its top 64 bits); about 124 MB peak while loading. Private addresses and DB-IP's `ZZ` come back as null. The app asks only about real public addresses, so it sends nothing until PROXY_PROPOSAL Changes 2–3 land.
- **Auth:** long random bearer token in the app's Keychain, constant-time compare. Ten failures per IP → 15-minute lockout (429 even with the right token); 60 requests a minute per IP. The app never retries a 401, and stops bridge polling on 401 or 429 until the Debug tab is reopened.
- **Exposure: LAN-only (decided 3 Oct 2026).** Published on `192.168.2.11:7720` only. Tiers 4–5 work only at home or over a VPN. If remote access is wanted later, use a separate hostname behind **Cloudflare Access** with a service token, *in addition to* the bearer token. Never expose it unauthenticated.
- **In the app:** Debug ladder Tiers 4–5 (restart TTS adapter or controller = Tier 4; restart broadcast container or the whole stack = Tier 5), each with Face ID + press-and-hold. The containers panel merges the bridge's state, health and uptime with `/system`'s CPU and memory. There's a RunPod endpoint panel (workers, queue, throttled and unhealthy warnings), the bridge's audit log, countries on listener connections, and **Test bridge** in Settings.

## 7. Engineering requirements

- iOS 17+ (set **Minimum Deployments = 17.0** on the EquinoxControl target in Xcode), SwiftUI, `@Observable`, Swift Concurrency, URLSession, Swift Charts. **No third-party dependencies** unless justified.
- **Michael created the Xcode project himself** (Xcode 16+, synchronised folders). Add files inside the app folder; **never edit `project.pbxproj`**. If a change needs Xcode's UI (signing, capabilities, new targets), tell Michael and he'll do it.
- One `SubWaveClient` (public + admin), one `OpsBridgeClient`, all models `Codable` with **optional fields everywhere** (Sub Wave adds fields often). Decode unknown enums leniently.
- Capture real responses from the live station into `Fixtures/` (with any IPs and secrets redacted) and write decoding tests against them.
- Settings screen: base URL (public / LAN toggle), admin user and password, bridge URL and token, **Test connection**, poll intervals.
- Dark-first design that matches the station brand (deep navy, glowing "O" ring accent from `equinoxradio.app`); large tap targets; Dynamic Type; VoiceOver labels on every control.
- Keep a `docs/API_MAP.md` updated as the source of truth, so an Android client can follow.

---

## 8. Delivery phases (stop for review after each)

0. ~~**Discovery:** clone Sub Wave at `v1.16.0`, confirm this map against the source and the live station, capture fixtures, list any discrepancies. **No code yet.**~~ Done 3 Oct 2026: see `docs/API_MAP.md`, `docs/PROXY_PROPOSAL.md`, `Fixtures/`.
1. Skeleton, Settings, Keychain, Face ID, **Live** tab.
2. **Producer** tab + **Monitor** mini-player (§5.5).
3. **Stats** tab.
4. **Debug** tab, Tiers 1–3.
5. **Ops bridge** + Tiers 4–5 + GeoIP + RunPod health (built; see §6 and `ops-bridge/README.md`).
6. *Later:* push alerts (stream down, emergency loop, TTS fallback) via Sub Wave webhooks → bridge → APNs; Home Screen widget / Live Activity; Android.
