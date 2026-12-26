'use strict';

const path = require('path');
const crypto = require('crypto');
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
app.set('trust proxy', 1);
app.disable('x-powered-by');
app.use(express.json({ limit: '128kb' }));

const IS_CLOUD_RUN = Boolean(process.env.K_SERVICE);

const ALLOWED_ORIGINS = new Set([
  'https://noahric.dev',
  'https://www.noahric.dev',
]);

function isAllowedOrigin(origin) {
  if (!origin) return false;
  if (ALLOWED_ORIGINS.has(origin)) return true;
  if (/^https:\/\/lucid-gravity-companion-[a-z0-9-]+\.us-east1\.run\.app$/.test(origin)) return true;
  if (/^https:\/\/[a-z0-9-]+\.cloud\.run$/.test(origin)) return true;
  if (!IS_CLOUD_RUN && /^https?:\/\/(localhost|127\.0\.0\.1)(:\d+)?$/.test(origin)) return true;
  return false;
}

app.use(
  cors({
    origin(origin, callback) {
      if (!origin) return callback(null, true);
      if (isAllowedOrigin(origin)) return callback(null, true);
      return callback(new Error('Origin not allowed'));
    },
    methods: ['GET', 'POST', 'OPTIONS'],
    allowedHeaders: ['Content-Type', 'Authorization', 'X-Lucid-Client'],
  })
);

// Lightweight in-memory sliding-window rate limiter per IP
const rateBuckets = new Map();
function createRateLimiter({ keyPrefix, windowMs, max }) {
  return (req, res, next) => {
    const ip = req.ip || req.socket.remoteAddress || 'unknown';
    const key = `${keyPrefix}:${ip}`;
    const now = Date.now();
    let entry = rateBuckets.get(key);
    if (!entry || now > entry.resetAt) {
      entry = { count: 0, resetAt: now + windowMs };
      rateBuckets.set(key, entry);
    }
    entry.count += 1;
    if (rateBuckets.size > 2000) {
      for (const [k, v] of rateBuckets.entries()) {
        if (now > v.resetAt) rateBuckets.delete(k);
      }
    }
    if (entry.count > max) {
      const retrySec = Math.max(1, Math.ceil((entry.resetAt - now) / 1000));
      res.set('Retry-After', String(retrySec));
      return res.status(429).json({ error: `Too many requests. Please retry in ${retrySec}s.` });
    }
    return next();
  };
}

// Require Origin header matching noahric.dev (or this Cloud Run service) on /api/login in production
function requireAppOrigin(req, res, next) {
  if (!IS_CLOUD_RUN) return next();
  const origin = req.get('origin') || '';
  if (!isAllowedOrigin(origin)) {
    return res.status(403).json({ error: 'Requests must originate from noahric.dev' });
  }
  return next();
}

// Allow browser origin OR native Scriptable iOS widget client (requires valid Lucid tokens & rate-limited)
function requireAppOriginOrWidget(req, res, next) {
  if (!IS_CLOUD_RUN) return next();
  const origin = req.get('origin') || '';
  if (isAllowedOrigin(origin)) return next();
  const client = req.get('x-lucid-client') || '';
  if (client === 'scriptable-gravity-widget') return next();
  return res.status(403).json({ error: 'Requests must originate from noahric.dev or the Gravity widget' });
}

// Optional account email hash allowlist (comma-separated SHA-256 hex of lowercased email)
const ALLOWED_EMAIL_HASHES = new Set(
  String(process.env.ALLOWED_EMAIL_SHA256 || '')
    .split(',')
    .map((s) => s.trim().toLowerCase())
    .filter(Boolean)
);

const loginLimiter = createRateLimiter({ keyPrefix: 'login', windowMs: 15 * 60 * 1000, max: 12 });
const apiLimiter = createRateLimiter({ keyPrefix: 'api', windowMs: 5 * 60 * 1000, max: 90 });

app.get('/api/health', (_req, res) => {
  res.json({ ok: true, service: 'lucid-gravity-companion', ts: Date.now() });
});

app.post('/api/login', requireAppOrigin, loginLimiter, async (req, res) => {
  try {
    const { username, password, region } = req.body || {};
    if (!username || !password) {
      return res.status(400).json({ error: 'Email and password are required.' });
    }
    const normalizedEmail = String(username).trim().toLowerCase();
    if (ALLOWED_EMAIL_HASHES.size > 0) {
      const hash = crypto.createHash('sha256').update(normalizedEmail).digest('hex');
      if (!ALLOWED_EMAIL_HASHES.has(hash)) {
        return res.status(403).json({ error: 'This gateway is restricted to authorized accounts.' });
      }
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

app.post('/api/token/refresh', requireAppOriginOrWidget, apiLimiter, async (req, res) => {
  try {
    const { refreshToken, region } = req.body || {};
    const session = await refreshSession({ refreshToken, region: region || 'us' });
    res.json({ session });
  } catch (err) {
    res.status(err.statusCode || 500).json({ error: err.message || 'Token refresh failed' });
  }
});

app.post('/api/refresh', requireAppOriginOrWidget, apiLimiter, async (req, res) => {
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

app.post('/api/command', requireAppOriginOrWidget, apiLimiter, async (req, res) => {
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

app.post('/api/extras', requireAppOrigin, apiLimiter, async (req, res) => {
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
