# Sub Wave API Map: Equinox Control

The source of truth for the Equinox Control client and any future Android port.

- **Verified against:** SUB/WAVE `v1.16.0` (commit `8f4c74d`, which is also `origin/main` HEAD as of 3 Oct 2026) and the live station on 3 Oct 2026.
- **Fixtures:** captured responses are in `Fixtures/`.
- **Citations:** `C/` means `controller/src/` in `reference/subwave`.

## Conventions

- **Base URL:** `https://equinoxradio.app/api` (public) or `http://192.168.2.11:7700/api` (LAN). Caddy strips `/api`, so the routes below are shown without it.
- **Auth:** **P** = public. **A** = admin HTTP Basic. **S** = station gate: open unless the station is private, and it takes the listener password, never Basic.
- **Time:** all timestamps are ISO-8601 UTC strings or epoch milliseconds, as noted. Render them in the station zone, which is the `timezone` field on `/now-playing`, `/state`, `/schedule` and `/debug` (`Australia/Melbourne`).
- **Decoding:** decode every field as optional. Sub Wave adds fields often and leaves out absent ones (for example `block` and `stemSeam`). Free-form string "kinds" must decode to an `unknown(String)` case.
- **Startup:** while the controller boots, **every** route, `/health` included, returns `503 {status:"starting"}` with `Retry-After: 1` (`C/middleware/startup.ts`). Treat this as "restarting", not "down".
- **OpenAPI:** `GET /connect/openapi.json` (A) is a generated OpenAPI document. It covers only 32 "connect" routes, but it's a useful cross-check. See `Fixtures/connect-openapi.json`.

## Authentication and lockout (`C/middleware/auth.ts`)

- There is a single `ADMIN_USER` / `ADMIN_PASS` pair; no tokens and no scopes.
- After **10 failures**, that client IP is **locked out for 15 minutes**.
  - **Any admin request without a valid Basic header is a failure**, including one with no header at all. The app must never send an admin request before it has credentials.
  - The failure counter **never decays**. It resets only on a successful login or when a lockout expires.
  - During a lockout every admin request gets **429** with `Retry-After`, **even with the correct password**.
- **Lockout keys at Equinox.** The controller keys clients by `CF-Connecting-IP` (only if `TRUST_CF_CONNECTING_IP=1`), then the left-most `X-Forwarded-For`, then the socket peer. `TRUST_CF_CONNECTING_IP=1` was applied on 3 Oct 2026 (`docs/PROXY_PROPOSAL.md` Change 1), so each public-URL client now has its own bucket. In LAN mode the phone is keyed by its LAN IP. Before that, every public-URL client shared one key (see Discrepancies, item 2).
- **Client rules:**
  - On **401**: stop all admin polling, show the re-enter-credentials banner, and never retry.
  - On **429**: show a lockout countdown using `Retry-After`, and send nothing.
  - Validate credentials once with `GET /settings`. It's heavy (it loads the library and opens a Liquidsoap telnet connection), so call it only at validation and when the app needs show definitions.

## 1. Live state

### `GET /now-playing` (P), `C/routes/public.ts:163-278`

Top-level fields: `nowPlaying`, `context`, `dj`, `activeShow`, `session`, `listeners`, `streamOnline`, `streamBitrate`, `stream`, `llmTokens`, `locale`, `timezone`.

- `nowPlaying` has `subsonic_id, title, artist, album, year, genre, genres[], bpm, musicalKey, energy, moods[], duration, filename, timestamp`. **There's no start time:** use `/state.current.startedAt` for the progress bar.
- `listeners` is an **object** `{current, peak}`, not a number (`C/broadcast/listeners.ts:31`). It comes from a 15 s cache.
- `stream` has `mount, format, bitrate, sampleRate, channels, bufferSeconds, opusEnabled, flacEnabled, aacEnabled`.
- `activeShow` has `{name, persona, guests[]}`. In these, `persona.avatar` and `guests[].avatar` are `/persona-avatar/<id>` paths **without `/api`**, so prefix them.
- `context` has `at, clock, date, time, weather, dominantMood, festival, listeners, showHandover, activeShow`.
  - `context.activeShow` is the **full show definition, including `playlistIds`**. That's the cheap way to find the pinned playlist, with no `/settings` call.
  - Its `persona.avatar` is a raw **filename**, not a URL. Don't use it for images.

### `GET /state` (P), `public.ts:422-461`

Top-level fields: `current`, `upcoming[]`, `history[]` (≤50), `nextTransition`, `djLog[]` (50 of a 200-entry ring), `autoPick`, `autoLink`, `pickerBusy`, `streamIdle`, `musicStarved`, `musicStarvedSince`. Also `needsSetup`, `theme`, `ui`, `privacy`, `station`, `locale`, `timezone`.

- Queue rows have `subsonic_id, title, artist, album, requestedBy, source, startedAt, endedAt, queuedAt, sent`, plus `block` and `stemSeam` when present.
- `source` values seen live: `ai`. Decode leniently.
- `djLog[]` entries are `{id, kind, message, meta, t}`.
  - **`id` is a decimal number** (`Date.now() + Math.random()`), so decode it as `Double`.
  - `kind` is free-form. Seen live: `scheduler, queued, ai-pick, playing, mix, station-id, link, programme-feature, library-deep-cut, hourly-check`. Also in source: `picker, intent, request, request-guard, dedup-skip, blocked, error, warn, info, beds, link-skip, miss, sfx, jingle, crossfade, budget, dj-speak, handoff, banter` and skill kinds.

### `GET /session` (P), `public.ts:623-636`

- Returns `session {id, kind, key, startedAt, show}` or `null`, plus `messages[]` (the last 120, with `sfx` turns dropped).
- Each message is `{t, role, kind, text, meta}`. `role` is one of `event | dj | track | segment`. **What went out on air is `segment`** (`kind` = `station-id`, `link`, `programme-intro`, …; `meta` has `personaName`, `airedAt`). `dj` messages are the picker's reasoning (`kind: pick`, `meta.trackId`, `meta.toolCalls`), with any line to speak in `meta.say` (see Discrepancies, item 16).

### `GET /schedule` (P), `public.ts:362-398`

- Returns `shows[] {id, name, topic, moods, mood (legacy), personaId, guestPersonaIds}`, `personas[]`, `schedule` (7×24 grid), `override` (or `null`), `soulsPublished`, `locale` and `timezone`.

### `GET /schedule/next-change` (A), `C/routes/shows.ts:182-191`

- Returns `{minutes, expiresAt, nextChangeAt, source}`; the times are epoch ms.
- `source` is `schedule | maximum | ceiling`, and the horizon is 720 min.

### `GET /debug` (A), `C/routes/debug.ts:60-304`

- **About 1.2 MB per call live**, of which about 980 KB is `llm.recentCalls` (full prompts).
- It's built behind a 1 s single-flight cache. Poll it only while the why-panel or Debug tab is visible, every ≥3 s. That's still about 24 MB a minute on cellular, so prefer ≥10 s and pause it on cellular (see Discrepancies, item 6).
- Top-level fields: `t, timezone, locale, nowPlaying, queue, icecast, mounts {list[], tuneIn}, liquidsoapLog, llm, tts, library, subsonic, context, session, boundaryHandoff, config`.
- `queue.current` has `{title, artist, album, requestedBy, source, intent, introScript}`.
- `queue.upcoming[]` has `{title, artist, requestedBy, aiPicked}`, with **no id**, so match it to `/state.upcoming` by position or by title and artist.
- `queue` also has `djLog` (30), `djLogCount`, `historyCount`, `autoPick` and `pickerBusy`.
- `tts` has `effectivePersona`, `available{…}`, `spoken{requested, engine, voice, provider, fellBack, warning}`, `fallback{enabled, engine, usable}`, `jingle` and `recentCalls`.

### `GET /requests` (A), `debug.ts:44-50`

- Returns `{requests[]}`, the last 50. These survive restarts (the newest 150 are reloaded from JSONL).

### `GET /listeners/connections` (A), `C/routes/listeners.ts:40-55`

- Returns `{count, connections[], trustedProxies}`.
- Rows are `{ip, mount, userAgent, connectedSeconds, connections}`. There's **no country**.
- `trustedProxies` is `{known, count, source, proxies[], dropped[]}`, and it describes **only what Icecast trusts**.
- Returns **502** when it can't read Icecast admin. That is different from `count: 0`.
- Slow: it makes 4 sequential `listclients` calls with a 2 s timeout each.

### `GET /likes` (A), `C/routes/likes.ts:119-128`

- Returns `{totals, top (20), recent}`. `?limit` defaults to 30, max 100.

### Static

- `GET /cover/:id` (P): `id` must match `^[\w-]{1,64}$`. It returns a 512 px image, cached as immutable for 1 day.
- `GET /persona-avatar/:id` (P): `id` must match `^[a-z0-9_]{3,32}$`. It never returns 404 (it falls back to a 1×1 PNG) and supports ETag/304.

## 2. Producer controls

| Route | Auth | Request | Response and errors |
|---|---|---|---|
| `POST /dj/skip` | A | none | `{ok, pending, committed}`. If `pending && !committed`, the auto-playlist may fill the slot; tell the user |
| `POST /dj/queue-track` | A | admin track row; `id` and `title` are required | `{ok, track{title,artist}, queuePosition}`. Appends to the **end** of `upcoming` as `requestedBy:"studio"`. 400 if `id` or `title` is missing; **409 = blocklisted** |
| `DELETE /dj/queue/:subsonicId` | A | none | `{removed:true}`. **409 `{error, reason}`** with `reason` = `already-playing` or `not-queued`; **502** on other failures. Removes the first match by `subsonic_id`. A `sent:true` item **can often still be removed**: the server tries to pull it back from Liquidsoap first |
| `GET /dj/search?q=&limit=&offset=` | A | `q` is required; `limit` 1–100 (default 30) | `{results[], hasMore}`. The rows can be passed straight to `queue-track`; blocked rows carry `blockedBy` |
| `GET /dj/recent?limit=` | A | `limit` ≤50 (default 20) | `{results[]}` |
| `GET /dj/playlists` | A | none | `{results[{id, name, songCount}]}` |
| `GET /playlists/:id` | A | none | `{entries[{id, title, artist, album, year, durationSec, genre, moods, energy}]}`. **These use `durationSec`, not `duration`**, so map the field before queuing |
| `GET /similar-tracks?id=\|q=&limit=` | S | `limit` 1–50 (default 12) | **Always 200**: `{seed, results[], reason, message}`, where `reason` is `ok \| no-audio-index \| seed-not-found \| seed-not-analysed \| no-neighbours`. **Live it returns `no-audio-index`**, because the heavy analyzer is off. Show `message` |
| `POST /schedule/override` | A | `{showId, until:"fixed", minutes}` or `{showId, until:"schedule-change"}` | `{override{showId, startedAt, expiresAt}}`. `showId: null` = Default programming. `minutes` is an integer 15–720 and **must be omitted** for `schedule-change`. 400 `{error, fieldErrors}`; 404 = unknown show. Takes effect at the next track boundary; re-POST to replace it |
| `DELETE /schedule/override` | A | none | `{override:null}`. Idempotent |

### "Pick next from 5" (composed by the app)

1. **Candidates:**
   - Show playlist: take `now-playing.context.activeShow.playlistIds[0]`, fetch `/playlists/:id`, drop items in `history` or `upcoming`, and pick 5 at random.
   - Sounds like this: `/similar-tracks` (hide this option unless `reason == ok`).
   - New in library: `/dj/recent`.
   - Search: `/dj/search`.
2. The user chooses a candidate, then **Play next** or **Play now**.
3. For **every** `upcoming` item, including `sent:true` ones, call `DELETE /dj/queue/:subsonic_id`.
   - Treat 409 `already-playing` as locked in.
   - Treat 409 `not-queued` as already gone.
4. Call `POST /dj/queue-track` with the chosen row, mapping `durationSec` to `duration` for playlist rows.
5. For **Play now**, call `POST /dj/skip`.
6. Re-fetch `/state` and report the actual order. If anything was locked in, say "*X* is already loaded and will play first; your pick follows it."

> Undo caveat: the items removed in step 3 aren't restored. If the user cancels after step 3, re-queue them with `queue-track`.

### Stream (site root, not `/api`)

- `GET /stream.mp3` (P): Icecast MP3 via Caddy, 192 kbps. Opus/FLAC/AAC mounts are off at Equinox. Take the mount from `/now-playing.stream.mount`.
- Each connection counts in `listeners.current`, which wakes the DJ when `llm.pauseWhenEmpty` is on.
- `/listeners/connections` shows the client's `User-Agent`. The app's Monitor sends `EquinoxControl/<version> (monitor; <install id>)` so it can find its own row.

## 3. Stats

- `GET /listeners?sinceMinutes=` returns **one sample per minute**, clamped server-side to 7 days (`C/routes/listeners.ts:19-21`), so 7 d is about 10,000 rows. Bucket client-side, keeping each bucket's peak.
- `GET /audience` `days[].date` is a UTC `YYYY-MM-DD`; `countries[].country` is ISO 3166-1 alpha-2; `referrers[].source` includes `direct`, `app-ios`, `app-android`, `desktop`, hostnames, and LAN addresses.

| Route | Auth | Notes |
|---|---|---|
| `GET /stats` | A | `{t, llm, tts, djLog{count, byKind}, requests}`. **`llm` and `tts` are rolling windows of the last 120 calls since boot.** `requests` survive restarts, and `llm.budget` is a durable per-UTC-day tally. `tts` has `{window, count, ok, failed, fellBack, fallbackRate, latency{avg, p50, p95, max}, chars, byEngine[], byKind[]}`. `llm` has `{provider, activeModel, agent, agentTimeoutMs, budget, byKind, byModel, cost, count, ok, failed, successRate, latency, tokens, window}` |
| `GET /listeners?sinceMinutes=` | A | Clamped to 5–10080, default 1440. Returns `{current, sinceMinutes, bytes, samples[{t, count}]}` |
| `GET /audience?sinceMinutes=` | A | Clamped to 60–129600, default 1440, but **only 60 days are kept on disk**. Returns `{sinceMinutes, sessions, referrers[{source, count}], countries[{country, count}], paths[{path, count}], days[{date, sessions}]}`, bucketed per UTC day. Fed only by `POST /beacon` |
| `GET /library/history?limit=&offset=` | A | The durable play log (≤200 per page). Better than `/state.history` for stats |

### `POST /beacon` (P), `C/routes/audience.ts:13-44`

- Always returns 204. CORS is open, and there's no rate limit.
- The body **must be `application/json`**: `{referrer ≤500, utmSource ≤60, path ≤200}`. A `text/plain` body, such as `sendBeacon` with a string, arrives as `{}`.
- The IP comes from `CF-Connecting-IP`, falling back to `clientIp()`. The country comes from `CF-IPCountry`, then GeoIP.
- Only the first beacon per hashed IP per UTC day is counted.
- **The Equinox landing page doesn't send one.** To fix that, add the same call Sub Wave's own player makes (`web/lib/stationClient.ts:152-159`):

```js
if (!sessionStorage.sw_beacon) { sessionStorage.sw_beacon = 1;
  const q = new URLSearchParams(location.search);
  fetch('/api/beacon', { method: 'POST', keepalive: true,
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ referrer: document.referrer || '', path: location.pathname,
      utmSource: q.get('utm_source') || q.get('ref') || q.get('source') || undefined }) }); }
```

## 4. Debug

| Route | Auth | Notes |
|---|---|---|
| `GET /debug` | A | See §1 |
| `GET /system` | A | `{t, dockerAvailable, dockerError?, host{cpus, loadavg, memTotal, memUsed, uptime}, containers[{name, service, cpuPct, memUsed, memLimit, memPct}]}`. **Only running containers are listed, with no state or uptime**, so a container that's down simply disappears |
| `GET /doctor/summary` | A | `{t, counts{ok, warn, fail, skip}, overall}`. Read-only |
| `GET /doctor/last` | A | `{report, review}`. Read-only |
| `GET /doctor/navidrome` | A | A cached ~20 s Navidrome ping; safe to poll |
| `GET /doctor` and `/doctor/stream` (SSE) | A | **This is an action, not a read.** It runs every check, overwrites `doctor-last.json`, discards the previous LLM review, and runs a live web search (paid on Tavily). Put it behind the **Run Doctor** button only. Read the SSE with `URLSession.bytes`, because EventSource can't send Basic auth |
| `GET /sessions` | A | `{sessions[{id, kind, key, startedAt, endedAt, show, persona, turns}]}`, newest first |
| `GET /health` | P | `{status:"on-air"}`, or 503 `starting` |
| `POST /dj/refresh-playlist` | A | `{ok:true}` |
| `POST /auto-pick` `{on}` | A | Returns `{autoPick}`. **Held in memory only: it resets to `true` when the controller restarts** |
| `POST /dj/auto-link` `{on}` | A | Returns `{autoLink}`. Also resets on restart |
| `POST /restart-mixer` | A | Liquidsoap telnet `restart` (retried 3×) |
| `POST /stream-stop`, `/stream-start` | A | Liquidsoap `stream_off` / `stream_on`. **Off air** |
| `POST /debug/subsonic/reset` | A | `{ok:true}` |

### Debug details used by the app

- `GET /doctor/stream` (A): `text/event-stream`, one `event: section` per check (`data: {name, findings[{label, status, detail}]}`), then `event: done` with the full report (`{t, sections, counts}`), or `event: error` with `{error}` (`C/routes/doctor.ts:20-42`). Read it with `URLSession.bytes`; EventSource can't send Basic auth.
- `GET /doctor/navidrome` (A): `{ok, reason?, url}`, cached ~20 s.
- Action responses: `POST /restart-mixer`, `/stream-stop`, `/stream-start`, `/dj/refresh-playlist` and `/debug/subsonic/reset` return `{ok: true}`, or 500 `{error}`. `POST /auto-pick` and `/dj/auto-link` return the resulting `{autoPick}` / `{autoLink}`.
- `/debug.liquidsoapLog` is one newline-separated string (the last 100 lines). `/debug.mounts.list[]` has `{path, codec, configured, live, bitrate, listeners, sampleRate, channels}`. `/debug.tts.spoken.fellBack` is the live "falling back" signal.

### Containers (live `/system`)

`sub-wave-caddy`, `sub-wave-broadcast`, `sub-wave-controller`, `sub-wave-web`, `sub-wave-docker-proxy`, `sub-wave-analyzer` (on by default, lean image), **`subwave-tts-adapter`** (note: no hyphen after "sub"; it comes from Michael's override). `sub-wave-tts-heavy` is not running.

The bundled `docker-socket-proxy` is `tecnativa/docker-socket-proxy:0.3.0` with `CONTAINERS=1` and the image's default `POST=0`. **Do not loosen it.** Restarts go through the ops bridge.

## 5. Not in v1, but available (all A)

- **Producer extras:**
  - `POST /dj/queue-block`, `DELETE /dj/queue/block/:blockId`
  - `POST /dj/say`, `/dj/segment`, `/dj/skill`, `/dj/skill-toggle`
  - `POST /jingles/:file/play`, `/sfx/:name/play`
  - `GET /generate/say-suggestions`
- **Library:**
  - `GET /library/search-sound` (CLAP text search; 503 without the heavy analyzer)
  - `/library/liked`, `/library/coverage`, `/library/blocklist`
- **Archives and other:**
  - `GET /archives`, `/archives/file/:date/:hour`
  - `GET /webhooks` (for phase 6 push alerts)
  - `GET /debug/llm-calls/export?format=ndjson`

## 6. Ops bridge (`ops-bridge/`, LAN-only at `http://192.168.2.11:7720`)

Bearer auth on everything except `GET /health`. Shapes (contract fixtures: `Fixtures/bridge-*.json`, generated from the real bridge):

- `GET /containers` → `{containers[{name, state, running, health, startedAt, uptimeSeconds, restartCount, image}], station}`. `state` is `missing` for a container that doesn't exist; `health` is null without a healthcheck; `station` is `on-air | starting | down`.
- `POST /containers/:name/restart` → `{name, ok, waitedMs, container, station}`. 403 off the allowlist, 409 while a stack restart runs, 502 if Docker refused.
- `POST /stack/restart` → `{ok, steps[{name, ok, waitedMs, container, station, error?}]}`; it stops at the first failed step.
- `GET /runpod/health` → `{ok, endpointId, jobs{completed, failed, inProgress, inQueue, retried}, workers{idle, initializing, ready, running, throttled, unhealthy}, checkedAt}` or `{ok: false, error}`.
- `POST /geoip {ips}` → `{countries{ip: CC | null}, source, loadedAt}`; 503 without a database.
- `GET /audit?limit=` → `{entries[{t, ip, action, target, ok, detail}]}`, newest first; `ok` is null on "requested" lines.
- Errors: 401 bad token; 429 + `Retry-After` when rate-limited or locked out.

## Discrepancies found in Phase 0 (spec → reality)

1. **Pick-next step 3:** `sent:true` items are not automatically locked. The server tries to recall them from Liquidsoap and returns 409 only if that fails. Attempt the DELETE on every upcoming item.
2. **Client IP / lockout:** every public-URL client reaches Caddy from nginx through the host port, so they all appear to come from one IP. Live, a test connection showed in `/listeners/connections` as `172.21.0.1`, the Docker network gateway. The admin lockout bucket was therefore **shared by everyone who used the public URL**. Fixed by `docs/PROXY_PROPOSAL.md` Change 1 (applied 3 Oct 2026). Connection IPs still read `172.21.0.1` until Changes 2–3 (parked).
3. **Lockout details:** requests with no `Authorization` header count as failures. The counter never decays. During a lockout even the correct password gets **429**, which the app must handle.
4. **`/stats` is not purely since-boot.** LLM and TTS are rolling 120-call windows since boot, while requests and the LLM day budget survive restarts.
5. **`listeners` on `/now-playing`** is `{current, peak}`, not a number.
6. **`/debug` is about 1.2 MB** per call; a 3 s poll is too aggressive on cellular.
7. **`/playlists/:id` returns `durationSec`**, and **`djLog.id` is a decimal number** (decode it as `Double`).
8. **`GET /doctor` has side effects**, including a paid web search. The spec lists it with the reads.
9. **"Sounds like this" doesn't work live:** `/similar-tracks` returns `no-audio-index` because `ANALYZER_HEAVY` is off.
10. **TTS fallback:** `tts.fallback.enabled = false` (Piper is not a live last resort, contrary to spec §2). The RunPod "remote" engine shows p95 latency of 125 s and a 2.6% fallback to ElevenLabs (`/stats.tts`).
11. **`/system`** lists running containers only, with no state or uptime. The app can't tell "stopped" from "doesn't exist" without the bridge.
12. **`/audience` 90-day view** really covers at most 60 days.
13. **Auto-pick and auto-link toggles** are in memory only and revert to on when the controller restarts. The restart ladder should warn about this.
14. **The analyzer is on by default**, not optional. The TTS adapter is named `subwave-tts-adapter`.
15. **The iOS deployment target** must be 17.0 on the **EquinoxControl target** (Build Settings → Minimum Deployments). Resolved 3 Oct 2026: the target is now **17.6** in `project.pbxproj` (set in Xcode). The project level is still 27.0, which the target overrides. The code also builds at 17.0.
16. **Booth feed role:** what Tom and Emma said on air is `role: "segment"`, not `role: "dj"`. In the 3 Oct fixture, all 12 `dj` messages are pick reasoning (`kind: pick`), and the 14 spoken lines are `segment`. The app shows `segment` (plus any `dj` message with a non-empty `meta.say`) as "On air", and everything under "Everything".
17. **"Nobody listening" is not `streamIdle` at Equinox.** Two separate settings pause things when Icecast reports 0 listeners. `values.llm.pauseWhenEmpty` (**on** at Equinox) stops all DJ LLM work (picks, links, requests) and the auto playlist plays on (`djCallsAllowed()`, `C/broadcast/listeners.ts:239`). `values.stream.idleWhenEmpty` (**off** at Equinox) pauses the whole programme after `idleAfterMinutes` and is the only thing that sets `/state.streamIdle`. Checked live on 4 Oct 2026: 0 listeners, `streamIdle: false`, current and recent tracks `source: "auto"`, nothing queued. `pauseWhenEmpty` appears only in `/settings`, so the app reads it from the one-off credential check, never by polling. Note that a phone playing the stream counts as a listener, so monitoring wakes the DJ.
18. **The stream is at the site root, not under `/api`:** `https://equinoxradio.app/stream.mp3` (`docker/Caddyfile` `@streams`). Icecast serves ICY metadata on request (`icy-metaint: 16000`, `StreamTitle='Artist - Title'`, pushed by `radio.liq` at each track start), but on iOS 27 AVPlayer doesn't deliver it to `AVPlayerItemMetadataOutput` for this mount (checked 4 Oct 2026, across a track change). Listeners lag the live edge by `stream.bufferSeconds` (22 s), so "what you're hearing" = the `/state` track on air that long ago, as Sub Wave's own player does (#1114).
