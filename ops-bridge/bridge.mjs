// ~/equinox-ops-bridge/bridge.mjs
//
// Equinox ops bridge: the narrow service the Equinox Control app uses for what
// Sub Wave can't do itself (spec §6). It can restart seven allowlisted
// containers, report their state, check RunPod's endpoint health, and map IPs
// to countries from an offline DB-IP file. Nothing else: no create, exec,
// delete, or shell. Every action is appended to an audit log.
//
// Zero dependencies (Docker1 convention: one mounted file on node:22-alpine).
// Docker is reached only through this stack's own socket proxy, whose haproxy
// template allows exactly the calls below.
//
// Auth: every route except GET /health needs `Authorization: Bearer <token>`,
// compared in constant time. Ten failed attempts from one IP lock it out for
// 15 minutes, and each IP gets at most 60 requests a minute.

import http from 'node:http';
import fs from 'node:fs';
import { createHash, timingSafeEqual } from 'node:crypto';
import { pathToFileURL } from 'node:url';
import readline from 'node:readline';

export const ALLOWED = [
  'sub-wave-caddy',
  'sub-wave-broadcast',
  'sub-wave-controller',
  'sub-wave-web',
  'sub-wave-analyzer',
  'sub-wave-docker-proxy',
  'subwave-tts-adapter',
];

// Stack restart order (spec §6), waiting for health between steps.
export const STACK_ORDER = ['sub-wave-controller', 'sub-wave-broadcast', 'sub-wave-caddy', 'sub-wave-web'];

// The controller answers 503 `starting` while it boots. These containers count
// as healthy only once the station's /health says on-air again.
const NEEDS_STATION = new Set(['sub-wave-controller', 'sub-wave-caddy']);

const config = {
  port: Number(process.env.PORT || 8080),
  token: process.env.BRIDGE_TOKEN || '',
  dockerUrl: (process.env.DOCKER_URL || 'http://docker-proxy:2375').replace(/\/$/, ''),
  stationHealthUrl: process.env.STATION_HEALTH_URL || 'http://192.168.2.11:7700/api/health',
  runpodKey: process.env.RUNPOD_API_KEY || '',
  runpodEndpoint: process.env.RUNPOD_ENDPOINT_ID || 'ot8rqceudp6niq',
  geoipCsv: process.env.GEOIP_CSV || '/data/dbip-country-lite.csv',
  auditFile: process.env.AUDIT_FILE || '/data/audit.jsonl',
  restartTimeoutMs: Number(process.env.RESTART_TIMEOUT_MS || 120_000),
};

const log = (...args) => console.log(new Date().toISOString(), ...args);

// ---------------------------------------------------------------------------
// Auth and rate limiting

/** Constant-time token comparison (hashing first makes the lengths equal). */
export function tokenMatches(given, expected) {
  if (!given || !expected) return false;
  const a = createHash('sha256').update(String(given)).digest();
  const b = createHash('sha256').update(String(expected)).digest();
  return timingSafeEqual(a, b);
}

export class RateLimiter {
  constructor({ perMinute = 60, failLimit = 10, lockMs = 15 * 60_000 } = {}) {
    Object.assign(this, { perMinute, failLimit, lockMs });
    this.clients = new Map();
  }

  #client(ip) {
    let c = this.clients.get(ip);
    if (!c) {
      c = { hits: [], fails: 0, lockedUntil: 0 };
      this.clients.set(ip, c);
    }
    return c;
  }

  /** Call once per request. Returns `{ok}` or `{ok: false, retryAfter}` in seconds. */
  check(ip, now = Date.now()) {
    const c = this.#client(ip);
    if (c.lockedUntil > now) return { ok: false, retryAfter: Math.ceil((c.lockedUntil - now) / 1000) };
    c.hits = c.hits.filter((t) => now - t < 60_000);
    if (c.hits.length >= this.perMinute) return { ok: false, retryAfter: Math.ceil((60_000 - (now - c.hits[0])) / 1000) };
    c.hits.push(now);
    return { ok: true };
  }

  fail(ip, now = Date.now()) {
    const c = this.#client(ip);
    c.fails += 1;
    if (c.fails >= this.failLimit) {
      c.lockedUntil = now + this.lockMs;
      c.fails = 0;
    }
  }

  succeed(ip) {
    this.#client(ip).fails = 0;
  }
}

// ---------------------------------------------------------------------------
// Docker (through the socket proxy)

async function docker(path, { method = 'GET' } = {}) {
  const res = await fetch(config.dockerUrl + path, { method, signal: AbortSignal.timeout(20_000) });
  if (res.status === 404) return null;
  if (!res.ok) throw new Error(`docker ${method} ${path.split('?')[0]}: HTTP ${res.status}`);
  return method === 'GET' ? res.json() : null;
}

/** The app-facing view of `docker inspect`. */
export function summarise(name, inspect, now = Date.now()) {
  if (!inspect) return { name, state: 'missing', running: false, health: null, startedAt: null, uptimeSeconds: null };
  const s = inspect.State || {};
  const started = s.Running && s.StartedAt ? Date.parse(s.StartedAt) : NaN;
  return {
    name,
    state: s.Status || 'unknown',
    running: Boolean(s.Running),
    health: s.Health?.Status ?? null,
    startedAt: Number.isFinite(started) ? new Date(started).toISOString() : null,
    uptimeSeconds: Number.isFinite(started) ? Math.max(0, Math.round((now - started) / 1000)) : null,
    restartCount: inspect.RestartCount ?? null,
    image: inspect.Config?.Image ?? null,
  };
}

async function inspect(name) {
  return summarise(name, await docker(`/containers/${name}/json`));
}

async function containers() {
  return Promise.all(ALLOWED.map((name) => inspect(name).catch((e) => ({ name, state: 'error', running: false, error: e.message }))));
}

/** `on-air`, `starting` (503 while the controller boots), or `down`. */
async function stationHealth() {
  try {
    const res = await fetch(config.stationHealthUrl, { signal: AbortSignal.timeout(5_000) });
    if (res.ok) return (await res.json()).status || 'on-air';
    if (res.status === 503) return 'starting';
    return 'down';
  } catch {
    return 'down';
  }
}

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

/** Polls until the container is running (and healthy, if it has a healthcheck). */
async function waitHealthy(name, timeoutMs = config.restartTimeoutMs) {
  const start = Date.now();
  let last = null;
  let station = null;
  while (Date.now() - start < timeoutMs) {
    await sleep(2_000);
    last = await inspect(name).catch(() => last);
    const containerOk = last?.running && (last.health === null || last.health === 'healthy');
    station = NEEDS_STATION.has(name) ? await stationHealth() : null;
    if (containerOk && (station === null || station === 'on-air')) {
      return { ok: true, waitedMs: Date.now() - start, container: last, station };
    }
  }
  return { ok: false, waitedMs: Date.now() - start, container: last, station };
}

async function restartContainer(name) {
  await docker(`/containers/${name}/restart?t=10`, { method: 'POST' });
  return waitHealthy(name);
}

let stackBusy = false;

async function restartStack(audit) {
  const steps = [];
  for (const name of STACK_ORDER) {
    let step;
    try {
      step = { name, ...(await restartContainer(name)) };
    } catch (e) {
      step = { name, ok: false, error: e.message };
    }
    steps.push(step);
    audit({ action: 'stack-step', target: name, ok: step.ok, detail: step.error || `${Math.round((step.waitedMs || 0) / 1000)} s` });
    if (!step.ok) break;
  }
  return { ok: steps.length === STACK_ORDER.length && steps.every((s) => s.ok), steps };
}

// ---------------------------------------------------------------------------
// RunPod

let runpodCache = null;

async function runpodHealth() {
  if (!config.runpodKey) return { ok: false, error: 'RUNPOD_API_KEY is not set' };
  if (runpodCache && Date.now() - runpodCache.at < 15_000) return runpodCache.value;
  let value;
  try {
    const res = await fetch(`https://api.runpod.ai/v2/${config.runpodEndpoint}/health`, {
      headers: { Authorization: `Bearer ${config.runpodKey}` },
      signal: AbortSignal.timeout(10_000),
    });
    const body = await res.json().catch(() => ({}));
    value = res.ok
      ? { ok: true, endpointId: config.runpodEndpoint, jobs: body.jobs ?? null, workers: body.workers ?? null }
      : { ok: false, endpointId: config.runpodEndpoint, error: `RunPod HTTP ${res.status}` };
  } catch (e) {
    value = { ok: false, endpointId: config.runpodEndpoint, error: e.message };
  }
  value.checkedAt = new Date().toISOString();
  runpodCache = { at: Date.now(), value };
  return value;
}

// ---------------------------------------------------------------------------
// GeoIP: DB-IP "IP to Country Lite" CSV (start,end,CC), held in typed arrays.
// IPv6 is keyed by its top 64 bits; country-level ranges don't split a /64.

export function parseIPv4(s) {
  const parts = String(s).split('.');
  if (parts.length !== 4) return null;
  let n = 0;
  for (const p of parts) {
    if (!/^\d{1,3}$/.test(p) || Number(p) > 255) return null;
    n = n * 256 + Number(p);
  }
  return n >>> 0;
}

/** The top 64 bits of an IPv6 address as a BigInt, or null. */
export function parseIPv6Top64(s) {
  s = String(s).toLowerCase().split('%')[0];
  if (!s.includes(':')) return null;
  // An embedded IPv4 tail takes two groups.
  const v4 = s.match(/(\d+\.\d+\.\d+\.\d+)$/);
  if (v4) {
    const n = parseIPv4(v4[1]);
    if (n === null) return null;
    s = s.slice(0, -v4[1].length) + `${(n >>> 16).toString(16)}:${(n & 0xffff).toString(16)}`;
  }
  const halves = s.split('::');
  if (halves.length > 2) return null;
  const head = halves[0] ? halves[0].split(':') : [];
  const tail = halves.length === 2 && halves[1] ? halves[1].split(':') : [];
  const fill = 8 - head.length - tail.length;
  if (fill < 0 || (halves.length === 1 && fill !== 0)) return null;
  const groups = [...head, ...Array(fill).fill('0'), ...tail];
  let top = 0n;
  for (const g of groups.slice(0, 4)) {
    if (!/^[0-9a-f]{1,4}$/.test(g)) return null;
    top = (top << 16n) | BigInt(parseInt(g, 16));
  }
  return top;
}

/** Private, loopback and link-local addresses have no country. */
export function isPrivate(ip) {
  const n = parseIPv4(ip);
  if (n !== null) {
    const a = n >>> 24, b = (n >>> 16) & 0xff;
    return a === 10 || a === 127 || (a === 172 && b >= 16 && b <= 31) || (a === 192 && b === 168) || (a === 169 && b === 254) || a === 0;
  }
  const s = String(ip).toLowerCase();
  return s === '::1' || s.startsWith('fc') || s.startsWith('fd') || s.startsWith('fe80');
}

const packCC = (cc) => (cc.charCodeAt(0) << 8) | cc.charCodeAt(1);
const unpackCC = (n) => String.fromCharCode(n >> 8, n & 0xff);

/** Growable typed arrays for one address family. */
class Ranges {
  constructor(Typed) {
    this.Typed = Typed;
    this.n = 0;
    this.s = new Typed(1 << 16);
    this.e = new Typed(1 << 16);
    this.c = new Uint16Array(1 << 16);
  }

  push(start, end, cc) {
    if (this.n === this.s.length) {
      const grow = (a, T) => { const b = new T(a.length * 2); b.set(a); return b; };
      this.s = grow(this.s, this.Typed);
      this.e = grow(this.e, this.Typed);
      this.c = grow(this.c, Uint16Array);
    }
    this.s[this.n] = start;
    this.e[this.n] = end;
    this.c[this.n] = cc;
    this.n += 1;
  }

  finish() {
    return { s: this.s.slice(0, this.n), e: this.e.slice(0, this.n), c: this.c.slice(0, this.n) };
  }
}

class TableBuilder {
  constructor() {
    this.v4 = new Ranges(Uint32Array);
    this.v6 = new Ranges(BigUint64Array);
  }

  add(line) {
    const [start, end, cc] = line.trim().split(',');
    if (!cc || cc.length !== 2) return;
    if (start.includes(':')) {
      const s = parseIPv6Top64(start), e = parseIPv6Top64(end);
      if (s !== null && e !== null) this.v6.push(s, e, packCC(cc));
    } else {
      const s = parseIPv4(start), e = parseIPv4(end);
      if (s !== null && e !== null) this.v4.push(s, e, packCC(cc));
    }
  }

  finish() {
    return { v4: this.v4.finish(), v6: this.v6.finish() };
  }
}

export class GeoIP {
  constructor() {
    this.v4 = null;
    this.v6 = null;
    this.loadedAt = null;
    this.fileTime = 0;
    this.loading = null;
  }

  get ready() { return this.v4 !== null; }

  /** Loads CSV text (tests and small tables). */
  loadText(text) {
    const t = new TableBuilder();
    for (const line of text.split('\n')) t.add(line);
    return this.#install(t);
  }

  /** Streams the CSV line by line, so the 30 MB file never sits in memory as one
   *  string or as 710,000 small ones. Peak memory stays near the final tables. */
  async loadFile(path) {
    const t = new TableBuilder();
    const lines = readline.createInterface({ input: fs.createReadStream(path), crlfDelay: Infinity });
    for await (const line of lines) t.add(line);
    return this.#install(t);
  }

  #install(t) {
    ({ v4: this.v4, v6: this.v6 } = t.finish());
    this.loadedAt = new Date().toISOString();
    return this;
  }

  /** (Re)loads the file when it has changed. Safe to call often. */
  async refreshFrom(path) {
    if (this.loading) return this.loading;
    let mtime;
    try {
      mtime = fs.statSync(path).mtimeMs;
    } catch (e) {
      if (!this.ready) log(`[geoip] no database at ${path}: ${e.message}`);
      return;
    }
    if (mtime === this.fileTime) return;
    this.loading = this.loadFile(path)
      .then(() => {
        this.fileTime = mtime;
        log(`[geoip] loaded ${this.v4.s.length} IPv4 and ${this.v6.s.length} IPv6 ranges`);
      })
      .catch((e) => log(`[geoip] load failed: ${e.message}`))
      .finally(() => { this.loading = null; });
    return this.loading;
  }

  /** ISO country code, or null (private, unknown `ZZ`, or not found). */
  lookup(ip) {
    if (!this.ready || isPrivate(ip)) return null;
    const v4 = parseIPv4(ip);
    const table = v4 !== null ? this.v4 : this.v6;
    const key = v4 !== null ? v4 : parseIPv6Top64(ip);
    if (key === null) return null;
    let lo = 0, hi = table.s.length - 1;
    while (lo <= hi) {
      const mid = (lo + hi) >> 1;
      if (table.s[mid] > key) hi = mid - 1;
      else if (table.e[mid] < key) lo = mid + 1;
      else {
        const cc = unpackCC(table.c[mid]);
        return cc === 'ZZ' ? null : cc;
      }
    }
    return null;
  }
}

// ---------------------------------------------------------------------------
// Audit log (append-only JSONL)

function makeAudit(file) {
  return (entry) => {
    const line = JSON.stringify({ t: new Date().toISOString(), ...entry });
    try {
      fs.appendFileSync(file, line + '\n');
    } catch (e) {
      log(`[audit] write failed: ${e.message}`);
    }
    log('[audit]', line);
  };
}

function readAudit(file, limit) {
  try {
    const lines = fs.readFileSync(file, 'utf8').trim().split('\n').filter(Boolean);
    return lines.slice(-limit).reverse().map((l) => JSON.parse(l));
  } catch {
    return [];
  }
}

// ---------------------------------------------------------------------------
// HTTP

function send(res, status, body, headers = {}) {
  res.writeHead(status, { 'Content-Type': 'application/json', 'Cache-Control': 'no-store', ...headers });
  res.end(JSON.stringify(body));
}

async function readJSON(req, maxBytes = 64 * 1024) {
  let size = 0;
  const chunks = [];
  for await (const chunk of req) {
    size += chunk.length;
    if (size > maxBytes) throw Object.assign(new Error('body too large'), { status: 413 });
    chunks.push(chunk);
  }
  if (!chunks.length) return {};
  try {
    return JSON.parse(Buffer.concat(chunks).toString('utf8'));
  } catch {
    throw Object.assign(new Error('invalid JSON'), { status: 400 });
  }
}

export function createServer({ limiter = new RateLimiter(), geoip = new GeoIP(), audit = makeAudit(config.auditFile) } = {}) {
  return http.createServer(async (req, res) => {
    const ip = req.socket.remoteAddress || 'unknown';
    const url = new URL(req.url, 'http://bridge');
    const route = `${req.method} ${url.pathname}`;

    try {
      if (route === 'GET /health') return send(res, 200, { status: 'ok' });

      const gate = limiter.check(ip);
      if (!gate.ok) return send(res, 429, { error: 'too many requests' }, { 'Retry-After': String(gate.retryAfter) });

      const given = (req.headers.authorization || '').replace(/^Bearer\s+/i, '');
      if (!tokenMatches(given, config.token)) {
        limiter.fail(ip);
        return send(res, 401, { error: 'unauthorised' });
      }
      limiter.succeed(ip);

      if (route === 'GET /containers') {
        return send(res, 200, { containers: await containers(), station: await stationHealth() });
      }

      const restart = url.pathname.match(/^\/containers\/([a-z0-9_.-]+)\/restart$/);
      if (req.method === 'POST' && restart) {
        const name = restart[1];
        if (!ALLOWED.includes(name)) return send(res, 403, { error: `${name} is not on the allowlist` });
        if (stackBusy) return send(res, 409, { error: 'a stack restart is in progress' });
        audit({ ip, action: 'restart', target: name, ok: null, detail: 'requested' });
        try {
          const result = await restartContainer(name);
          audit({ ip, action: 'restart', target: name, ok: result.ok, detail: result.ok ? `healthy after ${Math.round(result.waitedMs / 1000)} s` : 'not healthy before timeout' });
          return send(res, 200, { name, ...result });
        } catch (e) {
          audit({ ip, action: 'restart', target: name, ok: false, detail: e.message });
          return send(res, 502, { error: e.message });
        }
      }

      if (route === 'POST /stack/restart') {
        if (stackBusy) return send(res, 409, { error: 'a stack restart is already in progress' });
        stackBusy = true;
        audit({ ip, action: 'stack-restart', target: STACK_ORDER.join(' → '), ok: null, detail: 'requested' });
        try {
          // Runs to the end even if the phone disconnects.
          const result = await restartStack((e) => audit({ ip, ...e }));
          audit({ ip, action: 'stack-restart', target: 'stack', ok: result.ok, detail: `${result.steps.length} of ${STACK_ORDER.length} steps` });
          return send(res, 200, result);
        } finally {
          stackBusy = false;
        }
      }

      if (route === 'GET /runpod/health') return send(res, 200, await runpodHealth());

      if (route === 'POST /geoip') {
        const body = await readJSON(req);
        const ips = Array.isArray(body.ips) ? body.ips.slice(0, 500).map(String) : null;
        if (!ips) return send(res, 400, { error: 'expected {ips: [...]}' });
        await geoip.refreshFrom(config.geoipCsv);
        if (!geoip.ready) return send(res, 503, { error: 'no GeoIP database; run update-geoip.sh' });
        const countries = Object.fromEntries(ips.map((a) => [a, geoip.lookup(a)]));
        return send(res, 200, { countries, source: 'DB-IP IP to Country Lite (CC BY 4.0)', loadedAt: geoip.loadedAt });
      }

      if (route === 'GET /audit') {
        const limit = Math.min(Math.max(Number(url.searchParams.get('limit')) || 50, 1), 500);
        return send(res, 200, { entries: readAudit(config.auditFile, limit) });
      }

      return send(res, 404, { error: 'not found' });
    } catch (e) {
      log(`[error] ${route}: ${e.message}`);
      return send(res, e.status || 500, { error: e.message });
    }
  });
}

// ---------------------------------------------------------------------------

if (import.meta.url === pathToFileURL(process.argv[1] || '').href) {
  if (config.token.length < 32) {
    console.error('BRIDGE_TOKEN must be set to at least 32 characters (openssl rand -hex 32).');
    process.exit(1);
  }
  const geoip = new GeoIP();
  await geoip.refreshFrom(config.geoipCsv);
  if (!config.runpodKey) log('[runpod] RUNPOD_API_KEY is empty; /runpod/health will report that');
  createServer({ geoip }).listen(config.port, () => log(`[bridge] listening on :${config.port}`));
}
