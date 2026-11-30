-- Хранилище «Резерв Облако» (Cloudflare D1), несколько пользователей. Повторный запуск безопасен.
-- user = SHA-256 ключа пользователя (сам ключ сервер не хранит). Все запросы фильтруются по user.
CREATE TABLE IF NOT EXISTS users (
  id TEXT PRIMARY KEY,
  created TEXT NOT NULL,
  last_seen TEXT
);
CREATE TABLE IF NOT EXISTS u_days (
  user TEXT NOT NULL, date TEXT NOT NULL, data TEXT NOT NULL, updated TEXT NOT NULL,
  PRIMARY KEY (user, date)
);
CREATE TABLE IF NOT EXISTS u_workouts (
  user TEXT NOT NULL, id TEXT NOT NULL, start TEXT NOT NULL, sport TEXT NOT NULL, data TEXT NOT NULL, updated TEXT NOT NULL,
  PRIMARY KEY (user, id)
);
CREATE INDEX IF NOT EXISTS u_workouts_start ON u_workouts(user, start);
CREATE TABLE IF NOT EXISTS u_streams (
  user TEXT NOT NULL, id TEXT NOT NULL, data TEXT NOT NULL, updated TEXT NOT NULL,
  PRIMARY KEY (user, id)
);
CREATE TABLE IF NOT EXISTS u_details (
  user TEXT NOT NULL, date TEXT NOT NULL, data TEXT NOT NULL, updated TEXT NOT NULL,
  PRIMARY KEY (user, date)
);
CREATE TABLE IF NOT EXISTS u_snapshot (
  user TEXT NOT NULL, key TEXT NOT NULL, data TEXT NOT NULL, updated TEXT NOT NULL,
  PRIMARY KEY (user, key)
);
CREATE TABLE IF NOT EXISTS u_notes (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  user TEXT NOT NULL, created TEXT NOT NULL, date TEXT, kind TEXT NOT NULL, text TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS u_notes_user ON u_notes(user, id);
-- Таблицы первой версии (один владелец) больше не используются
DROP TABLE IF EXISTS days;
DROP TABLE IF EXISTS workouts;
DROP TABLE IF EXISTS streams;
DROP TABLE IF EXISTS details;
DROP TABLE IF EXISTS snapshot;
DROP TABLE IF EXISTS notes;
