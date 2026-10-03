# Proposal: real client IPs at Equinox

**Status:** Change 1 applied and verified by Michael (3 Oct 2026). Changes 2 and 3 are parked. Michael applies these changes himself.
Investigated on 3 Oct 2026 using the live station, `~/equinox-web/nginx.conf`, `~/subwave/docker-compose.override.yml`, and the SUB/WAVE v1.16.0 source. The live `docker-compose.yml` is identical to the v1.16.0 file.

## What actually happens today

```
Listener ──► Cloudflare edge ──► cloudflared (container on Docker1)
   │ adds CF-Connecting-IP, CF-IPCountry, X-Forwarded-For
   ▼ via host port :7710 (hairpin, so the source becomes the gateway)
equinox-web nginx      sees peer 172.29.0.1 (its network's gateway)
   │ XFF = "<whatever came from CF>, 172.29.0.1" ($proxy_add_x_forwarded_for)
   ▼ proxy_pass http://192.168.2.11:7700 (hairpin again)
sub-wave-caddy         sees peer 172.21.0.1 (subwave_default gateway)
   │ peer is not in trusted_proxies (Cloudflare ranges only), so it REPLACES XFF with "172.21.0.1"
   ├──► controller     clientIp() = left-most XFF = 172.21.0.1 for everyone
   └──► Icecast        trusts Caddy (172.21.0.7) and takes left-most XFF = 172.21.0.1
```

Evidence:
- **Icecast:** a test connection over the public URL appeared in `/listeners/connections` as `172.21.0.1`.
- **nginx:** its log shows 198 of 200 requests coming from `172.29.0.1`.
- **LAN clients keep their real IP.** nginx logged `192.168.2.72` directly, because Docker's DNAT preserves the address of LAN traffic. Only the hairpin from a container to the host IP is rewritten to the gateway address.

**Consequences:**
1. Every public-URL client shares **one admin lockout bucket**. A mistyped password in the app, or a bot hitting `/api/settings`, can lock Michael out of the web console for 15 minutes.
2. All per-IP rate limits (requests, likes, station auth) apply to the whole audience as one IP.
3. The Listeners table shows `172.21.0.1` for everyone, so per-connection country and dedup are impossible.
4. **Not affected:** `/audience`. Beacons already read `CF-Connecting-IP` and `CF-IPCountry`, which nginx and Caddy pass through untouched. The landing page simply never sends a beacon (see the API map).

## Change 1: controller keys on CF-Connecting-IP (applied and verified, 3 Oct 2026)

This fixes consequences 1 and 2 on its own. It doesn't depend on the other two changes.

In `~/subwave/.env`, add:

```
TRUST_CF_CONNECTING_IP=1
```

Then recreate the controller. A plain `restart` doesn't re-read `env_file`.

```
cd ~/subwave && docker compose up -d controller
```

- **Listener impact:** the DJ brain and API are down for about 10–30 s, and music keeps playing. Since-boot stats reset, and auto-pick and auto-link revert to on.
- **Verify:** sign in to the web admin through the public URL; it should still work. Ideally, fail the login once from a phone on cellular and check that the web console on another network is unaffected.
- **Effect on the app:** in LAN mode (`:7700` directly, with no CF header), the controller falls back to the left-most XFF. Caddy sets that to the device's real LAN IP, so the phone gets its own bucket, separate from the public one.
- **Residual risk:** a device on the home LAN that hits `:7700` or `:7710` directly could send a fake `CF-Connecting-IP` to dodge the lockout. Only cloudflared and LAN devices can reach those ports, so this is acceptable for a home network.

## Change 2: nginx forwards the real client in X-Forwarded-For (needed for Change 3; parked)

Today nginx *appends* to whatever XFF arrived. Cloudflare passes a client-supplied XFF through, so the left-most entry is forgeable by anyone on the internet. Make nginx state the client IP authoritatively, using `CF-Connecting-IP`, which Cloudflare sets itself.

In `~/equinox-web/nginx.conf`, add this next to the existing `map` lines:

```nginx
# Real client: Cloudflare's own header when present, else the direct (LAN) peer.
map $http_cf_connecting_ip $real_client { default $http_cf_connecting_ip; '' $remote_addr; }
```

In **both** `location` blocks, replace

```nginx
proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
proxy_set_header X-Real-IP $remote_addr;
```

with

```nginx
proxy_set_header X-Forwarded-For $real_client;
proxy_set_header X-Real-IP $real_client;
```

Then apply it:

```
cd ~/equinox-web && docker compose exec equinox-web nginx -t && docker compose exec equinox-web nginx -s reload
```

The reload doesn't drop existing stream connections. On its own, this change does nothing visible until Change 3, because Caddy still overwrites XFF.

## Change 3: Caddy trusts the nginx hop (parked)

Trust **only `172.21.0.1/32`**, the `subwave_default` gateway that nginx's hairpin traffic arrives from. Don't use the upstream doc's `private_ranges`: that includes `192.168.0.0/16` and would let any LAN device forge XFF. LAN devices arrive with their real `192.168.2.x` address, so they stay untrusted under the narrow rule.

The Caddyfile is baked into the image, so the change means mounting a copy:

1. Extract the current file: `cd ~/subwave && docker cp sub-wave-caddy:/etc/caddy/Caddyfile ./Caddyfile`
2. Append ` 172.21.0.1/32` to the end of the `trusted_proxies static` list, after `2c0f:f248::/32`.
3. Add to `docker-compose.override.yml`:
   ```yaml
     caddy:
       volumes:
         - ./Caddyfile:/etc/caddy/Caddyfile:ro
   ```
4. Apply with `docker compose up -d caddy`. This recreates Caddy, so **every listener disconnects for a few seconds** and players reconnect. Do it at a quiet time.

**Result:** Caddy keeps nginx's XFF. Icecast, which already trusts Caddy, then shows the real client IP in `/listeners/connections`, which lets the ops bridge's GeoIP add countries.

**Caveats:**
- **Upstream Caddyfile updates stop flowing in** while the copy is mounted. After each Sub Wave upgrade, re-extract the file and re-add the line. The override survives upgrades, so the mount persists.
- **The gateway IP is tied to the `subwave_default` network.** It's stable unless the network is deleted and recreated, for example by `docker compose down`. Afterwards, check `docker network inspect subwave_default -f '{{(index .IPAM.Config 0).Gateway}}'`.
- **Other containers on Docker1** that call `192.168.2.11:7700` also arrive as `172.21.0.1` and could forge XFF. They're all yours, so the risk is low.

## Recommended order

1. ~~**Change 1 now.** It's the lockout fix and is low risk.~~ Done 3 Oct 2026.
2. **Changes 2 and 3 together**, at a quiet time. Parked.
3. Later, separately: add the beacon to `~/equinox-web/site/index.html` (snippet in `docs/API_MAP.md`).
