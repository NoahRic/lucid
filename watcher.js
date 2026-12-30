#!/usr/bin/env node
'use strict';

/**
 * Lucid Gravity Passive Watcher Daemon
 *
 * Polls Lucid's cloud telemetry passively (NEVER calls WakeupVehicle -> 0% vampire drain)
 * on an adaptive cadence:
 *   - DC fast charging:      every 30s
 *   - Cabin preconditioning: every 45s
 *   - AC charging:           every 120s (2 min)
 *   - Idle / parked:         every 300s (5 min)
 *
 * Dispatches instant APNs pushes + real-time ActivityKit Live Activity updates via
 * local `home-apns` (http://127.0.0.1:8790):
 *   1. DC Fast Charge 5% shy of limit (e.g. 75% on 80% limit)
 *   2. Charging Complete (AC & DC)
 *   3. Live Activity updates & graceful auto-dismissal (15 min Lock Screen summary on charge complete)
 *
 * Usage:
 *   node watcher.js login      # One-time interactive Lucid sign-in (saves session 0600 in data/)
 *   node watcher.js            # Run adaptive watcher loop
 */

const fs = require('node:fs');
const http = require('node:http');
const path = require('node:path');
const readline = require('node:readline');
const { lucidLogin, fetchVehicles } = require('./lucidClient');
const { readHistoryFile, computeTrends } = require('./trends');

const ROOT_DIR = __dirname;
const PUBLIC_DIR = path.join(ROOT_DIR, 'public');
const DATA_DIR = process.env.LUCID_WATCHER_DATA_DIR || path.join(ROOT_DIR, 'data');
const SESSION_PATH = path.join(DATA_DIR, 'watcher-session.json');
const STATE_PATH = path.join(DATA_DIR, 'watcher-state.json');
const HISTORY_PATH = path.join(DATA_DIR, 'history.ndjson');
const HISTORY_HTTP_PORT = Number(process.env.LUCID_WATCHER_PORT || 8795);
const HISTORY_MAX_LINES = 50000;
const HISTORY_TRIM_THRESHOLD = 52000;

const APNS_BASE_URL = (process.env.HOME_APNS_URL || 'http://127.0.0.1:8790').replace(/\/$/, '');
const BUNDLE_ID = process.env.LUCID_BUNDLE_ID || 'dev.noahric.lucidgravity';

const APPLE_REF_EPOCH_SEC = 978307200; // Jan 1, 2001 UTC (Swift JSONDecoder default Date)
const KM_TO_MI = 0.6213711922;
const DEFAULT_TARGET_C = ((72 - 32) * 5) / 9;

function ensureDataDir() {
  fs.mkdirSync(DATA_DIR, { recursive: true, mode: 0o700 });
}

function atomicWriteJson(filePath, value) {
  ensureDataDir();
  const tmp = `${filePath}.${process.pid}.${Date.now()}.tmp`;
  fs.writeFileSync(tmp, JSON.stringify(value, null, 2) + '\n', { mode: 0o600 });
  fs.renameSync(tmp, filePath);
}

function readJson(filePath, fallback = null) {
  try {
    if (!fs.existsSync(filePath)) return fallback;
    return JSON.parse(fs.readFileSync(filePath, 'utf8'));
  } catch {
    return fallback;
  }
}

// MARK: - Telemetry Rules (1:1 Parity with VehicleTelemetryRules.swift)

function flooredSoC(v) {
  const pct = Number(v?.battery?.chargePercent);
  if (!Number.isFinite(pct)) return null;
  return Math.max(0, Math.min(100, Math.floor(pct)));
}

function isChargingState(raw) {
  const s = String(raw || '').trim().toUpperCase();
  return s === '8' || s === 'CHARGING' || s === 'CHARGE_STATE_CHARGING';
}

function isChargeCompleteState(raw) {
  const s = String(raw || '').trim().toUpperCase();
  return s === '9' || s === 'CHARGING_END_OK' || s === 'CHARGE_STATE_CHARGING_END_OK';
}

function isCharging(v) {
  if (!isChargingState(v?.charging?.state)) return false;
  const soc = flooredSoC(v);
  const limit = Number(v?.charging?.limitPercent);
  const kw = Number(v?.charging?.rateKw || 0);
  const mins = Number(v?.charging?.minutesRemaining || 0);
  if (soc !== null && Number.isFinite(limit) && limit >= 50 && soc >= limit && kw < 0.2 && mins <= 0) {
    return false;
  }
  return true;
}

function isChargeComplete(v) {
  if (isChargeCompleteState(v?.charging?.state)) return true;
  if (isChargingState(v?.charging?.state)) {
    const soc = flooredSoC(v);
    const limit = Number(v?.charging?.limitPercent);
    const kw = Number(v?.charging?.rateKw || 0);
    const mins = Number(v?.charging?.minutesRemaining || 0);
    if (soc !== null && Number.isFinite(limit) && limit >= 50 && soc >= limit && kw < 0.2 && mins <= 0) {
      return true;
    }
  }
  return false;
}

function isDCFastCharging(v) {
  if (!isCharging(v)) return false;
  const e = String(v?.charging?.energyType || '').trim().toUpperCase();
  if (e === '2' || e === 'DC' || e === 'ENERGY_TYPE_DC') return true;
  return Number(v?.charging?.rateKw || 0) >= 25.0;
}

function isDriving(v) {
  const pwr = String(v?.system?.powerState || '').toUpperCase();
  if (pwr.includes('DRIVE') || pwr === '4') return true;
  const gear = String(v?.system?.gearPosition || '').toUpperCase();
  if (gear.includes('DRIVE') || gear.includes('REVERSE') || gear.includes('NEUTRAL') || ['2', '3', '4'].includes(gear)) {
    return true;
  }
  return Number(v?.chassis?.speed || 0) > 0.5;
}

function isRemoteClimateActive(v) {
  if (isDriving(v)) return false;
  const pwr = String(v?.hvac?.power || '').toUpperCase();
  if (['3', '5', '6', '7'].includes(pwr) || pwr.includes('PRECONDITION') || pwr.includes('KEEP') || pwr.includes('RESIDUAL') || pwr.includes('HEATSTROKE')) {
    return true;
  }
  const precon = String(v?.hvac?.preconditionStatus || '').toUpperCase();
  if (precon.includes('STILL_ACTIVE') || precon === '1') return true;
  const keep = String(v?.hvac?.keepClimateStatus || '').toUpperCase();
  if (keep.includes('ENABLED') || keep.includes('PET_MODE_ON') || keep === '2' || keep === '4') return true;
  const defrost = String(v?.hvac?.defrost || '').toUpperCase();
  if (defrost === '1' || defrost.endsWith('_ON')) return true;
  const maxAc = String(v?.hvac?.maxAcStatus || '').toUpperCase();
  if (maxAc === '2' || maxAc.endsWith('_ON')) return true;
  return false;
}

function cToF(c) {
  return (c * 9) / 5 + 32;
}

function formatMinutes(mins) {
  const m = Math.max(0, Math.round(mins));
  const h = Math.floor(m / 60);
  const rem = m % 60;
  if (h > 0 && rem > 0) return `${h}h ${rem}m`;
  if (h > 0) return `${h}h`;
  return `${rem}m`;
}

function climateDirection(v, targetC) {
  const inC = v?.cabin?.interiorTemp?.c;
  if (typeof inC !== 'number' || !Number.isFinite(inC)) return 'on';
  const extC = v?.cabin?.exteriorTempGlitch ? null : v?.cabin?.exteriorTemp?.c;
  const inF = cToF(inC);
  const targetF = cToF(targetC);
  const extF = typeof extC === 'number' && Number.isFinite(extC) ? cToF(extC) : null;
  const coolDeadband = extF !== null && extF < targetF - 2.0 ? 4.5 : 2.0;
  const heatDeadband = extF !== null && extF > targetF + 2.0 ? 4.5 : 2.0;
  if (inF < targetF - heatDeadband - 0.5) return 'heating';
  if (inF > targetF + coolDeadband + 0.5) return 'cooling';
  return 'on';
}

function buildLiveActivityContentState(v, forcedMode = null) {
  const nowSec = Date.now() / 1000;
  const charging = isCharging(v);
  const climate = isRemoteClimateActive(v);
  let mode = forcedMode;
  if (!mode) {
    if (isDriving(v)) return null;
    if (charging && climate) mode = 'chargingAndPreconditioning';
    else if (charging) mode = 'charging';
    else if (climate) mode = 'preconditioning';
    else return null;
  }

  const soc = flooredSoC(v) ?? 0;
  const primaryKm = v?.range?.estimatedRangeKm ?? v?.range?.epaRangeKm ?? null;
  const rangeVal = primaryKm !== null ? String(Math.round(primaryKm * KM_TO_MI)) : '--';
  const rawLimit = Number(v?.charging?.limitPercent);
  const visibleLimit = Number.isFinite(rawLimit) && rawLimit >= 50 && rawLimit < 100 ? Math.round(rawLimit) : null;

  const isCold = Boolean(v?.battery?.coldBattery);
  const unavailKm = Number(v?.range?.unavailableRangeKm || 0);
  const epaKm = Number(v?.range?.epaRangeKm || 0);
  const coldUnavailablePercent =
    isCold && unavailKm >= 1.0 && soc > 0 && epaKm > 0
      ? Math.min(soc, (unavailKm / (epaKm + unavailKm)) * soc)
      : 0;

  const rateKw = mode === 'chargeComplete' ? 0 : Number(v?.charging?.rateKw || 0);
  const rateMph = Number(v?.charging?.rateMph || 0);
  const speedLabel = mode === 'chargeComplete' ? 'Complete' : `${Math.round(rateMph)} mi/h`;

  const minsRemRaw = Number(v?.charging?.minutesRemaining);
  const minsRem = mode !== 'chargeComplete' && Number.isFinite(minsRemRaw) && minsRemRaw > 0 ? Math.round(minsRemRaw) : null;
  const estimatedFinishDate = minsRem ? nowSec + minsRem * 60 - APPLE_REF_EPOCH_SEC : null;

  const sessionKwh = Number(v?.charging?.sessionKwh || 0);
  const sessionMi = Number(v?.charging?.sessionMi || 0);
  const sessionAddedLabel = sessionKwh > 0 ? `+${sessionKwh.toFixed(1)} kWh (${Math.round(sessionMi)} mi)` : null;

  const rawSetC = Number(v?.hvac?.frontLeftSetTemperature);
  const targetC = Number.isFinite(rawSetC) && rawSetC >= 15 && rawSetC <= 30 ? rawSetC : DEFAULT_TARGET_C;
  const dir = climateDirection(v, targetC);

  const inTempF = typeof v?.cabin?.interiorTemp?.c === 'number' ? `${Math.round(cToF(v.cabin.interiorTemp.c))}°F` : '--';
  const outTempF =
    !v?.cabin?.exteriorTempGlitch && typeof v?.cabin?.exteriorTemp?.c === 'number'
      ? `${Math.round(cToF(v.cabin.exteriorTemp.c))}°F`
      : '--';
  const targetTempF = `${Math.round(cToF(targetC))}°F`;

  const state = {
    mode,
    socPercent: soc,
    estimatedRangeValue: rangeVal,
    distanceUnit: 'mi',
    isColdBattery: isCold,
    coldUnavailablePercent,
    chargeRateKw: rateKw,
    chargeRateSpeedLabel: speedLabel,
    climateDirection: dir,
    interiorTempLabel: inTempF,
    exteriorTempLabel: outTempF,
    targetTempLabel: targetTempF,
    updatedAt: nowSec - APPLE_REF_EPOCH_SEC,
  };

  if (mode === 'chargeComplete' && Number.isFinite(rawLimit) && rawLimit >= 50) {
    state.chargeLimitPercent = Math.round(rawLimit);
  } else if (visibleLimit !== null) {
    state.chargeLimitPercent = visibleLimit;
  }
  if (minsRem !== null) state.minutesRemaining = minsRem;
  if (estimatedFinishDate !== null) state.estimatedFinishDate = estimatedFinishDate;
  if (sessionAddedLabel) state.sessionAddedLabel = sessionAddedLabel;

  return state;
}

// MARK: - home-apns Client

async function postApns(endpoint, payload) {
  try {
    const resp = await fetch(`${APNS_BASE_URL}${endpoint}`, {
      method: 'POST',
      headers: { 'content-type': 'application/json' },
      body: JSON.stringify(payload),
      signal: AbortSignal.timeout(10000),
    });
    const json = await resp.json().catch(() => ({}));
    return { status: resp.status, ...json };
  } catch (err) {
    console.warn(`[lucid-watcher] home-apns ${endpoint} failed:`, err.message);
    return { ok: false, error: err.message };
  }
}

async function sendPushAlert({ title, body, collapseId, interruptionLevel = 'active', data = {} }) {
  console.log(`[lucid-watcher] APNs Alert -> ${title}: ${body}`);
  return postApns('/v1/push', {
    bundleId: BUNDLE_ID,
    title,
    body,
    collapseId,
    interruptionLevel,
    data,
  });
}

async function sendLiveActivityUpdate(vehicleId, contentState, event = 'update', dismissalDateSec = null) {
  const nowSec = Math.floor(Date.now() / 1000);
  return postApns('/v1/live-activity', {
    bundleId: BUNDLE_ID,
    vehicleId,
    event,
    contentState,
    staleDateSec: event === 'update' ? nowSec + 15 * 60 : undefined,
    dismissalDateSec: event === 'end' ? dismissalDateSec : undefined,
  });
}

// MARK: - Evaluation Loop

async function evaluateVehicle(v, tracker) {
  const vid = v.vehicleId;
  const name = v?.config?.nickname || 'Lucid Gravity';
  const soc = flooredSoC(v);
  const limit = Number(v?.charging?.limitPercent);
  const hasLimit = Number.isFinite(limit) && limit >= 50;
  const charging = isCharging(v);
  const complete = isChargeComplete(v);
  const dc = isDCFastCharging(v);
  const climate = isRemoteClimateActive(v);
  const driving = isDriving(v);

  const prev = tracker[vid] || {
    wasCharging: false,
    wasDC: false,
    wasActiveLiveActivity: false,
    wasChargingLiveActivity: false,
    sessionStartedAt: null,
    notifiedNearLimitKey: null,
    notifiedCompleteKey: null,
  };

  const nowMs = Date.now();
  const limitKey = hasLimit ? Math.round(limit) : prev.lastLimit || 100;

  if (charging) {
    if (!prev.wasCharging) {
      prev.wasCharging = true;
      prev.wasDC = dc;
      prev.sessionStartedAt = nowMs;
    } else {
      prev.wasDC = prev.wasDC || dc;
    }
    if (hasLimit) prev.lastLimit = Math.round(limit);

    const sessionKey = `${vid}-${Math.floor((prev.sessionStartedAt || nowMs) / 1000)}-${limitKey}`;

    // 1. Fast charging (DC): 5% shy of charge limit
    if (dc && hasLimit && soc !== null) {
      const threshold = Math.max(0, Math.round(limit) - 5);
      if (soc >= threshold && soc < Math.round(limit) && prev.notifiedNearLimitKey !== sessionKey) {
        const mins = Number(v?.charging?.minutesRemaining || 0);
        const remText = mins > 0 ? ` · ~${formatMinutes(mins)} left` : '';
        await sendPushAlert({
          title: 'Fast Charge Almost Done',
          body: `${name} is at ${soc}% (5% shy of your ${Math.round(limit)}% limit)${remText}`,
          collapseId: `lucid.dc_near.${vid}`,
          interruptionLevel: 'time-sensitive',
          data: { deepLink: 'lucidgravity://charging' },
        });
        prev.notifiedNearLimitKey = sessionKey;
      }
    }
  } else if (complete) {
    const sessionKey = `${vid}-${Math.floor((prev.sessionStartedAt || nowMs) / 1000)}-${limitKey}`;
    // 2. Charging Complete (AC & DC)
    if (prev.wasCharging && prev.notifiedCompleteKey !== sessionKey) {
      const primaryKm = v?.range?.estimatedRangeKm ?? v?.range?.epaRangeKm ?? null;
      const rangeStr = primaryKm !== null ? `${Math.round(primaryKm * KM_TO_MI)} mi` : '';
      const body =
        hasLimit && soc !== null
          ? `${name} reached your ${Math.round(limit)}% charge limit (${soc}%${rangeStr ? ` · ${rangeStr}` : ''}).`
          : `${name} finished charging${soc !== null ? ` at ${soc}%` : ''}.`;
      await sendPushAlert({
        title: 'Charging Complete',
        body,
        collapseId: `lucid.complete.${vid}`,
        data: { deepLink: 'lucidgravity://charging' },
      });
      prev.notifiedCompleteKey = sessionKey;
    }
    prev.wasCharging = false;
    prev.wasDC = false;
  } else {
    prev.wasCharging = false;
    prev.wasDC = false;
    prev.sessionStartedAt = null;
  }

  // 3. Push real-time Live Activity updates / end when done
  const activeState = buildLiveActivityContentState(v);
  if (activeState) {
    await sendLiveActivityUpdate(vid, activeState, 'update');
    prev.wasActiveLiveActivity = true;
    prev.wasChargingLiveActivity = charging;
  } else if (prev.wasActiveLiveActivity || complete) {
    const nowSec = Math.floor(Date.now() / 1000);
    if (complete && !driving && prev.wasChargingLiveActivity) {
      const doneState = buildLiveActivityContentState(v, 'chargeComplete');
      await sendLiveActivityUpdate(vid, doneState, 'end', nowSec + 15 * 60);
    } else if (prev.wasActiveLiveActivity) {
      const finalState = buildLiveActivityContentState(v, 'chargeComplete');
      await sendLiveActivityUpdate(vid, finalState, 'end', nowSec);
    }
    prev.wasActiveLiveActivity = false;
    prev.wasChargingLiveActivity = false;
  }

  tracker[vid] = prev;

  // Return recommended next poll interval in ms
  if (dc) return 30_000;
  if (climate) return 45_000;
  if (driving) return 60_000;
  if (charging) return 120_000;
  return 300_000;
}

function buildHistorySample(v, now = new Date()) {
  const inC = typeof v?.cabin?.interiorTemp?.c === 'number' ? v.cabin.interiorTemp.c : null;
  const extC =
    !v?.cabin?.exteriorTempGlitch && typeof v?.cabin?.exteriorTemp?.c === 'number'
      ? v.cabin.exteriorTemp.c
      : null;
  const minCellC = typeof v?.battery?.minCellTemp?.c === 'number' ? v.battery.minCellTemp.c : null;
  const maxCellC = typeof v?.battery?.maxCellTemp?.c === 'number' ? v.battery.maxCellTemp.c : null;
  const rawSetC = v?.hvac?.setTemp?.c ?? v?.hvac?.frontLeftSetTemperature;
  const setC =
    typeof rawSetC === 'number' && Number.isFinite(rawSetC)
      ? Number(rawSetC.toFixed(2))
      : null;
  const primaryKm = v?.range?.estimatedRangeKm ?? v?.range?.epaRangeKm ?? null;
  return {
    ts: now.toISOString(),
    carUpdatedMs: v?.system?.lastUpdatedMs ?? null,
    vehicle: v?.config?.nickname || 'Lucid Gravity',
    soc: flooredSoC(v),
    socRaw: typeof v?.battery?.chargePercent === 'number' ? Number(v.battery.chargePercent.toFixed(2)) : null,
    kwhr: typeof v?.battery?.kwhr === 'number' ? Number(v.battery.kwhr.toFixed(2)) : null,
    rangeMi: primaryKm !== null ? Math.round(primaryKm * KM_TO_MI) : null,
    epaMi: typeof v?.range?.epaRangeKm === 'number' ? Math.round(v.range.epaRangeKm * KM_TO_MI) : null,
    unavailableRangeMi: typeof v?.range?.unavailableRangeMi === 'number' ? Number(v.range.unavailableRangeMi.toFixed(1)) : null,
    odometerMi: typeof v?.chassis?.odometerMi === 'number' ? Number(v.chassis.odometerMi.toFixed(1)) : null,
    speed: typeof v?.chassis?.speed === 'number' ? Number(v.chassis.speed.toFixed(1)) : null,
    minCellTempC: minCellC,
    maxCellTempC: maxCellC,
    coldBattery: typeof v?.battery?.coldBattery === 'boolean' ? v.battery.coldBattery : null,
    batPreconStatus: v?.battery?.preconditioningStatus || null,
    chargeState: v?.charging?.state || null,
    energyType: v?.charging?.energyType || null,
    rateKw: typeof v?.charging?.rateKw === 'number' ? Number(v.charging.rateKw.toFixed(2)) : null,
    limitPercent: typeof v?.charging?.limitPercent === 'number' ? Math.round(v.charging.limitPercent) : null,
    minutesRemaining: typeof v?.charging?.minutesRemaining === 'number' ? Math.round(v.charging.minutesRemaining) : null,
    sessionKwh: typeof v?.charging?.sessionKwh === 'number' ? Number(v.charging.sessionKwh.toFixed(2)) : null,
    inTempC: inC,
    inTempF: inC !== null ? Number(cToF(inC).toFixed(1)) : null,
    extTempC: extC,
    extTempF: extC !== null ? Number(cToF(extC).toFixed(1)) : null,
    setTempC: setC,
    setTempF: setC !== null ? Number(cToF(setC).toFixed(1)) : null,
    hvacPower: v?.hvac?.power || null,
    preconStatus: v?.hvac?.preconditionStatus || null,
    keepStatus: v?.hvac?.keepClimateStatus || null,
    keepCondition: v?.hvac?.keepClimateCondition || null,
    defrost: v?.hvac?.defrost || null,
    maxAc: v?.hvac?.maxAcStatus || null,
    syncSet: v?.hvac?.syncSet || null,
    hvacLimited: v?.hvac?.hvacLimited || null,
    rearWindowHeating: v?.hvac?.rearWindowHeating || null,
    steeringHeater: v?.hvac?.steeringHeater || null,
    powerState: v?.system?.powerState || null,
    gear: v?.system?.gearPosition || null,
    driveMode: v?.system?.driveMode || null,
    doorLocks: v?.body?.doorLocks || null,
  };
}

let historyWritesSinceTrim = 0;

function appendHistorySample(v, historyPath = HISTORY_PATH) {
  try {
    ensureDataDir();
    const sample = buildHistorySample(v);
    fs.appendFileSync(historyPath, JSON.stringify(sample) + '\n', { mode: 0o600 });
    historyWritesSinceTrim += 1;
    if (historyWritesSinceTrim >= 200) {
      historyWritesSinceTrim = 0;
      const lines = fs.readFileSync(historyPath, 'utf8').split('\n').filter(Boolean);
      if (lines.length >= HISTORY_TRIM_THRESHOLD) {
        const trimmed = lines.slice(-HISTORY_MAX_LINES).join('\n') + '\n';
        const tmp = `${historyPath}.${process.pid}.tmp`;
        fs.writeFileSync(tmp, trimmed, { mode: 0o600 });
        fs.renameSync(tmp, historyPath);
      }
    }
    return sample;
  } catch (err) {
    console.warn(`[lucid-watcher] Failed to append history: ${err.message}`);
    return null;
  }
}

async function runInteractiveLogin() {
  const rl = readline.createInterface({ input: process.stdin, output: process.stdout });
  const ask = (q) => new Promise((resolve) => rl.question(q, resolve));
  try {
    const username = (process.env.LUCID_EMAIL || (await ask('Lucid email: '))).trim();
    const password = process.env.LUCID_PASSWORD || (await ask('Lucid password: '));
    const region = (process.env.LUCID_REGION || (await ask('Region [us]: ')) || 'us').trim().toLowerCase();
    console.log('Signing in to Lucid...');
    const res = await lucidLogin({ username, password, region });
    atomicWriteJson(SESSION_PATH, { region: res.region, session: res.session, savedAt: new Date().toISOString() });
    console.log(`✅ Saved watcher session to ${SESSION_PATH} (${res.vehicles.length} vehicle(s) found).`);
  } finally {
    rl.close();
  }
}

async function runWatcherLoop() {
  console.log(`[lucid-watcher] Starting passive watcher -> ${APNS_BASE_URL} (bundleId=${BUNDLE_ID})`);
  const tracker = readJson(STATE_PATH, {});

  while (true) {
    let nextDelayMs = 300_000;
    const saved = readJson(SESSION_PATH, null);
    if (!saved?.session?.refreshToken) {
      console.log(`[lucid-watcher] Waiting for login. Run: node ${path.join(ROOT_DIR, 'watcher.js')} login`);
      await new Promise((r) => setTimeout(r, 60_000));
      continue;
    }

    try {
      const resp = await fetchVehicles({
        idToken: saved.session.idToken,
        refreshToken: saved.session.refreshToken,
        expiryTimeSec: saved.session.expiryTimeSec,
        region: saved.region || 'us',
      });
      if (resp.session) {
        atomicWriteJson(SESSION_PATH, {
          region: saved.region || 'us',
          session: resp.session,
          savedAt: new Date().toISOString(),
        });
      }
      if (Array.isArray(resp.vehicles) && resp.vehicles.length > 0) {
        let minDelay = 300_000;
        for (const v of resp.vehicles) {
          appendHistorySample(v);
          const d = await evaluateVehicle(v, tracker);
          if (d < minDelay) minDelay = d;
          const soc = flooredSoC(v);
          const chg = v?.charging?.state || 'UNKNOWN';
          const hvac = v?.hvac?.power || 'UNKNOWN';
          const inF = typeof v?.cabin?.interiorTemp?.c === 'number' ? `${cToF(v.cabin.interiorTemp.c).toFixed(1)}F` : '--';
          console.log(
            `[lucid-watcher] ${v?.config?.nickname || v.vehicleId}: soc=${soc}% chg=${chg} kw=${v?.charging?.rateKw ?? 0} hvac=${hvac} in=${inF} -> next=${Math.round(minDelay / 1000)}s`
          );
        }
        atomicWriteJson(STATE_PATH, tracker);
        nextDelayMs = minDelay;
      }
    } catch (err) {
      console.error(`[lucid-watcher] Poll error: ${err.message}`);
      nextDelayMs = 120_000;
    }

    await new Promise((r) => setTimeout(r, nextDelayMs));
  }
}

const MIME_TYPES = {
  '.html': 'text/html; charset=utf-8',
  '.js': 'application/javascript; charset=utf-8',
  '.css': 'text/css; charset=utf-8',
  '.json': 'application/json; charset=utf-8',
  '.svg': 'image/svg+xml',
  '.png': 'image/png',
  '.jpg': 'image/jpeg',
  '.webp': 'image/webp',
  '.ico': 'image/x-icon',
  '.webmanifest': 'application/manifest+json',
};

function isAllowedHistoryOrigin(origin) {
  if (!origin) return false;
  if (origin === 'https://noahric.dev' || origin === 'https://www.noahric.dev') return true;
  if (/^https:\/\/[a-z0-9-]+\.tail[a-z0-9]+\.ts\.net(:\d+)?$/i.test(origin)) return true;
  if (/^https?:\/\/(localhost|127\.0\.0\.1)(:\d+)?$/i.test(origin)) return true;
  return false;
}

function sendJson(res, statusCode, payload, extraHeaders = {}) {
  const body = JSON.stringify(payload);
  res.writeHead(statusCode, {
    'Content-Type': 'application/json; charset=utf-8',
    'Cache-Control': 'no-store',
    ...extraHeaders,
  });
  res.end(body);
}

function startHistoryHttpServer(port = HISTORY_HTTP_PORT, historyPath = HISTORY_PATH) {
  const server = http.createServer((req, res) => {
    const origin = req.headers.origin || '';
    const corsHeaders = {};
    if (isAllowedHistoryOrigin(origin)) {
      corsHeaders['Access-Control-Allow-Origin'] = origin;
      corsHeaders['Vary'] = 'Origin';
      corsHeaders['Access-Control-Allow-Methods'] = 'GET, OPTIONS';
      corsHeaders['Access-Control-Allow-Headers'] = 'Content-Type';
      corsHeaders['Access-Control-Allow-Private-Network'] = 'true';
    }

    if (req.method === 'OPTIONS') {
      res.writeHead(204, corsHeaders);
      res.end();
      return;
    }

    if (req.method !== 'GET' && req.method !== 'HEAD') {
      sendJson(res, 405, { error: 'Method not allowed' }, corsHeaders);
      return;
    }

    const url = new URL(req.url || '/', `http://127.0.0.1:${port}`);
    const pathname = url.pathname;

    if (pathname === '/v1/health') {
      const samples = readHistoryFile(historyPath);
      sendJson(
        res,
        200,
        {
          ok: true,
          service: 'lucid-watcher',
          samples: samples.length,
          oldestTs: samples.length > 0 ? samples[0].ts : null,
          latestTs: samples.length > 0 ? samples[samples.length - 1].ts : null,
        },
        corsHeaders
      );
      return;
    }

    if (pathname === '/v1/trends') {
      const range = String(url.searchParams.get('range') || '7d').toLowerCase();
      const samples = readHistoryFile(historyPath);
      const trends = computeTrends(samples, { range });
      sendJson(res, 200, trends, corsHeaders);
      return;
    }

    if (pathname === '/v1/history') {
      const limit = Math.max(1, Math.min(2000, Number(url.searchParams.get('limit') || 300)));
      const samples = readHistoryFile(historyPath)
        .slice(-limit)
        .map(({ _ms, ...rest }) => rest);
      sendJson(res, 200, { count: samples.length, samples }, corsHeaders);
      return;
    }

    // Serve static web app assets from public/ over private Tailnet
    const relPath = pathname === '/' ? '/index.html' : pathname;
    const safePath = path.normalize(relPath).replace(/^(\.\.[/\\])+/, '');
    let filePath = path.join(PUBLIC_DIR, safePath);
    if (!filePath.startsWith(PUBLIC_DIR)) {
      res.writeHead(403);
      res.end('Forbidden');
      return;
    }
    if (!fs.existsSync(filePath) || fs.statSync(filePath).isDirectory()) {
      const withHtml = `${filePath}.html`;
      if (fs.existsSync(withHtml) && fs.statSync(withHtml).isFile()) {
        filePath = withHtml;
      } else {
        res.writeHead(404);
        res.end('Not found');
        return;
      }
    }
    const ext = path.extname(filePath).toLowerCase();
    res.writeHead(200, {
      'Content-Type': MIME_TYPES[ext] || 'application/octet-stream',
      'Cache-Control': ext === '.html' ? 'no-cache' : 'public, max-age=300',
      ...corsHeaders,
    });
    if (req.method === 'HEAD') {
      res.end();
      return;
    }
    fs.createReadStream(filePath).pipe(res);
  });

  server.listen(port, '127.0.0.1', () => {
    console.log(`[lucid-watcher] History & Trends HTTP API listening on http://127.0.0.1:${port}`);
  });
  return server;
}

if (require.main === module) {
  if (process.argv[2] === 'login') {
    runInteractiveLogin().catch((err) => {
      console.error('Login failed:', err.message);
      process.exit(1);
    });
  } else {
    startHistoryHttpServer();
    runWatcherLoop().catch((err) => {
      console.error('Watcher fatal error:', err);
      process.exit(1);
    });
  }
}

module.exports = {
  isCharging,
  isChargeComplete,
  isDCFastCharging,
  climateDirection,
  buildLiveActivityContentState,
  buildHistorySample,
  appendHistorySample,
  evaluateVehicle,
  startHistoryHttpServer,
};
