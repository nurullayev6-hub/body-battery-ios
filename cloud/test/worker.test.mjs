import { test } from "node:test";
import assert from "node:assert/strict";
import worker, { _test } from "../worker.js";
import { makeDB } from "./d1-shim.mjs";

const TOKEN = "rz_test-token-0123456789abcdef0123456789";
const OTHER = "rz_friend-key-abcdefghijklmnopqrstuvwxyz01";
const INVITE = "invite-code-123";
const env = () => ({ DB: makeDB(new URL("../schema.sql", import.meta.url).pathname), REZERV_INVITE: INVITE });
async function reg(e, key, invite = INVITE) {
  return worker.fetch(req("/v1/register", { invite }, { authorization: "Bearer " + key }), e);
}
const base = "https://rezerv.example.workers.dev";

function req(path, body, headers = {}) {
  return new Request(base + path, { method: body === undefined ? "GET" : "POST", headers: { "content-type": "application/json", ...headers }, body: body === undefined ? undefined : JSON.stringify(body) });
}
const auth = { authorization: "Bearer " + TOKEN };
async function call(e, name, args = {}) {
  const r = await worker.fetch(req("/mcp/" + TOKEN, { jsonrpc: "2.0", id: 7, method: "tools/call", params: { name, arguments: args } }), e);
  const j = await r.json();
  assert.equal(j.id, 7);
  assert.ok(!j.result.isError, j.result.content?.[0]?.text);
  return JSON.parse(j.result.content[0].text);
}

function sample() {
  const today = _test.localDate(new Date(), "Asia/Tashkent");
  const days = [];
  for (let i = 59; i >= 0; i--) {
    const date = _test.addDays(today, -i);
    days.push({ date, rhr: 55 + (i % 5), hrv: 40 + (i % 7), sleepMin: 400 + i, load: i % 2 ? 0 : 60, ctl: 40, atl: 45, tsb: -5, sleep: { score: 70 + (i % 10) } });
  }
  return {
    schema: "rezerv-sync-1", generated: new Date().toISOString(), timezone: "Asia/Tashkent",
    profile: { maxHR: 190, restingHR: 55 },
    status: { readiness: { score: 72 }, load: { ctl: 40, atl: 45, tsb: -5, acwr: 1.1 }, performance: { vo2max: { estimate: 48 } } },
    days,
    workouts: [{ id: "11111111-2222-3333-4444-555555555555", start: today + "T07:30:00+05:00", sport: "run", type: "Бег", durationMin: 45, distanceKm: 8.1, hrTSS: 55 }],
    streams: [{ id: "11111111-2222-3333-4444-555555555555", hr: [120, 140, 150], speedMps: [2.8, 3, 3.1] }],
    details: [{ date: today, series5min: { hr: [60, 61] }, sleep: { hypnogram5min: "ccddrra" } }],
  };
}

test("registration and auth", async () => {
  const e = env();
  assert.equal((await worker.fetch(req("/v1/ingest", {}), e)).status, 401);
  assert.equal((await worker.fetch(req("/v1/ingest", {}, auth), e)).status, 401); // не зарегистрирован
  assert.equal((await worker.fetch(req("/mcp/" + TOKEN, { jsonrpc: "2.0", id: 1, method: "tools/list" }), e)).status, 401);
  assert.equal((await reg(e, TOKEN, "wrong")).status, 403);
  assert.equal((await reg(e, "short")).status, 400);
  assert.equal((await reg({ ...e, REZERV_INVITE: "" }, TOKEN)).status, 403);
  const r = await reg(e, TOKEN);
  assert.equal(r.status, 200); assert.equal((await r.json()).existing, false);
  assert.equal((await (await reg(e, TOKEN, "anything")).json()).existing, true);
  assert.equal((await worker.fetch(req("/v1/ping", undefined, auth), e)).status, 200);
  assert.equal((await reg({ ...e, MAX_USERS: "1" }, OTHER)).status, 403);
});

test("users are isolated; delete removes everything", async () => {
  const e = env();
  await reg(e, TOKEN); await reg(e, OTHER);
  await worker.fetch(req("/v1/ingest", sample(), auth), e);
  const other = async (name, args = {}) => {
    const r = await worker.fetch(req("/mcp/" + OTHER, { jsonrpc: "2.0", id: 1, method: "tools/call", params: { name, arguments: args } }), e);
    return JSON.parse((await r.json()).result.content[0].text);
  };
  assert.equal((await other("rezerv_daily_metrics", { days: 60 })).count, 0);
  assert.equal((await other("rezerv_workouts", { days: 60 })).count, 0);
  assert.equal((await other("rezerv_workout", { id: "11111111-2222-3333-4444-555555555555" })).error, "Тренировка не найдена");
  assert.equal((await other("rezerv_today")).status, null);
  assert.equal((await call(e, "rezerv_daily_metrics", { days: 60 })).count, 60);
  const d = await worker.fetch(req("/v1/delete", {}, auth), e);
  assert.equal(d.status, 200);
  assert.equal((await worker.fetch(req("/v1/ping", undefined, auth), e)).status, 401);
  await reg(e, TOKEN);
  assert.equal((await call(e, "rezerv_daily_metrics", { days: 60 })).count, 0);
});

test("ingest + MCP handshake + tools", async () => {
  const e = env();
  await reg(e, TOKEN);
  const r = await worker.fetch(req("/v1/ingest", sample(), auth), e);
  assert.equal(r.status, 200);
  const c = await r.json();
  assert.equal(c.days, 60); assert.equal(c.workouts, 1);

  // частичное обновление не стирает старые поля
  const today = _test.localDate(new Date(), "Asia/Tashkent");
  await worker.fetch(req("/v1/ingest", { days: [{ date: today, readiness: 80, rhr: null }] }, auth), e);

  // вложенный объект заменяется целиком: старых источников расхода в нём не остаётся
  const src = async (bySource) => {
    await worker.fetch(req("/v1/ingest", { days: [{ date: today, reserve: { end: 50, bySource } }] }, auth), e);
    return (await call(e, "rezerv_daily_metrics", { days: 1 })).days[0];
  };
  await src({ Сон: 40, Отдых: 5 });
  const re = await src({ Сон: 40, Ходьба: -3 });
  assert.deepEqual(re.reserve.bySource, { Сон: 40, Ходьба: -3 });
  assert.equal(re.readiness, 80);

  const init = await (await worker.fetch(req("/mcp/" + TOKEN, { jsonrpc: "2.0", id: 1, method: "initialize", params: { protocolVersion: "2025-06-18", capabilities: {}, clientInfo: { name: "t", version: "1" } } }), e)).json();
  assert.equal(init.result.protocolVersion, "2025-06-18");
  const n = await worker.fetch(req("/mcp/" + TOKEN, { jsonrpc: "2.0", method: "notifications/initialized" }), e);
  assert.equal(n.status, 202);
  const list = await (await worker.fetch(req("/mcp", { jsonrpc: "2.0", id: 2, method: "tools/list" }, auth), e)).json();
  assert.ok(list.result.tools.length >= 12);
  for (const t of list.result.tools) assert.equal(t.inputSchema.type, "object");

  const t = await call(e, "rezerv_today");
  assert.equal(t.status.readiness.score, 72);
  const d = t.days.find((x) => x.date === today);
  assert.equal(d.readiness, 80); assert.equal(typeof d.rhr, "number");
  assert.ok(t.sync.hoursSinceSync < 1);

  const dm = await call(e, "rezerv_daily_metrics", { days: 7, fields: ["rhr"] });
  assert.equal(dm.count, 7); assert.deepEqual(Object.keys(dm.days[0]).sort(), ["date", "rhr"]);

  const sl = await call(e, "rezerv_sleep", { days: 3, hypnogram: true });
  assert.equal(sl.nights.at(-1).hypnogram5min, "ccddrra");

  const w = await call(e, "rezerv_workouts", { days: 7, sport: "run" });
  assert.equal(w.count, 1);
  const one = await call(e, "rezerv_workout", { id: w.workouts[0].id, stream: true });
  assert.deepEqual(one.perMinute.hr, [120, 140, 150]);

  const tl = await call(e, "rezerv_training_load", { days: 14 });
  assert.equal(tl.pmc.length, 14); assert.equal(tl.current.acwr, 1.1);

  const tr = await call(e, "rezerv_trend", { metric: "sleep.score", days: 60 });
  assert.equal(tr.n, 60); assert.ok(tr.baseline60 > 0);

  const cp = await call(e, "rezerv_compare_periods", {});
  assert.equal(cp.metrics[0].periodB.n, 14);

  const co = await call(e, "rezerv_correlate", { x: "load", y: "hrv", lag: 1, days: 60 });
  assert.ok(co.n >= 50); assert.ok(co.pearson >= -1 && co.pearson <= 1);

  assert.deepEqual((await call(e, "rezerv_day_detail", {})).series5min.hr, [60, 61]);
  assert.equal((await call(e, "rezerv_performance")).vo2max.estimate, 48);
  assert.equal((await call(e, "rezerv_data_coverage")).days.n, 60);
  await worker.fetch(req("/v1/ingest", { workouts: [] }, auth), e);
  assert.equal((await call(e, "rezerv_data_coverage")).timezone, "Asia/Tashkent");

  const s = await call(e, "rezerv_note_save", { text: "Цель: полумарафон в апреле", kind: "goal" });
  assert.ok(s.id);
  assert.equal((await call(e, "rezerv_notes")).notes[0].text, "Цель: полумарафон в апреле");
  assert.equal((await call(e, "rezerv_note_delete", { id: s.id })).deleted, true);

  const bad = await (await worker.fetch(req("/mcp/" + TOKEN, { jsonrpc: "2.0", id: 9, method: "nope" }), e)).json();
  assert.equal(bad.error.code, -32601);
});
