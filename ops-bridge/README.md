# Equinox ops bridge

The small LAN-only service behind the Equinox Control app's Tier 4–5 restarts, container state, RunPod health and listener countries (spec §6). It runs at `~/equinox-ops-bridge/` on Docker1.

## What it can and can't do

| Route | Auth | What it does |
|---|---|---|
| `GET /health` | none | `{status: "ok"}`, nothing else |
| `GET /containers` | bearer | State, health and uptime of the seven allowlisted containers (stopped and missing ones included), plus the station's `/health` |
| `POST /containers/:name/restart` | bearer | Restarts one allowlisted container, then waits up to 2 min for it to be running and healthy. For the controller and Caddy it also waits for the station's `/health` to say `on-air` |
| `POST /stack/restart` | bearer | Controller → broadcast → Caddy → web, waiting for health between steps and stopping at the first failure. One at a time (409 while busy). Runs to the end even if the phone disconnects |
| `GET /runpod/health` | bearer | RunPod's `/v2/ot8rqceudp6niq/health` (workers and jobs), cached 15 s. The key stays on Docker1 |
| `POST /geoip` | bearer | `{ips: [...]}` (up to 500) → `{countries: {ip: "AU" \| null}}` from the offline DB-IP file. No third-party calls |
| `GET /audit?limit=` | bearer | The newest audit entries (every restart request, result, and stack step, with the caller's IP) |

The seven allowlisted containers are `sub-wave-caddy`, `sub-wave-broadcast`, `sub-wave-controller`, `sub-wave-web`, `sub-wave-analyzer`, `sub-wave-docker-proxy` and `subwave-tts-adapter`.

**There is no create, exec, stop, delete or shell, and no access to any other container.** The allowlist is enforced twice:

1. **In `bridge.mjs`:** anything else gets a 403 before Docker is called.
2. **In this stack's own socket proxy:** `haproxy.cfg.template` replaces the image's rules. It allows only `GET /containers/json`, `GET /containers/<allowlisted>/json` and `POST /containers/<allowlisted>/restart`. The stock image can't be limited this far with env vars: `POST=1` opens every POST and DELETE under `/containers`, including create.

**Security**

- **Auth:** bearer token compared in constant time.
- **Lockout:** ten bad tokens from one IP lock it out for 15 minutes, and even the right token gets 429 meanwhile.
- **Rate limit:** 60 requests a minute per IP.
- **Exposure:** published on `192.168.2.11:7720` only, not on all interfaces.
- **Isolation:** the proxy sits on an internal network with no ports and no route out.
- **Unprivileged:** the bridge runs as the Node image's `node` user (uid 1000), not root, and has no socket. Only the proxy container touches the Docker socket.

## Deploy (Michael)

From the Mac, in this repo:

```sh
ssh docker1 'mkdir -p ~/equinox-ops-bridge/data'
scp ops-bridge/{bridge.mjs,docker-compose.yml,haproxy.cfg.template,.env.example,update-geoip.sh} docker1:~/equinox-ops-bridge/
```

On Docker1:

```sh
cd ~/equinox-ops-bridge
cp .env.example .env
openssl rand -hex 32            # paste into BRIDGE_TOKEN in .env
grep RUNPOD_API_KEY ~/subwave/tts-adapter.env   # copy the value into .env
chmod 600 .env
./update-geoip.sh
# The bridge runs as the image's `node` user (uid 1000), so data/ must be
# writable by uid 1000. A no-op if your own uid is 1000.
sudo chown -R 1000:1000 data
docker compose up -d
```

## Check it (on Docker1)

```sh
# The proxy's config parses:
docker exec equinox-ops-bridge-docker-proxy haproxy -c -f /usr/local/etc/haproxy/haproxy.cfg

# Public liveness, then an authenticated read:
curl -s http://192.168.2.11:7720/health
TOKEN=$(grep ^BRIDGE_TOKEN= .env | cut -d= -f2)
curl -s -H "Authorization: Bearer $TOKEN" http://192.168.2.11:7720/containers | head -c 400; echo

# The proxy refuses anything outside the allowlist (expect 403 for both):
docker exec equinox-ops-bridge wget -qS -O- http://docker-proxy:2375/images/json 2>&1 | grep HTTP
docker exec equinox-ops-bridge wget -qS -O- --post-data= http://docker-proxy:2375/containers/immich_server/restart 2>&1 | grep HTTP

# GeoIP and RunPod:
curl -s -H "Authorization: Bearer $TOKEN" -H 'Content-Type: application/json' -d '{"ips":["1.1.1.1"]}' http://192.168.2.11:7720/geoip; echo
curl -s -H "Authorization: Bearer $TOKEN" http://192.168.2.11:7720/runpod/health; echo
```

None of these restart anything. The first real restart is yours to make from the app.

Then, in the app: **Settings → Ops bridge**, set the URL to `http://192.168.2.11:7720`, paste the token, and tap **Test bridge**.

## Upkeep

- **GeoIP:** DB-IP publishes a new free country file monthly, and the bridge reloads it by itself when it changes. Run `./update-geoip.sh` monthly, or add a cron line: `5 3 2 * * cd ~/equinox-ops-bridge && ./update-geoip.sh >/dev/null`. The data is CC BY 4.0, so the app credits "IP geolocation by DB-IP" wherever it shows countries.
- **Audit log:** `data/audit.jsonl` is append-only and small (one line per action). It's owned by uid 1000.
- **GeoIP updates:** `update-geoip.sh` writes into `data/`, so run it as a user that can write there (uid 1000, or with `sudo`).
- **Remote access:** if wanted later, use a separate hostname behind Cloudflare Access with a service token, *in addition to* the bearer token (spec §6). Never expose it unauthenticated.

## Tests

```sh
cd ops-bridge
node --test test/*.test.js
DBIP_CSV=/path/to/dbip-country-lite.csv node --test test/*.test.js   # adds a real-data GeoIP check
```

They run the bridge against a fake Docker proxy and station on localhost. They also check the haproxy template's regexes against allowed and refused paths.
