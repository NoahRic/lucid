'use strict';

const path = require('path');
const express = require('express');
const cors = require('cors');
const {
  lucidLogin,
  refreshSession,
  fetchVehicles,
  executeCommand,
  fetchExtras,
} = require('./lucidClient');

const app = express();
app.disable('x-powered-by');
app.use(express.json({ limit: '256kb' }));

const ALLOWED_ORIGINS = new Set([
  'https://noahric.dev',
  'https://www.noahric.dev',
  'https://noahric.github.io',
]);

app.use(
  cors({
    origin(origin, callback) {
      if (!origin) return callback(null, true);
      if (
        ALLOWED_ORIGINS.has(origin) ||
        /^https?:\/\/localhost(:\d+)?$/.test(origin) ||
        /^https?:\/\/127\.0\.0\.1(:\d+)?$/.test(origin) ||
        /^https:\/\/[a-z0-9-]+\.(a\.run\.app|cloud\.run)$/.test(origin)
      ) {
        return callback(null, true);
      }
      return callback(new Error('Origin not allowed'));
    },
    methods: ['GET', 'POST', 'OPTIONS'],
    allowedHeaders: ['Content-Type', 'Authorization'],
  })
);

app.get('/api/health', (_req, res) => {
  res.json({ ok: true, service: 'lucid-gravity-companion', ts: Date.now() });
});

app.post('/api/login', async (req, res) => {
  try {
    const { username, password, region } = req.body || {};
    if (!username || !password) {
      return res.status(400).json({ error: 'Email and password are required.' });
    }
    const result = await lucidLogin({
      username: String(username).trim(),
      password: String(password),
      region: region || 'us',
    });
    res.json(result);
  } catch (err) {
    res.status(err.statusCode || 500).json({ error: err.message || 'Authentication failed' });
  }
});

app.post('/api/token/refresh', async (req, res) => {
  try {
    const { refreshToken, region } = req.body || {};
    const session = await refreshSession({ refreshToken, region: region || 'us' });
    res.json({ session });
  } catch (err) {
    res.status(err.statusCode || 500).json({ error: err.message || 'Token refresh failed' });
  }
});

app.post('/api/refresh', async (req, res) => {
  try {
    const { idToken, refreshToken, expiryTimeSec, region } = req.body || {};
    const result = await fetchVehicles({
      idToken,
      refreshToken,
      expiryTimeSec,
      region: region || 'us',
    });
    res.json(result);
  } catch (err) {
    res.status(err.statusCode || 500).json({ error: err.message || 'Failed to fetch vehicle state' });
  }
});

app.post('/api/command', async (req, res) => {
  try {
    const { idToken, refreshToken, expiryTimeSec, region, vehicleId, command, params, autoWake } =
      req.body || {};
    const result = await executeCommand({
      idToken,
      refreshToken,
      expiryTimeSec,
      region: region || 'us',
      vehicleId,
      command,
      params,
      autoWake: Boolean(autoWake),
    });
    res.json({ ok: true, session: result.session });
  } catch (err) {
    res.status(err.statusCode || 500).json({ error: err.message || 'Command failed' });
  }
});

app.post('/api/extras', async (req, res) => {
  try {
    const { idToken, refreshToken, expiryTimeSec, region, vehicleId, vin, emaId, model, softwareVersion } =
      req.body || {};
    const result = await fetchExtras({
      idToken,
      refreshToken,
      expiryTimeSec,
      region: region || 'us',
      vehicleId,
      vin,
      emaId,
      model,
      softwareVersion,
    });
    res.json({ ...result.data, session: result.session });
  } catch (err) {
    res.status(err.statusCode || 500).json({ error: err.message || 'Failed to load extended data' });
  }
});

app.use(express.static(path.join(__dirname, 'public'), { extensions: ['html'] }));

app.use((err, _req, res, _next) => {
  res.status(403).json({ error: err.message || 'Request rejected' });
});

const PORT = Number(process.env.PORT) || 8080;
const HOST = process.env.K_SERVICE ? '0.0.0.0' : '127.0.0.1';

app.listen(PORT, HOST, () => {
  console.log(`Lucid Gravity Companion listening on http://localhost:${PORT}`);
});
