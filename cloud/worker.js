// «Резерв Облако»: приём данных из приложения Резерв и MCP-сервер для Claude.
// Cloudflare Worker + D1, без зависимостей. Один владелец: доступ по секрету REZERV_TOKEN.
//
//   POST /v1/ingest            Authorization: Bearer <token>   — данные с iPhone
//   GET  /v1/ping              Authorization: Bearer <token>   — проверка связи
//   POST /mcp/<token>                                         — MCP (Streamable HTTP, без сессий)
//   POST /mcp                  Authorization: Bearer <token>   — то же, токен в заголовке

const SERVER = { name: "rezerv-cloud", version: "1.0.0" };
const PROTOCOLS = ["2025-06-18", "2025-03-26", "2024-11-05"];
const MAX_BODY = 8 * 1024 * 1024;
const SPORTS = ["run", "ride", "walk", "swim", "strength", "team", "other"];

// ---------------------------------------------------------------- HTTP

export default {
  async fetch(request, env) {
    try {
      return await route(request, env);
    } catch (e) {
      return json({ error: "internal", message: String(e && e.message || e) }, 500);
    }
  },
};

async function route(request, env) {
  const url = new URL(request.url);
  const path = url.pathname.replace(/\/+$/, "") || "/";
  if (request.method === "OPTIONS") return new Response(null, { status: 204, headers: cors() });

  if (path === "/") {
    return new Response("Rezerv Cloud is running. Add <this address>/mcp/<your token> as a custom connector in Claude.\n",
      { headers: { "content-type": "text/plain; charset=utf-8" } });
  }

  if (path === "/v1/ingest" || path === "/v1/ping") {
    if (!authorized(bearer(request), env)) return json({ error: "unauthorized" }, 401);
    if (path === "/v1/ping") return json({ ok: true, server: SERVER, coverage: await coverage(env.DB) });
    if (request.method !== "POST") return json({ error: "method not allowed" }, 405);
    const body = await readJSON(request);
    if (!body) return json({ error: "bad json" }, 400);
    const res = await ingest(env.DB, body);
    return json({ ok: true, ...res });
  }

  if (path === "/mcp" || path.startsWith("/mcp/")) {
    const token = path.startsWith("/mcp/") ? decodeURIComponent(path.slice(5)) : bearer(request);
    if (!authorized(token, env)) return json({ error: "unauthorized" }, 401);
    if (request.method === "GET") return new Response("Method Not Allowed", { status: 405, headers: { allow: "POST", ...cors() } });
    if (request.method === "DELETE") return new Response(null, { status: 204, headers: cors() });
    if (request.method !== "POST") return json({ error: "method not allowed" }, 405);
    const msg = await readJSON(request);
    if (msg === null) return json(rpcError(null, -32700, "Parse error"), 400);
    if (Array.isArray(msg)) {
      const out = (await Promise.all(msg.map((m) => rpc(m, env)))).filter(Boolean);
      return out.length ? json(out) : new Response(null, { status: 202, headers: cors() });
    }
    const out = await rpc(msg, env);
    return out ? json(out) : new Response(null, { status: 202, headers: cors() });
  }

  return json({ error: "not found" }, 404);
}

function cors() {
  return {
    "access-control-allow-origin": "*",
    "access-control-allow-methods": "GET, POST, DELETE, OPTIONS",
    "access-control-allow-headers": "authorization, content-type, mcp-protocol-version, mcp-session-id",
  };
}

function json(obj, status = 200) {
  return new Response(JSON.stringify(obj), { status, headers: { "content-type": "application/json", ...cors() } });
}

async function readJSON(request) {
  const len = Number(request.headers.get("content-length") || 0);
  if (len > MAX_BODY) return null;
  const text = await request.text();
  if (text.length > MAX_BODY) return null;
  try { return JSON.parse(text); } catch { return null; }
}

function bearer(request) {
  const h = request.headers.get("authorization") || "";
  return h.toLowerCase().startsWith("bearer ") ? h.slice(7).trim() : "";
}

/** Сравнение без утечки по времени. Допускается несколько токенов через запятую (смена токена без простоя). */
function authorized(token, env) {
  if (!token || !env.REZERV_TOKEN) return false;
  let ok = false;
  for (const t of String(env.REZERV_TOKEN).split(",").map((s) => s.trim()).filter((s) => s.length >= 16)) {
    if (t.length !== token.length) continue;
    let diff = 0;
    for (let i = 0; i < t.length; i++) diff |= t.charCodeAt(i) ^ token.charCodeAt(i);
    if (diff === 0) ok = true;
  }
  return ok;
}

// ---------------------------------------------------------------- Приём данных

const isDay = (s) => typeof s === "string" && /^\d{4}-\d{2}-\d{2}$/.test(s);
const isId = (s) => typeof s === "string" && /^[A-Za-z0-9-]{8,64}$/.test(s);

/** Убирает null, чтобы json_patch не стирал старые поля */
function clean(v) {
  if (Array.isArray(v)) return v;
  if (v && typeof v === "object") {
    const o = {};
    for (const [k, x] of Object.entries(v)) if (x !== null && x !== undefined) o[k] = clean(x);
    return o;
  }
  return v;
}

export async function ingest(db, body) {
  const now = new Date().toISOString();
  const st = [];
  const counts = { days: 0, workouts: 0, streams: 0, details: 0 };

  const upsert = (table, key, keyVal, data, extra = {}) => {
    const cols = [key, ...Object.keys(extra), "data", "updated"];
    const vals = [keyVal, ...Object.values(extra), JSON.stringify(clean(data)), now];
    const sets = [...Object.keys(extra).map((c) => `${c} = excluded.${c}`),
      `data = json_patch(${table}.data, excluded.data)`, "updated = excluded.updated"];
    st.push(db.prepare(`INSERT INTO ${table} (${cols.join(", ")}) VALUES (${cols.map(() => "?").join(", ")})
      ON CONFLICT(${key}) DO UPDATE SET ${sets.join(", ")}`).bind(...vals));
  };
  const replace = (table, key, keyVal, data) => {
    st.push(db.prepare(`INSERT OR REPLACE INTO ${table} (${key}, data, updated) VALUES (?, ?, ?)`)
      .bind(keyVal, JSON.stringify(data), now));
  };

  const meta = { generated: body.generated || now, timezone: body.timezone || "UTC", app: body.app || null, received: now };
  replace("snapshot", "key", "meta", meta);
  if (body.profile && typeof body.profile === "object") replace("snapshot", "key", "profile", body.profile);
  if (body.status && typeof body.status === "object") replace("snapshot", "key", "status", body.status);

  for (const d of arr(body.days)) {
    if (!isDay(d.date)) continue;
    upsert("days", "date", d.date, d); counts.days++;
  }
  for (const w of arr(body.workouts)) {
    if (!isId(w.id) || typeof w.start !== "string") continue;
    upsert("workouts", "id", w.id, w, { start: w.start, sport: SPORTS.includes(w.sport) ? w.sport : "other" });
    counts.workouts++;
  }
  for (const s of arr(body.streams)) {
    if (!isId(s.id)) continue;
    replace("streams", "id", s.id, s); counts.streams++;
  }
  for (const d of arr(body.details)) {
    if (!isDay(d.date)) continue;
    replace("details", "date", d.date, d); counts.details++;
  }
  for (const id of arr(body.deletedWorkouts)) {
    if (!isId(id)) continue;
    st.push(db.prepare("DELETE FROM workouts WHERE id = ?").bind(id));
    st.push(db.prepare("DELETE FROM streams WHERE id = ?").bind(id));
  }
  // D1 ограничивает размер одного batch; режем на части
  for (let i = 0; i < st.length; i += 50) await db.batch(st.slice(i, i + 50));
  return counts;
}

const arr = (v) => (Array.isArray(v) ? v.filter((x) => x && typeof x === "object" || typeof x === "string") : []);

// ---------------------------------------------------------------- Чтение

async function snap(db, key) {
  const r = await db.prepare("SELECT data, updated FROM snapshot WHERE key = ?").bind(key).first();
  return r ? { ...JSON.parse(r.data), _updated: r.updated } : null;
}

async function todayISO(db) {
  const m = await snap(db, "meta");
  return localDate(new Date(), m?.timezone || "UTC");
}

function localDate(d, tz) {
  try {
    return new Intl.DateTimeFormat("en-CA", { timeZone: tz, year: "numeric", month: "2-digit", day: "2-digit" }).format(d);
  } catch {
    return d.toISOString().slice(0, 10);
  }
}

function addDays(day, n) {
  const d = new Date(day + "T12:00:00Z");
  d.setUTCDate(d.getUTCDate() + n);
  return d.toISOString().slice(0, 10);
}

/** from/to/days → [from, to] включительно */
async function range(db, a, defDays = 30, maxDays = 400) {
  const to = isDay(a.to) ? a.to : await todayISO(db);
  let from = isDay(a.from) ? a.from : addDays(to, -(clampInt(a.days, 1, maxDays, defDays) - 1));
  if (from > to) from = to;
  return [from, to];
}

function clampInt(v, lo, hi, def) {
  const n = Number.parseInt(v, 10);
  return Number.isFinite(n) ? Math.min(hi, Math.max(lo, n)) : def;
}

async function daysIn(db, from, to) {
  const { results } = await db.prepare("SELECT date, data FROM days WHERE date BETWEEN ? AND ? ORDER BY date").bind(from, to).all();
  return results.map((r) => ({ date: r.date, ...JSON.parse(r.data) }));
}

async function workoutsIn(db, from, to, sport, limit = 200) {
  // start хранится как ISO с поясом; сравнение по первым 10 символам = местная дата начала
  let sql = "SELECT id, data FROM workouts WHERE substr(start, 1, 10) BETWEEN ? AND ?";
  const args = [from, to];
  if (sport && SPORTS.includes(sport)) { sql += " AND sport = ?"; args.push(sport); }
  sql += " ORDER BY start DESC LIMIT ?"; args.push(limit);
  const { results } = await db.prepare(sql).bind(...args).all();
  return results.map((r) => JSON.parse(r.data));
}

export async function coverage(db) {
  const q = async (sql) => (await db.prepare(sql).first()) || {};
  const d = await q("SELECT COUNT(*) n, MIN(date) first, MAX(date) last FROM days");
  const w = await q("SELECT COUNT(*) n, MIN(start) first, MAX(start) last FROM workouts");
  const s = await q("SELECT COUNT(*) n FROM streams");
  const x = await q("SELECT COUNT(*) n, MIN(date) first, MAX(date) last FROM details");
  const meta = await snap(db, "meta");
  return {
    days: d, workouts: w, workoutStreams: s.n, detailedDays: x,
    lastSync: meta?.received || null, dataGenerated: meta?.generated || null, timezone: meta?.timezone || null,
    hoursSinceSync: meta?.received ? round1((Date.now() - Date.parse(meta.received)) / 3.6e6) : null,
  };
}

// ---------------------------------------------------------------- Статистика

const round1 = (v) => (v == null || !Number.isFinite(v) ? null : Math.round(v * 10) / 10);
const round2 = (v) => (v == null || !Number.isFinite(v) ? null : Math.round(v * 100) / 100);
const mean = (v) => (v.length ? v.reduce((a, b) => a + b, 0) / v.length : null);
function sd(v) {
  if (v.length < 2) return null;
  const m = mean(v);
  return Math.sqrt(v.reduce((a, b) => a + (b - m) ** 2, 0) / (v.length - 1));
}

/** Достаёт метрику дня: поддерживаются вложенные пути вроде sleep.score */
function metric(day, name) {
  const v = name.split(".").reduce((o, k) => (o == null ? undefined : o[k]), day);
  return typeof v === "number" && Number.isFinite(v) ? v : null;
}

const METRICS = {
  rhr: "пульс покоя, уд/мин",
  hrv: "HRV SDNN за ночь, мс",
  sleepMin: "сон за ночь, мин",
  sleepOnsetMin: "время засыпания, минут от 18:00",
  resp: "частота дыхания, вдох/мин",
  spo2: "SpO2 среднее, %",
  steps: "шаги за день",
  load: "нагрузка дня hrTSS",
  trimp: "TRIMP дня",
  ctl: "форма CTL (42 дня)",
  atl: "усталость ATL (7 дней)",
  tsb: "свежесть TSB = CTL − ATL",
  readiness: "готовность 0–100",
  "reserve.end": "резерв энергии на конец дня",
  "reserve.high": "максимум резерва за день",
  "reserve.charged": "сколько резерв зарядился",
  "reserve.drained": "сколько резерв потратил",
  stressAvg: "средний стресс бодрствования 0–100",
  "sleep.score": "оценка сна 0–100",
  "sleep.efficiency": "эффективность сна, %",
  "sleep.hrvAvgMs": "HRV во сне, мс",
  "sleep.hrMin": "минимальный пульс во сне",
  "sleep.stagesMin.deep": "глубокий сон, мин",
  "sleep.stagesMin.rem": "REM-сон, мин",
};

function trendStats(days, name) {
  const pts = days.map((d) => [d.date, metric(d, name)]).filter((p) => p[1] != null);
  const vals = pts.map((p) => p[1]);
  if (!vals.length) return { metric: name, n: 0 };
  const last7 = vals.slice(-7), last30 = vals.slice(-30), base = vals.slice(-67, -7);
  const b = base.length >= 10 ? mean(base) : null, s = base.length >= 10 ? sd(base) : null;
  // наклон за неделю (МНК по номерам дней)
  const t0 = Date.parse(pts[0][0]);
  const xs = pts.map((p) => (Date.parse(p[0]) - t0) / 864e5);
  const mx = mean(xs), my = mean(vals);
  const sxx = xs.reduce((a, x) => a + (x - mx) ** 2, 0);
  const slope = sxx > 0 ? xs.reduce((a, x, i) => a + (x - mx) * (vals[i] - my), 0) / sxx : null;
  return {
    metric: name, description: METRICS[name] || null, n: vals.length,
    first: pts[0][0], last: pts[pts.length - 1][0], latest: round1(vals[vals.length - 1]),
    mean7: round1(mean(last7)), mean30: round1(mean(last30)), meanAll: round1(my),
    baseline60: round1(b), sd60: round1(s), z7: b != null && s ? round2((mean(last7) - b) / s) : null,
    min: round1(Math.min(...vals)), max: round1(Math.max(...vals)),
    slopePerWeek: round2(slope != null ? slope * 7 : null),
  };
}

function pearson(x, y) {
  const n = x.length;
  if (n < 5) return null;
  const mx = mean(x), my = mean(y);
  let sxy = 0, sxx = 0, syy = 0;
  for (let i = 0; i < n; i++) { sxy += (x[i] - mx) * (y[i] - my); sxx += (x[i] - mx) ** 2; syy += (y[i] - my) ** 2; }
  return sxx > 0 && syy > 0 ? sxy / Math.sqrt(sxx * syy) : null;
}

// ---------------------------------------------------------------- MCP-инструменты

const rangeProps = {
  from: { type: "string", description: "Начало периода YYYY-MM-DD (включительно)" },
  to: { type: "string", description: "Конец периода YYYY-MM-DD (включительно), по умолчанию сегодня" },
  days: { type: "integer", description: "Сколько последних дней, если from не задан" },
};
const metricEnum = Object.keys(METRICS);
const ro = { readOnlyHint: true, openWorldHint: false };

const TOOLS = [
  {
    name: "rezerv_today",
    description: "Сводка на сегодня из приложения Резерв (данные Apple Health, рассчитанные на iPhone): готовность 0–100 с разбором, совет, отклонения от нормы, резерв энергии, форма/усталость/свежесть (CTL/ATL/TSB), ACWR, монотонность, недосып, тренды HRV/пульса покоя/сна/дыхания, профиль (макс. пульс, порог, пульс покоя) и давность синхронизации. Начинайте анализ с этого инструмента.",
    inputSchema: { type: "object", properties: {} },
    annotations: ro,
    run: async (db) => {
      const status = await snap(db, "status");
      const profile = await snap(db, "profile");
      const today = await todayISO(db);
      const rows = await daysIn(db, addDays(today, -1), today);
      return { today, status, profile, days: rows, sync: await coverage(db) };
    },
  },
  {
    name: "rezerv_daily_metrics",
    description: "Показатели по дням: пульс покоя, HRV, сон (минуты, время засыпания, оценка, фазы), дыхание, SpO2, шаги, нагрузка дня (hrTSS, TRIMP), CTL/ATL/TSB, готовность, резерв энергии (конец/максимум/заряд/расход), средний стресс. По умолчанию 30 дней, до 400.",
    inputSchema: { type: "object", properties: { ...rangeProps, fields: { type: "array", items: { type: "string" }, description: "Оставить только эти поля (например rhr, hrv, load)" } } },
    annotations: ro,
    run: async (db, a) => {
      const [from, to] = await range(db, a, 30);
      let rows = await daysIn(db, from, to);
      if (Array.isArray(a.fields) && a.fields.length) {
        const keep = new Set(["date", ...a.fields]);
        rows = rows.map((r) => Object.fromEntries(Object.entries(r).filter(([k]) => keep.has(k))));
      }
      return { from, to, count: rows.length, days: rows };
    },
  },
  {
    name: "rezerv_sleep",
    description: "Сон по ночам (ночь относится к дню пробуждения): начало и конец, в кровати и во сне, засыпание, фазы (deep/core/rem/awake), эффективность, пробуждения, HRV и пульс во сне, дыхание, оценка 0–100 с разбором, заряд резерва за ночь. hypnogram=true добавляет 5-минутную гипнограмму (d глубокий, c основной, r REM, a бодрствование).",
    inputSchema: { type: "object", properties: { ...rangeProps, hypnogram: { type: "boolean" } } },
    annotations: ro,
    run: async (db, a) => {
      const [from, to] = await range(db, a, 14, 120);
      const rows = await daysIn(db, from, to);
      const nights = rows.map((d) => ({ date: d.date, sleepMin: d.sleepMin ?? null, sleepOnsetMin: d.sleepOnsetMin ?? null, hrv: d.hrv ?? null, rhr: d.rhr ?? null, ...(d.sleep || {}) }));
      if (a.hypnogram) {
        const { results } = await db.prepare("SELECT date, data FROM details WHERE date BETWEEN ? AND ?").bind(from, to).all();
        const h = Object.fromEntries(results.map((r) => [r.date, JSON.parse(r.data).sleep?.hypnogram5min]));
        for (const n of nights) if (h[n.date]) n.hypnogram5min = h[n.date];
      }
      return { from, to, count: nights.length, note: "sleepOnsetMin — минуты от 18:00 предыдущего дня", nights };
    },
  },
  {
    name: "rezerv_workouts",
    description: "Список тренировок за период (новые сверху): вид спорта, длительность, дистанция, темп/скорость, средний и макс. пульс, ккал, TRIMP, hrTSS, минуты в трёх зонах интенсивности (легко/средне/тяжело относительно порога) и в пяти зонах от макс. пульса, каденс, набор высоты, эффект, восстановление пульса за минуту, отрезки по км, оценка VO2max, аэробная эффективность и дрейф пульса. sport: run, ride, walk, swim, strength, team, other.",
    inputSchema: { type: "object", properties: { ...rangeProps, sport: { type: "string", enum: SPORTS }, limit: { type: "integer", description: "До 200, по умолчанию 50" } } },
    annotations: ro,
    run: async (db, a) => {
      const [from, to] = await range(db, a, 30, 400);
      const list = await workoutsIn(db, from, to, a.sport, clampInt(a.limit, 1, 200, 50));
      return { from, to, count: list.length, workouts: list };
    },
  },
  {
    name: "rezerv_workout",
    description: "Одна тренировка целиком по id (из rezerv_workouts). stream=true добавляет поминутные ряды: пульс, скорость (м/с), каденс.",
    inputSchema: { type: "object", properties: { id: { type: "string" }, stream: { type: "boolean" } }, required: ["id"] },
    annotations: ro,
    run: async (db, a) => {
      const r = await db.prepare("SELECT data FROM workouts WHERE id = ?").bind(String(a.id || "")).first();
      if (!r) return { error: "Тренировка не найдена" };
      const out = JSON.parse(r.data);
      if (a.stream) {
        const s = await db.prepare("SELECT data FROM streams WHERE id = ?").bind(out.id).first();
        out.perMinute = s ? JSON.parse(s.data) : null;
      }
      return out;
    },
  },
  {
    name: "rezerv_training_load",
    description: "Тренировочная нагрузка: ряд по дням (нагрузка hrTSS, CTL, ATL, TSB), текущие форма/усталость/свежесть и их оценка, рост формы за неделю (ramp), ACWR (острая 7 дн / хроническая 28 дн), монотонность и напряжение, нагрузка по неделям, доли видов спорта, распределение интенсивности (поляризованное/пирамидальное/пороговое) и индекс поляризации.",
    inputSchema: { type: "object", properties: { ...rangeProps } },
    annotations: ro,
    run: async (db, a) => {
      const [from, to] = await range(db, a, 90, 400);
      const rows = (await daysIn(db, from, to)).map((d) => ({ date: d.date, load: d.load ?? 0, ctl: d.ctl ?? null, atl: d.atl ?? null, tsb: d.tsb ?? null }));
      const s = await snap(db, "status");
      return { from, to, current: s?.load || null, intensity: s?.intensity || null, weeks: s?.weeks || null, sports: s?.sports || null, pmc: rows };
    },
  },
  {
    name: "rezerv_trend",
    description: "Статистика метрики за период: последнее значение, средние за 7 и 30 дней, личная норма (60 дней до последней недели) и разброс, z-отклонение последней недели, минимум, максимум, наклон за неделю. Метрики: " + metricEnum.join(", ") + ".",
    inputSchema: { type: "object", properties: { metric: { type: "string", enum: metricEnum }, ...rangeProps }, required: ["metric"] },
    annotations: ro,
    run: async (db, a) => {
      const [from, to] = await range(db, a, 90, 400);
      if (!METRICS[a.metric]) return { error: "Неизвестная метрика", metrics: METRICS };
      return { from, to, ...trendStats(await daysIn(db, from, to), a.metric) };
    },
  },
  {
    name: "rezerv_compare_periods",
    description: "Сравнение двух периодов по средним значениям метрик (например, неделя до и после смены режима). По умолчанию сравнивает последние 14 дней с 14 днями перед ними.",
    inputSchema: {
      type: "object",
      properties: {
        a_from: { type: "string" }, a_to: { type: "string" }, b_from: { type: "string" }, b_to: { type: "string" },
        metrics: { type: "array", items: { type: "string", enum: metricEnum } },
      },
    },
    annotations: ro,
    run: async (db, a) => {
      const t = await todayISO(db);
      const bTo = isDay(a.b_to) ? a.b_to : t, bFrom = isDay(a.b_from) ? a.b_from : addDays(bTo, -13);
      const aTo = isDay(a.a_to) ? a.a_to : addDays(bFrom, -1), aFrom = isDay(a.a_from) ? a.a_from : addDays(aTo, -13);
      const names = Array.isArray(a.metrics) && a.metrics.length ? a.metrics.filter((m) => METRICS[m]) : ["rhr", "hrv", "sleepMin", "sleep.score", "load", "tsb", "readiness", "reserve.end"];
      const A = await daysIn(db, aFrom, aTo), B = await daysIn(db, bFrom, bTo);
      const avg = (rows, m) => { const v = rows.map((d) => metric(d, m)).filter((x) => x != null); return { mean: round1(mean(v)), n: v.length }; };
      const out = names.map((m) => {
        const x = avg(A, m), y = avg(B, m);
        return { metric: m, description: METRICS[m], periodA: x, periodB: y, change: x.mean != null && y.mean != null ? round1(y.mean - x.mean) : null };
      });
      return { periodA: [aFrom, aTo], periodB: [bFrom, bTo], metrics: out };
    },
  },
  {
    name: "rezerv_correlate",
    description: "Связь двух дневных метрик с задержкой (коэффициент Пирсона): например, влияет ли нагрузка (load) на HRV следующего дня (lag=1) или сон на готовность. Также отдаёт средний y при высоких и низких x (верхняя и нижняя треть).",
    inputSchema: {
      type: "object",
      properties: { x: { type: "string", enum: metricEnum }, y: { type: "string", enum: metricEnum }, lag: { type: "integer", description: "На сколько дней y позже x (0–7)" }, ...rangeProps },
      required: ["x", "y"],
    },
    annotations: ro,
    run: async (db, a) => {
      const [from, to] = await range(db, a, 90, 400);
      if (!METRICS[a.x] || !METRICS[a.y]) return { error: "Неизвестная метрика", metrics: METRICS };
      const lag = clampInt(a.lag, 0, 7, 0);
      const rows = await daysIn(db, from, addDays(to, lag));
      const byDate = Object.fromEntries(rows.map((d) => [d.date, d]));
      const pairs = [];
      for (const d of rows) {
        if (d.date > to) continue;
        const x = metric(d, a.x), yd = byDate[addDays(d.date, lag)], y = yd ? metric(yd, a.y) : null;
        if (x != null && y != null) pairs.push([x, y]);
      }
      const r = pearson(pairs.map((p) => p[0]), pairs.map((p) => p[1]));
      const sorted = [...pairs].sort((p, q) => p[0] - q[0]), k = Math.floor(sorted.length / 3);
      return {
        from, to, x: a.x, y: a.y, lag, n: pairs.length, pearson: round2(r),
        yWhenXLow: k ? round1(mean(sorted.slice(0, k).map((p) => p[1]))) : null,
        yWhenXHigh: k ? round1(mean(sorted.slice(-k).map((p) => p[1]))) : null,
        note: "Корреляция не доказывает причину; при n < 20 вывод ненадёжен.",
      };
    },
  },
  {
    name: "rezerv_day_detail",
    description: "Подробности одного дня (есть за последние ~90 дней, если отправлялась история): 5-минутные ряды пульса, шагов, резерва энергии, стресса и состояние (S сон, R отдых, L/M/H стресс, A активность), итоги резерва, сон с гипнограммой.",
    inputSchema: { type: "object", properties: { date: { type: "string", description: "YYYY-MM-DD, по умолчанию сегодня" } } },
    annotations: ro,
    run: async (db, a) => {
      const date = isDay(a.date) ? a.date : await todayISO(db);
      const r = await db.prepare("SELECT data FROM details WHERE date = ?").bind(date).first();
      return r ? JSON.parse(r.data) : { date, error: "Нет подробных данных за этот день" };
    },
  },
  {
    name: "rezerv_performance",
    description: "Показатели формы бегуна: VO2max (собственная оценка по пробежкам и Кардиофитнес Apple), прогнозы на 5 км, 10 км, полумарафон и марафон (по VDOT Дэниелса и по формуле Ригеля от лучшей пробежки), лучшая пробежка, аэробная эффективность (метров в минуту на удар) и дрейф пульса по пробежкам.",
    inputSchema: { type: "object", properties: {} },
    annotations: ro,
    run: async (db) => {
      const s = await snap(db, "status");
      return s?.performance || { error: "Нет данных. Откройте приложение Резерв и нажмите «Отправить сейчас»." };
    },
  },
  {
    name: "rezerv_data_coverage",
    description: "Какие данные есть в облаке: диапазоны дат по дням, тренировкам и подробным дням, время последней синхронизации с iPhone и часовой пояс.",
    inputSchema: { type: "object", properties: {} },
    annotations: ro,
    run: async (db) => coverage(db),
  },
  {
    name: "rezerv_notes",
    description: "Заметки тренера и спортсмена, сохранённые раньше: предпочтения, цели, договорённости и наблюдения. Читайте перед персональными советами.",
    inputSchema: { type: "object", properties: { kind: { type: "string", enum: ["preference", "decision", "observation", "goal"] }, limit: { type: "integer" } } },
    annotations: ro,
    run: async (db, a) => {
      let sql = "SELECT id, created, date, kind, text FROM notes", args = [];
      if (a.kind) { sql += " WHERE kind = ?"; args.push(a.kind); }
      sql += " ORDER BY id DESC LIMIT ?"; args.push(clampInt(a.limit, 1, 200, 50));
      return { notes: (await db.prepare(sql).bind(...args).all()).results };
    },
  },
  {
    name: "rezerv_note_save",
    description: "Сохранить заметку: предпочтение спортсмена, цель, договорённость о плане или наблюдение. Только когда спортсмен попросил запомнить или согласился с решением.",
    inputSchema: {
      type: "object",
      properties: { text: { type: "string" }, kind: { type: "string", enum: ["preference", "decision", "observation", "goal"] }, date: { type: "string", description: "YYYY-MM-DD, к какому дню относится" } },
      required: ["text"],
    },
    annotations: { readOnlyHint: false, destructiveHint: false, openWorldHint: false },
    run: async (db, a) => {
      const text = String(a.text || "").trim().slice(0, 4000);
      if (!text) return { error: "Пустая заметка" };
      const kind = ["preference", "decision", "observation", "goal"].includes(a.kind) ? a.kind : "observation";
      const r = await db.prepare("INSERT INTO notes (created, date, kind, text) VALUES (?, ?, ?, ?) RETURNING id")
        .bind(new Date().toISOString(), isDay(a.date) ? a.date : null, kind, text).first();
      return { saved: true, id: r?.id };
    },
  },
  {
    name: "rezerv_note_delete",
    description: "Удалить заметку по id.",
    inputSchema: { type: "object", properties: { id: { type: "integer" } }, required: ["id"] },
    annotations: { readOnlyHint: false, destructiveHint: true, openWorldHint: false },
    run: async (db, a) => {
      const r = await db.prepare("DELETE FROM notes WHERE id = ?").bind(clampInt(a.id, 0, 1e12, -1)).run();
      return { deleted: (r.meta?.changes ?? 0) > 0 };
    },
  },
];

const INSTRUCTIONS = "Данные одного человека из приложения Резерв: Apple Health с iPhone и Apple Watch, метрики посчитаны на телефоне " +
  "открытыми методами (TRIMP Банистера, hrTSS, CTL/ATL/TSB, ACWR, монотонность Фостера, зоны Сейлера, VDOT Дэниелса, Ригель). " +
  "«Резерв энергии» 0–100 — собственная приближённая модель приложения, не Garmin. Начинайте с rezerv_today; " +
  "проверяйте давность синхронизации (sync.hoursSinceSync) и говорите, если данные устарели. Перед персональными советами читайте rezerv_notes.";

async function rpc(msg, env) {
  if (!msg || typeof msg !== "object" || msg.jsonrpc !== "2.0" || typeof msg.method !== "string") {
    return rpcError(msg?.id ?? null, -32600, "Invalid Request");
  }
  const isNotification = msg.id === undefined || msg.id === null;
  const id = msg.id;
  try {
    switch (msg.method) {
      case "initialize": {
        const want = msg.params?.protocolVersion;
        return rpcResult(id, {
          protocolVersion: PROTOCOLS.includes(want) ? want : PROTOCOLS[0],
          capabilities: { tools: { listChanged: false } },
          serverInfo: SERVER,
          instructions: INSTRUCTIONS,
        });
      }
      case "ping":
        return isNotification ? null : rpcResult(id, {});
      case "tools/list":
        return rpcResult(id, { tools: TOOLS.map(({ run, ...t }) => t) });
      case "tools/call": {
        const tool = TOOLS.find((t) => t.name === msg.params?.name);
        if (!tool) return rpcError(id, -32602, "Unknown tool: " + msg.params?.name);
        try {
          const data = await tool.run(env.DB, msg.params?.arguments || {});
          return rpcResult(id, { content: [{ type: "text", text: JSON.stringify(data) }] });
        } catch (e) {
          return rpcResult(id, { content: [{ type: "text", text: "Ошибка: " + (e?.message || e) }], isError: true });
        }
      }
      case "resources/list": return rpcResult(id, { resources: [] });
      case "prompts/list": return rpcResult(id, { prompts: [] });
      default:
        if (isNotification) return null; // notifications/initialized и прочие
        return rpcError(id, -32601, "Method not found: " + msg.method);
    }
  } catch (e) {
    return isNotification ? null : rpcError(id, -32603, String(e?.message || e));
  }
}

const rpcResult = (id, result) => ({ jsonrpc: "2.0", id, result });
const rpcError = (id, code, message) => ({ jsonrpc: "2.0", id, error: { code, message } });

export const _test = { TOOLS, trendStats, pearson, addDays, localDate, authorized };
