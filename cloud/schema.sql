-- Хранилище «Резерв Облако» (Cloudflare D1). Повторный запуск безопасен.
CREATE TABLE IF NOT EXISTS days (
  date TEXT PRIMARY KEY,          -- YYYY-MM-DD, местная дата пользователя
  data TEXT NOT NULL,             -- JSON: пульс покоя, HRV, сон, нагрузка, CTL/ATL/TSB, резерв…
  updated TEXT NOT NULL
);
CREATE TABLE IF NOT EXISTS workouts (
  id TEXT PRIMARY KEY,            -- UUID тренировки из Здоровья
  start TEXT NOT NULL,            -- ISO 8601
  sport TEXT NOT NULL,            -- run, ride, walk, swim, strength, team, other
  data TEXT NOT NULL,
  updated TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS workouts_start ON workouts(start);
CREATE TABLE IF NOT EXISTS streams (
  id TEXT PRIMARY KEY,            -- = workouts.id; поминутные ряды
  data TEXT NOT NULL,
  updated TEXT NOT NULL
);
CREATE TABLE IF NOT EXISTS details (
  date TEXT PRIMARY KEY,          -- 5-минутный ряд дня и гипнограмма
  data TEXT NOT NULL,
  updated TEXT NOT NULL
);
CREATE TABLE IF NOT EXISTS snapshot (
  key TEXT PRIMARY KEY,           -- status, profile
  data TEXT NOT NULL,
  updated TEXT NOT NULL
);
CREATE TABLE IF NOT EXISTS notes (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  created TEXT NOT NULL,
  date TEXT,                      -- к какому дню относится (необязательно)
  kind TEXT NOT NULL,             -- preference, decision, observation, goal
  text TEXT NOT NULL
);
