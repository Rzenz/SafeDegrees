const express = require('express');
const path = require('path');
const { Pool } = require('pg');

const app = express();
const PORT = process.env.PORT || 3000;
const INGEST_KEY = process.env.DEVICE_INGEST_KEY || '';
const DB_URL = process.env.SUPABASE_DATABASE_URL || process.env.DATABASE_URL || '';
const OFFLINE_MS = 35000;
const MAX_EVENTS = 100;

const pool = DB_URL ? new Pool({ connectionString: DB_URL, ssl: { rejectUnauthorized: false } }) : null;

async function initDb() {
  if (!pool) return;
  await pool.query(`
    CREATE TABLE IF NOT EXISTS safedegrees_events (
      id SERIAL PRIMARY KEY,
      status TEXT NOT NULL,
      temp DOUBLE PRECISION NOT NULL,
      created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
    );
    CREATE TABLE IF NOT EXISTS safedegrees_state (
      id INTEGER PRIMARY KEY,
      temperature DOUBLE PRECISION,
      sensor BOOLEAN NOT NULL DEFAULT FALSE,
      status TEXT NOT NULL DEFAULT 'NORMAL',
      hot DOUBLE PRECISION NOT NULL DEFAULT 35.0,
      cold DOUBLE PRECISION NOT NULL DEFAULT 20.0,
      speaker BOOLEAN NOT NULL DEFAULT FALSE,
      speaker_name TEXT NOT NULL DEFAULT '',
      boot BIGINT NOT NULL DEFAULT 0,
      updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
    );
  `);
  const r = await pool.query('SELECT * FROM safedegrees_state WHERE id = 1');
  if (r.rows[0]) {
    const row = r.rows[0];
    latest = {
      temperature: row.temperature,
      sensor: row.sensor,
      status: row.status,
      hot: row.hot,
      cold: row.cold,
      speaker: row.speaker,
      speakerName: row.speaker_name,
      boot: Number(row.boot) || 0,
      events: eventSeq,
      updatedAt: new Date(row.updated_at).getTime(),
    };
  }
  const ev = await pool.query('SELECT id, status, temp, EXTRACT(EPOCH FROM created_at)*1000 AS ms FROM safedegrees_events ORDER BY id DESC LIMIT 100');
  eventLog = ev.rows.reverse().map((x) => ({ id: x.id, status: x.status, temp: x.temp, time: Number(x.ms) }));
  eventSeq = eventLog.length ? eventLog[eventLog.length - 1].id : 0;
  latest.events = eventSeq;
}

app.use(express.json({ limit: '32kb' }));
app.use((req, res, next) => {
  res.setHeader('Access-Control-Allow-Origin', '*');
  res.setHeader('Access-Control-Allow-Headers', 'Content-Type, x-device-key');
  next();
});
app.use(express.static(path.join(__dirname, 'public')));

let latest = {
  temperature: null,
  sensor: false,
  status: 'NORMAL',
  hot: 35.0,
  cold: 20.0,
  speaker: false,
  speakerName: '',
  boot: 0,
  events: 0,
  updatedAt: 0,
};
let eventLog = [];
let eventSeq = 0;
let lastStatus = null;
let pendingSet = null; // { hot?, cold? } queued from web/app for ESP32 to apply
let demoLed = '';      // '', 'HOT', 'COLD', or 'NORMAL' when web Demo mode is active
let silencedStatus = ''; // 'HOT' or 'COLD' when user pressed Silence on live alarm
let lastDbStateAt = 0;

function persistState(snap) {
  if (!pool) return;
  pool.query(
    `INSERT INTO safedegrees_state(id, temperature, sensor, status, hot, cold, speaker, speaker_name, boot, updated_at)
     VALUES(1,$1,$2,$3,$4,$5,$6,$7,$8,NOW())
     ON CONFLICT (id) DO UPDATE SET
       temperature=EXCLUDED.temperature, sensor=EXCLUDED.sensor, status=EXCLUDED.status,
       hot=EXCLUDED.hot, cold=EXCLUDED.cold, speaker=EXCLUDED.speaker,
       speaker_name=EXCLUDED.speaker_name, boot=EXCLUDED.boot, updated_at=NOW()`,
    [snap.temperature, snap.sensor, snap.status, snap.hot, snap.cold, snap.speaker, snap.speakerName, snap.boot]
  ).catch((err) => console.error('DB state error:', err.message));
}

app.get('/health', (_req, res) => res.json({ ok: true }));

app.post('/api/ingest', (req, res) => {
  if (INGEST_KEY && req.header('x-device-key') !== INGEST_KEY) {
    return res.status(401).json({ error: 'unauthorized' });
  }
  const b = req.body || {};
  const now = Date.now();
  const status = ['HOT', 'COLD', 'NORMAL'].includes(b.status) ? b.status : 'NORMAL';
  const temp = typeof b.temperature === 'number' ? b.temperature : null;
  const statusChanged = lastStatus !== null && status !== lastStatus;

  if (statusChanged && temp !== null) {
    eventSeq++;
    const ev = { id: eventSeq, status, temp, time: now };
    eventLog.push(ev);
    if (eventLog.length > MAX_EVENTS) eventLog.shift();
    if (pool) {
      pool.query('INSERT INTO safedegrees_events(status, temp) VALUES($1, $2) RETURNING id', [status, temp])
        .then((ins) => { if (ins.rows[0]) { ev.id = ins.rows[0].id; eventSeq = Math.max(eventSeq, ev.id); latest.events = eventSeq; } })
        .catch((err) => console.error('DB event error:', err.message));
    }
  }
  lastStatus = status;
  if (silencedStatus && status !== silencedStatus) silencedStatus = '';

  latest = {
    temperature: temp,
    sensor: Boolean(b.sensor),
    status,
    hot: typeof b.hot === 'number' ? b.hot : latest.hot,
    cold: typeof b.cold === 'number' ? b.cold : latest.cold,
    speaker: Boolean(b.speaker),
    speakerName: typeof b.speakerName === 'string' ? b.speakerName : '',
    boot: Number(b.boot) || 0,
    events: eventSeq,
    updatedAt: now,
  };

  const led = demoLed || (silencedStatus && status === silencedStatus ? 'NORMAL' : '');
  const reply = { ok: true, led };
  if (pendingSet) {
    reply.set = pendingSet;
    pendingSet = null;
  }
  res.json(reply);

  if (statusChanged || now - lastDbStateAt >= 5000) {
    lastDbStateAt = now;
    persistState(latest);
  }
});

app.get('/api/demo', (req, res) => {
  const s = String(req.query.status || '').toUpperCase();
  demoLed = ['HOT', 'COLD', 'NORMAL'].includes(s) ? s : '';
  res.json({ ok: true, led: demoLed });
});

app.get('/api/silence', (req, res) => {
  const s = String(req.query.status || '').toUpperCase();
  silencedStatus = ['HOT', 'COLD'].includes(s) ? s : '';
  res.json({ ok: true, silencedStatus });
});

// Matches ESP32 /data endpoint so both the website and Flutter app work seamlessly
app.get('/data', (_req, res) => {
  const online = latest.updatedAt > 0 && Date.now() - latest.updatedAt < OFFLINE_MS;
  res.json({ ...latest, online });
});

// Matches ESP32 /events?since=N endpoint
app.get('/events', (req, res) => {
  const since = Number(req.query.since) || 0;
  const now = Date.now();
  const list = eventLog
    .filter((e) => e.id > since)
    .map((e) => ({ id: e.id, status: e.status, temp: e.temp, ago: now - e.time }));
  res.json({ boot: latest.boot || 1, events: list });
});

// Matches ESP32 /set?hot=36&cold=18
app.get('/set', (req, res) => {
  const hot = req.query.hot !== undefined ? Number(req.query.hot) : latest.hot;
  let cold = req.query.cold !== undefined ? Number(req.query.cold) : latest.cold;
  if (!Number.isFinite(hot) || !Number.isFinite(cold)) {
    return res.status(400).json({ error: 'invalid thresholds' });
  }
  if (cold >= hot) cold = hot - 1;
  latest.hot = hot;
  latest.cold = cold;
  pendingSet = { hot, cold };
  const online = latest.updatedAt > 0 && Date.now() - latest.updatedAt < OFFLINE_MS;
  res.json({ ...latest, online });
});

initDb()
  .then(() => app.listen(PORT, () => console.log(`SafeDegrees Cloud listening on :${PORT} (db:${pool ? 'supabase' : 'memory'})`)))
  .catch((err) => { console.error('DB init failed:', err); process.exit(1); });
