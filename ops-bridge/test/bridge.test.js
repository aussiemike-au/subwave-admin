// Run with: node --test test/*.test.js   (Node 22+, no dependencies)
//
// Uses a fake Docker proxy and a fake station on localhost, so nothing here
// touches Docker1 or the live station.

import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import http from 'node:http';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';

const TOKEN = 'a'.repeat(64);
const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'bridge-test-'));

// Fake Docker proxy + station health on one server.
const calls = [];
let stationStatus = 'on-air';
const fake = http.createServer((req, res) => {
  calls.push(`${req.method} ${req.url}`);
  const inspect = req.url.match(/^\/containers\/([^/]+)\/json$/);
  if (req.url === '/api/health') {
    res.writeHead(stationStatus === 'on-air' ? 200 : 503, { 'Content-Type': 'application/json' });
    return res.end(JSON.stringify({ status: stationStatus }));
  }
  if (inspect && inspect[1] === 'sub-wave-analyzer') {
    res.writeHead(404);
    return res.end();
  }
  if (inspect) {
    res.writeHead(200, { 'Content-Type': 'application/json' });
    return res.end(JSON.stringify({ State: { Status: 'running', Running: true, StartedAt: new Date(Date.now() - 90_000).toISOString() }, RestartCount: 0, Config: { Image: 'x' } }));
  }
  if (req.method === 'POST' && /\/restart\?t=10$/.test(req.url)) {
    res.writeHead(204);
    return res.end();
  }
  res.writeHead(403);
  res.end();
});

let bridge, base, mod;

before(async () => {
  await new Promise((r) => fake.listen(0, '127.0.0.1', r));
  const fakeUrl = `http://127.0.0.1:${fake.address().port}`;
  Object.assign(process.env, {
    BRIDGE_TOKEN: TOKEN,
    DOCKER_URL: fakeUrl,
    STATION_HEALTH_URL: `${fakeUrl}/api/health`,
    AUDIT_FILE: path.join(dir, 'audit.jsonl'),
    GEOIP_CSV: path.join(dir, 'missing.csv'),
    RESTART_TIMEOUT_MS: '6000',
  });
  mod = await import('../bridge.mjs');
  bridge = mod.createServer({ limiter: new mod.RateLimiter({ perMinute: 1000, failLimit: 3, lockMs: 60_000 }) });
  await new Promise((r) => bridge.listen(0, '127.0.0.1', r));
  base = `http://127.0.0.1:${bridge.address().port}`;
});

after(() => {
  bridge?.close();
  fake.close();
  fs.rmSync(dir, { recursive: true, force: true });
});

const call = (p, { method = 'GET', token = TOKEN, body } = {}) =>
  fetch(base + p, {
    method,
    headers: { ...(token ? { Authorization: `Bearer ${token}` } : {}), ...(body ? { 'Content-Type': 'application/json' } : {}) },
    body: body ? JSON.stringify(body) : undefined,
  });

test('health is public and says nothing else', async () => {
  const res = await call('/health', { token: null });
  assert.equal(res.status, 200);
  assert.deepEqual(await res.json(), { status: 'ok' });
});

test('token comparison', () => {
  assert.ok(mod.tokenMatches(TOKEN, TOKEN));
  assert.ok(!mod.tokenMatches(TOKEN.slice(1), TOKEN));
  assert.ok(!mod.tokenMatches('', TOKEN));
  assert.ok(!mod.tokenMatches(TOKEN, ''));
});

test('containers lists all seven, missing ones included', async () => {
  const res = await call('/containers');
  assert.equal(res.status, 200);
  const body = await res.json();
  assert.equal(body.containers.length, 7);
  assert.equal(body.containers.find((c) => c.name === 'sub-wave-analyzer').state, 'missing');
  const controller = body.containers.find((c) => c.name === 'sub-wave-controller');
  assert.equal(controller.running, true);
  assert.ok(controller.uptimeSeconds >= 89);
  assert.equal(body.station, 'on-air');
});

test('restart refuses anything off the allowlist without calling Docker', async () => {
  const before = calls.length;
  const res = await call('/containers/immich_server/restart', { method: 'POST' });
  assert.equal(res.status, 403);
  assert.equal(calls.length, before);
});

test('restart waits for the station when restarting the controller', async () => {
  stationStatus = 'starting';
  setTimeout(() => { stationStatus = 'on-air'; }, 2500);
  const res = await call('/containers/sub-wave-controller/restart', { method: 'POST' });
  const body = await res.json();
  assert.equal(res.status, 200);
  assert.equal(body.ok, true);
  assert.equal(body.station, 'on-air');
  assert.ok(body.waitedMs >= 2000);
  assert.ok(calls.includes('POST /containers/sub-wave-controller/restart?t=10'));
});

test('stack restart goes controller, broadcast, caddy, web', async () => {
  calls.length = 0;
  const res = await call('/stack/restart', { method: 'POST' });
  const body = await res.json();
  assert.equal(body.ok, true);
  assert.deepEqual(body.steps.map((s) => s.name), mod.STACK_ORDER);
  const restarts = calls.filter((c) => c.startsWith('POST')).map((c) => c.split('/')[2]);
  assert.deepEqual(restarts, mod.STACK_ORDER);
});

test('every action lands in the audit log', async () => {
  const res = await call('/audit?limit=100');
  const { entries } = await res.json();
  assert.ok(entries.some((e) => e.action === 'restart' && e.target === 'sub-wave-controller' && e.ok === true));
  assert.ok(entries.some((e) => e.action === 'stack-restart' && e.ok === true));
  assert.equal(entries.filter((e) => e.action === 'stack-step').length, 4);
});

test('geoip says so when there is no database', async () => {
  const res = await call('/geoip', { method: 'POST', body: { ips: ['1.0.0.1'] } });
  assert.equal(res.status, 503);
});

test('bad tokens lock the caller out, and then even the right token gets 429', async () => {
  for (let i = 0; i < 3; i++) assert.equal((await call('/containers', { token: 'wrong' })).status, 401);
  const res = await call('/containers');
  assert.equal(res.status, 429);
  assert.ok(Number(res.headers.get('retry-after')) > 0);
});

test('rate limiter window', () => {
  const rl = new mod.RateLimiter({ perMinute: 2 });
  assert.ok(rl.check('x', 0).ok);
  assert.ok(rl.check('x', 1).ok);
  assert.equal(rl.check('x', 2).ok, false);
  assert.ok(rl.check('x', 60_001).ok);
});

test('IP parsing', () => {
  assert.equal(mod.parseIPv4('1.2.3.4'), 0x01020304);
  assert.equal(mod.parseIPv4('256.1.1.1'), null);
  assert.equal(mod.parseIPv6Top64('2001:db8::1'), 0x20010db800000000n);
  assert.equal(mod.parseIPv6Top64('::ffff:1.2.3.4'), 0n);
  assert.equal(mod.parseIPv6Top64('1:2:3:4:5:6:7:8'), 0x0001000200030004n);
  assert.equal(mod.parseIPv6Top64('1::2::3'), null);
  assert.ok(mod.isPrivate('172.21.0.1'));
  assert.ok(mod.isPrivate('192.168.2.72'));
  assert.ok(!mod.isPrivate('203.0.113.9'));
});

test('GeoIP lookups against a small table', () => {
  const geo = new mod.GeoIP().loadText([
    '0.0.0.0,0.255.255.255,ZZ',
    '1.0.0.0,1.0.0.255,AU',
    '1.0.1.0,1.0.3.255,CN',
    '2001:4860::,2001:4860:ffff:ffff:ffff:ffff:ffff:ffff,US',
  ].join('\n'));
  assert.equal(geo.lookup('1.0.0.1'), 'AU');
  assert.equal(geo.lookup('1.0.2.9'), 'CN');
  assert.equal(geo.lookup('0.1.2.3'), null, 'ZZ is unknown');
  assert.equal(geo.lookup('9.9.9.9'), null);
  assert.equal(geo.lookup('2001:4860:4860::8888'), 'US');
  assert.equal(geo.lookup('192.168.1.1'), null, 'private');
});

test('GeoIP streams the real DB-IP file, if present', { skip: !process.env.DBIP_CSV }, async () => {
  const geo = await new mod.GeoIP().loadFile(process.env.DBIP_CSV);
  assert.ok(geo.v4.s.length > 100_000);
  assert.equal(geo.lookup('1.1.1.1'), 'AU');
  assert.ok(geo.lookup('8.8.8.8'));
  assert.ok(geo.lookup('2001:4860:4860::8888'));
});

test('the proxy template allows exactly list, inspect-allowlisted and restart-allowlisted', () => {
  // Mirrors haproxy's rule order with the template's own regexes.
  const tpl = fs.readFileSync(new URL('../haproxy.cfg.template', import.meta.url), 'utf8');
  const acl = new RegExp(tpl.match(/acl allowlisted path,url_dec -m reg -i (\S+)/)[1], 'i');
  const list = new RegExp(tpl.match(/METH_GET \{ path,url_dec -m reg -i (\S+) \}/)[1], 'i');
  const allowed = (method, p) =>
    (method === 'GET' && list.test(p)) ||
    (method === 'GET' && acl.test(p) && /\/json$/i.test(p)) ||
    (method === 'POST' && acl.test(p) && /\/restart$/i.test(p));

  assert.ok(allowed('GET', '/containers/json'));
  assert.ok(allowed('GET', '/v1.47/containers/sub-wave-controller/json'));
  assert.ok(allowed('POST', '/containers/subwave-tts-adapter/restart'));
  for (const name of mod.ALLOWED) assert.ok(allowed('POST', `/containers/${name}/restart`), name);

  assert.ok(!allowed('POST', '/containers/immich_server/restart'));
  assert.ok(!allowed('GET', '/containers/immich_server/json'));
  assert.ok(!allowed('POST', '/containers/create'));
  assert.ok(!allowed('POST', '/containers/sub-wave-controller/exec'));
  assert.ok(!allowed('POST', '/containers/sub-wave-controller/stop'));
  assert.ok(!allowed('DELETE', '/containers/sub-wave-controller'));
  assert.ok(!allowed('POST', '/containers/sub-wave-controller-evil/restart'));
  assert.ok(!allowed('GET', '/images/json'));
});
