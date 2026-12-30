'use strict';

/**
 * Pure telemetry trend & energy aggregation engine for Lucid Gravity `history.ndjson`.
 *
 * Computes:
 *  - Activity-classified timeline (charging / driving / climate / idle), downsampled for smooth charts
 *  - Energy breakdown (driving kWh, climate kWh, idle/vampire drain kWh, charging added kWh)
 *  - Idle drain rate (% / day)
 *  - Detected Drives (distance, kWh used, mi/kWh efficiency, average ambient temp)
 *  - Detected Charging Sessions (AC/DC, SoC delta, added kWh, peak/avg kW, charge curve)
 *  - Detected Cabin Preconditioning Runs (duration, start/peak/target temp, kWh, end reason)
 */

const fs = require('node:fs');

const RANGE_MS = {
  '24h': 24 * 60 * 60 * 1000,
  '7d': 7 * 24 * 60 * 60 * 1000,
  '30d': 30 * 24 * 60 * 60 * 1000,
  all: Infinity,
};

function round1(n) {
  return Number.isFinite(n) ? Number(n.toFixed(1)) : null;
}

function round2(n) {
  return Number.isFinite(n) ? Number(n.toFixed(2)) : null;
}

function isChargingSample(s) {
  const cs = String(s?.chargeState || '').toUpperCase();
  const active = cs === '8' || cs === 'CHARGING' || cs === 'CHARGE_STATE_CHARGING';
  if (!active) return false;
  const kw = Number(s?.rateKw ?? 0);
  const mins = Number(s?.minutesRemaining ?? 0);
  const soc = Number(s?.soc);
  const limit = Number(s?.limitPercent);
  if (Number.isFinite(soc) && Number.isFinite(limit) && limit >= 50 && soc >= limit && kw < 0.2 && mins <= 0) {
    return false;
  }
  return true;
}

function isDrivingSample(s) {
  const pwr = String(s?.powerState || '').toUpperCase();
  if (pwr.includes('DRIVE') || pwr === '4') return true;
  const gear = String(s?.gear || '').toUpperCase();
  if (gear.includes('DRIVE') || gear.includes('REVERSE') || gear.includes('NEUTRAL') || ['2', '3', '4'].includes(gear)) {
    return true;
  }
  return typeof s?.speed === 'number' && s.speed > 0.5;
}

function isClimateSample(s) {
  if (isDrivingSample(s)) return false;
  const pwr = String(s?.hvacPower || '').toUpperCase();
  if (
    ['3', '5', '6', '7'].includes(pwr) ||
    pwr.includes('PRECONDITION') ||
    pwr.includes('KEEP') ||
    pwr.includes('RESIDUAL') ||
    pwr.includes('HEATSTROKE')
  ) {
    return true;
  }
  const precon = String(s?.preconStatus || '').toUpperCase();
  if (precon.includes('STILL_ACTIVE') || precon === '1') return true;
  const keep = String(s?.keepStatus || '').toUpperCase();
  if (keep.includes('ENABLED') || keep.includes('PET_MODE_ON') || keep === '2' || keep === '4') return true;
  return false;
}

function classifyActivity(s) {
  if (isDrivingSample(s)) return 'driving';
  if (isChargingSample(s)) return 'charging';
  if (isClimateSample(s)) return 'climate';
  return 'idle';
}

function isDCFastSample(s) {
  const et = String(s?.energyType || '').toUpperCase();
  if (et === '2' || et === 'DC' || et === 'ENERGY_TYPE_DC' || et.endsWith('_DC')) return true;
  return typeof s?.rateKw === 'number' && s.rateKw >= 25;
}

function effectiveKwh(s) {
  if (typeof s?.kwhr === 'number' && Number.isFinite(s.kwhr) && s.kwhr > 0) return s.kwhr;
  return null;
}

function effectiveSoc(s) {
  if (typeof s?.socRaw === 'number' && Number.isFinite(s.socRaw)) return s.socRaw;
  if (typeof s?.soc === 'number' && Number.isFinite(s.soc)) return s.soc;
  return null;
}

function readHistoryFile(historyPath) {
  if (!historyPath || !fs.existsSync(historyPath)) return [];
  const raw = fs.readFileSync(historyPath, 'utf8');
  const lines = raw.split('\n');
  const out = [];
  for (const line of lines) {
    const trimmed = line.trim();
    if (!trimmed) continue;
    try {
      const obj = JSON.parse(trimmed);
      const ms = Date.parse(obj.ts);
      if (Number.isFinite(ms)) {
        out.push({ ...obj, _ms: ms });
      }
    } catch {
      // Skip malformed line
    }
  }
  out.sort((a, b) => a._ms - b._ms);
  return out;
}

function downsampleTimeline(points, maxPoints = 320) {
  if (points.length <= maxPoints) return points;
  const out = [];
  const step = (points.length - 1) / (maxPoints - 1);
  let lastIdx = -1;
  for (let i = 0; i < maxPoints; i++) {
    const idx = Math.round(i * step);
    if (idx !== lastIdx && points[idx]) {
      out.push(points[idx]);
      lastIdx = idx;
    }
  }
  // Always ensure transitions (activity changes) aren't all dropped if small
  return out;
}

function computeTrends(allSamples, { range = '7d', nowMs = Date.now(), maxTimelinePoints = 320 } = {}) {
  const key = RANGE_MS[range] !== undefined ? range : '7d';
  const windowMs = RANGE_MS[key];
  const cutoffMs = Number.isFinite(windowMs) ? nowMs - windowMs : 0;

  const samples = allSamples.filter((s) => s._ms >= cutoffMs && s._ms <= nowMs + 60_000);
  const oldestOverall = allSamples.length > 0 ? allSamples[0].ts : null;
  const latestOverall = allSamples.length > 0 ? allSamples[allSamples.length - 1].ts : null;

  if (samples.length === 0) {
    return {
      range: key,
      generatedAt: new Date(nowMs).toISOString(),
      totalStoredSamples: allSamples.length,
      oldestStoredTs: oldestOverall,
      latestStoredTs: latestOverall,
      summary: {
        sampleCount: 0,
        spanHours: 0,
        startSoc: null,
        endSoc: null,
        deltaSoc: null,
        milesDriven: 0,
        drivingKwh: 0,
        efficiencyMiPerKwh: null,
        chargingAddedKwh: 0,
        chargingSessionsCount: 0,
        climateKwh: 0,
        climateMinutes: 0,
        idleDrainKwh: 0,
        idleDrainPctPerDay: null,
        avgExtTempF: null,
        minExtTempF: null,
        maxExtTempF: null,
      },
      energyBreakdown: [],
      timeline: [],
      efficiencyBySoc: [],
      drives: [],
      charges: [],
      climateRuns: [],
    };
  }

  let drivingKwh = 0;
  let climateKwh = 0;
  let idleDrainKwh = 0;
  let idleDrainSoc = 0;
  let idleDurationMs = 0;
  let chargingAddedKwh = 0;
  let climateDurationMs = 0;
  let totalMilesDriven = 0;

  const extTemps = [];
  const rawTimeline = [];
  const efficiencyBySoc = [];

  // Rolling driving segment accumulator for Battery % vs Efficiency (mi/kWh)
  let segAnchor = null;

  // Session trackers
  const drives = [];
  const charges = [];
  const climateRuns = [];

  let activeDrive = null;
  let activeCharge = null;
  let activeClimate = null;

  const finishDrive = () => {
    if (!activeDrive) return;
    const endOdo = activeDrive.lastOdo;
    const endKwh = activeDrive.lastKwh;
    const endSoc = activeDrive.lastSoc;
    const miles =
      activeDrive.startOdo !== null && endOdo !== null && endOdo >= activeDrive.startOdo
        ? endOdo - activeDrive.startOdo
        : 0;
    const kwhUsed =
      activeDrive.startKwh !== null && endKwh !== null && activeDrive.startKwh >= endKwh
        ? activeDrive.startKwh - endKwh
        : activeDrive.accumKwh;
    const durationMin = Math.max(1, Math.round((activeDrive.lastMs - activeDrive.startMs) / 60_000));
    const avgExt =
      activeDrive.extTemps.length > 0
        ? activeDrive.extTemps.reduce((a, b) => a + b, 0) / activeDrive.extTemps.length
        : null;
    if (miles >= 0.2 || kwhUsed >= 0.2) {
      drives.push({
        startTs: activeDrive.startTs,
        endTs: activeDrive.lastTs,
        durationMin,
        miles: round1(miles),
        kwhUsed: round2(kwhUsed),
        miPerKwh: miles >= 0.3 && kwhUsed >= 0.15 ? round2(miles / kwhUsed) : null,
        startSoc: activeDrive.startSoc !== null ? Math.floor(activeDrive.startSoc) : null,
        endSoc: endSoc !== null ? Math.floor(endSoc) : null,
        avgExtTempF: round1(avgExt),
      });
    }
    activeDrive = null;
  };

  const finishCharge = () => {
    if (!activeCharge) return;
    const durationMin = Math.max(1, Math.round((activeCharge.lastMs - activeCharge.startMs) / 60_000));
    const addedKwh = Math.max(
      activeCharge.maxSessionKwh || 0,
      activeCharge.startKwh !== null && activeCharge.lastKwh !== null
        ? Math.max(0, activeCharge.lastKwh - activeCharge.startKwh)
        : 0
    );
    const avgKw =
      activeCharge.kwReadings.length > 0
        ? activeCharge.kwReadings.reduce((a, b) => a + b, 0) / activeCharge.kwReadings.length
        : null;
    if (addedKwh >= 0.1 || activeCharge.kwReadings.length >= 2) {
      // Compress curve to max 24 points
      const curve = downsampleTimeline(activeCharge.curve, 24);
      charges.push({
        startTs: activeCharge.startTs,
        endTs: activeCharge.lastTs,
        durationMin,
        energyType: activeCharge.isDC ? 'DC' : 'AC',
        startSoc: activeCharge.startSoc !== null ? Math.floor(activeCharge.startSoc) : null,
        endSoc: activeCharge.lastSoc !== null ? Math.floor(activeCharge.lastSoc) : null,
        addedKwh: round2(addedKwh),
        peakKw: round1(activeCharge.peakKw),
        avgKw: round1(avgKw),
        curve,
      });
    }
    activeCharge = null;
  };

  const finishClimate = (nextSample) => {
    if (!activeClimate) return;
    const durationMin = Math.max(1, Math.round((activeClimate.lastMs - activeClimate.startMs) / 60_000));
    const endKwh = effectiveKwh(nextSample) ?? activeClimate.lastKwh;
    const kwhUsed =
      activeClimate.startKwh !== null && endKwh !== null && !isChargingSample(nextSample)
        ? Math.max(0, activeClimate.startKwh - endKwh)
        : activeClimate.accumKwh;
    const avgExt =
      activeClimate.extTemps.length > 0
        ? activeClimate.extTemps.reduce((a, b) => a + b, 0) / activeClimate.extTemps.length
        : null;
    const endReason = nextSample?.preconStatus && nextSample.preconStatus !== 'NOT_ACTIVE_PRECONDITION'
      ? nextSample.preconStatus
      : activeClimate.lastPrecon || null;
    climateRuns.push({
      startTs: activeClimate.startTs,
      endTs: activeClimate.lastTs,
      durationMin,
      startInTempF: round1(activeClimate.startInTempF),
      peakInTempF: round1(activeClimate.peakInTempF),
      endInTempF: round1(activeClimate.lastInTempF),
      targetTempF: round1(activeClimate.targetTempF),
      avgExtTempF: round1(avgExt),
      kwhUsed: round2(kwhUsed),
      endReason,
    });
    activeClimate = null;
  };

  for (let i = 0; i < samples.length; i++) {
    const s = samples[i];
    const activity = classifyActivity(s);
    const kwh = effectiveKwh(s);
    const soc = effectiveSoc(s);

    if (typeof s.extTempF === 'number' && Number.isFinite(s.extTempF)) {
      extTemps.push(s.extTempF);
    }

    rawTimeline.push({
      ts: s.ts,
      soc: soc !== null ? round1(soc) : null,
      kwhr: kwh !== null ? round2(kwh) : null,
      rangeMi: typeof s.rangeMi === 'number' ? s.rangeMi : null,
      inTempF: typeof s.inTempF === 'number' ? round1(s.inTempF) : null,
      extTempF: typeof s.extTempF === 'number' ? round1(s.extTempF) : null,
      setTempF: typeof s.setTempF === 'number' ? round1(s.setTempF) : null,
      rateKw: typeof s.rateKw === 'number' ? round1(s.rateKw) : 0,
      odometerMi: typeof s.odometerMi === 'number' ? round1(s.odometerMi) : null,
      minCellTempC: typeof s.minCellTempC === 'number' ? round1(s.minCellTempC) : null,
      activity,
    });

    // Interval deltas vs previous sample
    if (i > 0) {
      const prev = samples[i - 1];
      const dtMs = s._ms - prev._ms;
      const prevActivity = classifyActivity(prev);
      const prevKwh = effectiveKwh(prev);
      const prevSoc = effectiveSoc(prev);
      const dKwh = kwh !== null && prevKwh !== null ? kwh - prevKwh : 0;
      const dSoc = soc !== null && prevSoc !== null ? soc - prevSoc : 0;
      const dOdo =
        typeof s.odometerMi === 'number' && typeof prev.odometerMi === 'number' && s.odometerMi >= prev.odometerMi
          ? s.odometerMi - prev.odometerMi
          : 0;

      // Guard against huge telemetry gaps (> 6 hours) distorting single intervals
      if (dtMs > 0 && dtMs <= 6 * 3600 * 1000) {
        if (dOdo > 0 && dOdo < 500) {
          totalMilesDriven += dOdo;
        }
        if (activity === 'charging' || prevActivity === 'charging') {
          if (dKwh > 0 && dKwh < 150) chargingAddedKwh += dKwh;
          segAnchor = null;
        } else if (activity === 'driving' || prevActivity === 'driving' || dOdo > 0.1) {
          if (dKwh < 0 && Math.abs(dKwh) < 120) drivingKwh += Math.abs(dKwh);
          if (!segAnchor && typeof prev.odometerMi === 'number' && prevKwh !== null) {
            segAnchor = { odo: prev.odometerMi, kwh: prevKwh, temps: [] };
          }
          if (segAnchor && typeof s.extTempF === 'number') segAnchor.temps.push(s.extTempF);
          if (segAnchor && typeof s.odometerMi === 'number' && kwh !== null) {
            const segMi = s.odometerMi - segAnchor.odo;
            const segKwh = segAnchor.kwh - kwh;
            if (segMi >= 1.0 && segKwh >= 0.25 && soc !== null) {
              const eff = segMi / segKwh;
              if (eff >= 0.4 && eff <= 8.0) {
                const avgT = segAnchor.temps.length > 0
                  ? segAnchor.temps.reduce((a, b) => a + b, 0) / segAnchor.temps.length
                  : null;
                efficiencyBySoc.push({
                  ts: s.ts,
                  soc: round1(soc),
                  miPerKwh: round2(eff),
                  miles: round1(segMi),
                  kwhUsed: round2(segKwh),
                  extTempF: round1(avgT),
                });
              }
              segAnchor = { odo: s.odometerMi, kwh, temps: [] };
            }
          }
        } else if (activity === 'climate' || prevActivity === 'climate') {
          climateDurationMs += dtMs;
          if (dKwh < 0 && Math.abs(dKwh) < 25) climateKwh += Math.abs(dKwh);
          segAnchor = null;
        } else {
          idleDurationMs += dtMs;
          if (dKwh < 0 && Math.abs(dKwh) < 15) idleDrainKwh += Math.abs(dKwh);
          if (dSoc < 0 && Math.abs(dSoc) < 15) idleDrainSoc += Math.abs(dSoc);
          segAnchor = null;
        }
      }
    }

    // Track Drive sessions (also infer drive if odometer jumped between two idle samples)
    const prevSample = i > 0 ? samples[i - 1] : null;
    const odoJumped =
      prevSample &&
      typeof s.odometerMi === 'number' &&
      typeof prevSample.odometerMi === 'number' &&
      s.odometerMi - prevSample.odometerMi >= 0.2;

    if (activity === 'driving' || odoJumped) {
      if (!activeDrive) {
        const anchor = odoJumped && prevSample ? prevSample : s;
        activeDrive = {
          startTs: anchor.ts,
          startMs: anchor._ms,
          lastTs: s.ts,
          lastMs: s._ms,
          startOdo: typeof anchor.odometerMi === 'number' ? anchor.odometerMi : null,
          lastOdo: typeof s.odometerMi === 'number' ? s.odometerMi : null,
          startKwh: effectiveKwh(anchor),
          lastKwh: kwh,
          accumKwh: 0,
          startSoc: effectiveSoc(anchor),
          lastSoc: soc,
          extTemps: typeof s.extTempF === 'number' ? [s.extTempF] : [],
        };
      } else {
        if (s._ms - activeDrive.lastMs > 15 * 60_000) {
          finishDrive(prevSample);
          activeDrive = {
            startTs: s.ts,
            startMs: s._ms,
            lastTs: s.ts,
            lastMs: s._ms,
            startOdo: typeof s.odometerMi === 'number' ? s.odometerMi : null,
            lastOdo: typeof s.odometerMi === 'number' ? s.odometerMi : null,
            startKwh: kwh,
            lastKwh: kwh,
            accumKwh: 0,
            startSoc: soc,
            lastSoc: soc,
            extTemps: typeof s.extTempF === 'number' ? [s.extTempF] : [],
          };
        } else {
          if (kwh !== null && activeDrive.lastKwh !== null && kwh < activeDrive.lastKwh) {
            activeDrive.accumKwh += activeDrive.lastKwh - kwh;
          }
          activeDrive.lastTs = s.ts;
          activeDrive.lastMs = s._ms;
          if (typeof s.odometerMi === 'number') activeDrive.lastOdo = s.odometerMi;
          if (kwh !== null) activeDrive.lastKwh = kwh;
          if (soc !== null) activeDrive.lastSoc = soc;
          if (typeof s.extTempF === 'number') activeDrive.extTemps.push(s.extTempF);
        }
      }
      if (odoJumped && activity !== 'driving') {
        finishDrive(s);
      }
    } else if (activeDrive && s._ms - activeDrive.lastMs >= 5 * 60_000) {
      finishDrive(s);
    }

    // Track Charging sessions
    if (activity === 'charging') {
      const kw = typeof s.rateKw === 'number' ? s.rateKw : 0;
      const isDC = isDCFastSample(s);
      if (!activeCharge || s._ms - activeCharge.lastMs > 30 * 60_000) {
        if (activeCharge) finishCharge();
        activeCharge = {
          startTs: s.ts,
          startMs: s._ms,
          lastTs: s.ts,
          lastMs: s._ms,
          isDC,
          startSoc: soc,
          lastSoc: soc,
          startKwh: kwh,
          lastKwh: kwh,
          maxSessionKwh: typeof s.sessionKwh === 'number' ? s.sessionKwh : 0,
          peakKw: kw,
          kwReadings: kw > 0 ? [kw] : [],
          curve: soc !== null ? [{ soc: round1(soc), kw: round1(kw) }] : [],
        };
      } else {
        activeCharge.lastTs = s.ts;
        activeCharge.lastMs = s._ms;
        if (isDC) activeCharge.isDC = true;
        if (soc !== null) activeCharge.lastSoc = soc;
        if (kwh !== null) activeCharge.lastKwh = kwh;
        if (typeof s.sessionKwh === 'number' && s.sessionKwh > activeCharge.maxSessionKwh) {
          activeCharge.maxSessionKwh = s.sessionKwh;
        }
        if (kw > activeCharge.peakKw) activeCharge.peakKw = kw;
        if (kw > 0) activeCharge.kwReadings.push(kw);
        if (soc !== null) activeCharge.curve.push({ soc: round1(soc), kw: round1(kw) });
      }
    } else if (activeCharge) {
      finishCharge();
    }

    // Track Cabin Climate Preconditioning sessions
    if (activity === 'climate') {
      if (!activeClimate || s._ms - activeClimate.lastMs > 20 * 60_000) {
        if (activeClimate) finishClimate(s);
        activeClimate = {
          startTs: s.ts,
          startMs: s._ms,
          lastTs: s.ts,
          lastMs: s._ms,
          startInTempF: typeof s.inTempF === 'number' ? s.inTempF : null,
          peakInTempF: typeof s.inTempF === 'number' ? s.inTempF : null,
          lastInTempF: typeof s.inTempF === 'number' ? s.inTempF : null,
          targetTempF: typeof s.setTempF === 'number' ? s.setTempF : null,
          startKwh: kwh,
          lastKwh: kwh,
          accumKwh: 0,
          extTemps: typeof s.extTempF === 'number' ? [s.extTempF] : [],
          lastPrecon: s.preconStatus || null,
        };
      } else {
        if (kwh !== null && activeClimate.lastKwh !== null && kwh < activeClimate.lastKwh) {
          activeClimate.accumKwh += activeClimate.lastKwh - kwh;
        }
        activeClimate.lastTs = s.ts;
        activeClimate.lastMs = s._ms;
        if (typeof s.inTempF === 'number') {
          activeClimate.lastInTempF = s.inTempF;
          if (activeClimate.peakInTempF === null || s.inTempF > activeClimate.peakInTempF) {
            activeClimate.peakInTempF = s.inTempF;
          }
        }
        if (typeof s.setTempF === 'number') activeClimate.targetTempF = s.setTempF;
        if (kwh !== null) activeClimate.lastKwh = kwh;
        if (typeof s.extTempF === 'number') activeClimate.extTemps.push(s.extTempF);
        if (s.preconStatus) activeClimate.lastPrecon = s.preconStatus;
      }
    } else if (activeClimate) {
      finishClimate(s);
    }
  }

  if (activeDrive) finishDrive(samples[samples.length - 1]);
  if (activeCharge) finishCharge();
  if (activeClimate) finishClimate(samples[samples.length - 1]);

  const first = samples[0];
  const last = samples[samples.length - 1];
  const spanHours = round1(Math.max(0, (last._ms - first._ms) / 3_600_000));
  const startSoc = effectiveSoc(first);
  const endSoc = effectiveSoc(last);
  const idleDays = idleDurationMs / (24 * 3_600_000);
  const idleDrainPctPerDay = idleDays >= 0.08 ? round2(idleDrainSoc / idleDays) : null;

  const totalUsedKwh = drivingKwh + climateKwh + idleDrainKwh;
  const energyBreakdown = [
    {
      category: 'driving',
      label: 'Driving',
      kwh: round2(drivingKwh),
      pct: totalUsedKwh > 0 ? round1((drivingKwh / totalUsedKwh) * 100) : 0,
    },
    {
      category: 'climate',
      label: 'Preconditioning',
      kwh: round2(climateKwh),
      pct: totalUsedKwh > 0 ? round1((climateKwh / totalUsedKwh) * 100) : 0,
    },
    {
      category: 'idle',
      label: 'Idle / Sleep',
      kwh: round2(idleDrainKwh),
      pct: totalUsedKwh > 0 ? round1((idleDrainKwh / totalUsedKwh) * 100) : 0,
    },
    {
      category: 'charging',
      label: 'Charging Added',
      kwh: round2(chargingAddedKwh),
      pct: 100,
    },
  ];

  const avgExt = extTemps.length > 0 ? extTemps.reduce((a, b) => a + b, 0) / extTemps.length : null;
  const minExt = extTemps.length > 0 ? Math.min(...extTemps) : null;
  const maxExt = extTemps.length > 0 ? Math.max(...extTemps) : null;

  return {
    range: key,
    generatedAt: new Date(nowMs).toISOString(),
    totalStoredSamples: allSamples.length,
    oldestStoredTs: oldestOverall,
    latestStoredTs: latestOverall,
    summary: {
      sampleCount: samples.length,
      spanHours,
      startSoc: startSoc !== null ? Math.floor(startSoc) : null,
      endSoc: endSoc !== null ? Math.floor(endSoc) : null,
      deltaSoc: startSoc !== null && endSoc !== null ? round1(endSoc - startSoc) : null,
      milesDriven: round1(totalMilesDriven),
      drivingKwh: round2(drivingKwh),
      efficiencyMiPerKwh:
        totalMilesDriven >= 0.5 && drivingKwh >= 0.2 ? round2(totalMilesDriven / drivingKwh) : null,
      chargingAddedKwh: round2(chargingAddedKwh),
      chargingSessionsCount: charges.length,
      climateKwh: round2(climateKwh),
      climateMinutes: Math.round(climateDurationMs / 60_000),
      idleDrainKwh: round2(idleDrainKwh),
      idleDrainPctPerDay,
      avgExtTempF: round1(avgExt),
      minExtTempF: round1(minExt),
      maxExtTempF: round1(maxExt),
    },
    energyBreakdown,
    timeline: downsampleTimeline(rawTimeline, maxTimelinePoints),
    efficiencyBySoc: downsampleTimeline(efficiencyBySoc, 120),
    drives: drives.reverse().slice(0, 30),
    charges: charges.reverse().slice(0, 30),
    climateRuns: climateRuns.reverse().slice(0, 30),
  };
}

module.exports = {
  classifyActivity,
  readHistoryFile,
  computeTrends,
};
