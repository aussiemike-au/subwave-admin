# Fixtures

These are real responses from `https://equinoxradio.app/api`, captured on 3 Oct 2026 against SUB/WAVE v1.16.0 using GET requests only. Each file is named after its route, with `/` replaced by `-` and the query noted in the name where relevant (e.g. `listeners-1440.json` = `/listeners?sinceMinutes=1440`).

How they were redacted:

- **IP addresses:** every IP was replaced with a stable stand-in, so the same real IP always maps to the same stand-in. Private addresses become `10.0.0.N`, public ones `203.0.113.N`, and IPv6 ones `2001:db8::N`.
- **Usernames:** the admin username became `REDACTED_USER`. It also appears as the Navidrome user in `/settings`.
- **Secrets:** values under keys that look like secrets became `REDACTED`. The server already masks real secrets as booleans or empty strings.
- **Trimming:** in `debug.json`, `llm.recentCalls` is cut to 3 entries. The live payload is about 1 MB of prompts.

`GET /doctor` was deliberately **not** captured, because it runs the checks and has side effects. `doctor-last.json` holds the same report shape.

At capture time, `listeners-connections.json` had zero connections. Its row shape is documented in `docs/API_MAP.md`.

## Ops bridge fixtures (`bridge-*.json`)

These come from the real `ops-bridge/bridge.mjs`, run on a Mac on 4 Oct 2026 against a **fake** Docker proxy and station. So the container names and response shapes are real, but the images, start times and restart counts are made up. `bridge-geoip.json` uses the real DB-IP country file. RunPod wasn't configured, so `bridge-runpod-unconfigured.json` shows that error shape. They're a contract test: the app's models must decode what the bridge actually sends.
