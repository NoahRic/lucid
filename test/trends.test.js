'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const { classifyActivity, computeTrends } = require('../trends');

test('computeTrends detects driving efficiency, charging curve, climate run, and idle drain', () => {
  const base = Date.parse('2026-12-29T16:00:00Z');
  const mk = (offsetMin, overrides = {}) => ({
    ts: new Date(base + offsetMin * 60_000).toISOString(),
    _ms: base + offsetMin * 60_000,
    soc: 80,
    socRaw: 80.0,
    kwhr: 95.0,
    rangeMi: 260,
    odometerMi: 1200.0,
    speed: 0,
    inTempF: 66.0,
    extTempF: 48.0,
    setTempF: 72.0,
    hvacPower: 'HVAC_OFF',
    preconStatus: 'NOT_ACTIVE_PRECONDITION',
    chargeState: 'NOT_CONNECTED',
    energyType: 'UNKNOWN_ENERGY_TYPE',
    rateKw: 0,
    sessionKwh: 0,
    powerState: 'SLEEP',
    gear: 'GEAR_PARK',
    ...overrides,
  });

  const samples = [
    // Idle 2 hours (drops 0.5% / 0.6 kWh)
    mk(0, { soc: 80, socRaw: 80.0, kwhr: 95.0 }),
    mk(120, { soc: 79, socRaw: 79.5, kwhr: 94.4 }),
    // Cabin Preconditioning 30 min (uses 1.4 kWh, warms 66 -> 75F)
    mk(125, { hvacPower: 'HVAC_PRECONDITION', preconStatus: 'STILL_ACTIVE', powerState: 'MONITOR', inTempF: 68, kwhr: 94.1, soc: 79, socRaw: 79.2 }),
    mk(140, { hvacPower: 'HVAC_PRECONDITION', preconStatus: 'STILL_ACTIVE', powerState: 'MONITOR', inTempF: 74, kwhr: 93.5, soc: 78, socRaw: 78.6 }),
    mk(155, { hvacPower: 'HVAC_PRECONDITION', preconStatus: 'STILL_ACTIVE', powerState: 'MONITOR', inTempF: 75, kwhr: 93.0, soc: 78, socRaw: 78.2 }),
    mk(156, { hvacPower: 'HVAC_OFF', preconStatus: 'TEMP_REACHED', powerState: 'MONITOR', inTempF: 75, kwhr: 93.0, soc: 78, socRaw: 78.2 }),
    // Driving 25 miles, using 10.0 kWh -> 2.5 mi/kWh
    mk(160, { powerState: 'DRIVE', gear: 'GEAR_DRIVE', speed: 45, odometerMi: 1200.0, kwhr: 93.0, soc: 78, socRaw: 78.2, hvacPower: 'HVAC_ON' }),
    mk(175, { powerState: 'DRIVE', gear: 'GEAR_DRIVE', speed: 60, odometerMi: 1212.5, kwhr: 88.0, soc: 74, socRaw: 74.0, hvacPower: 'HVAC_ON' }),
    mk(190, { powerState: 'DRIVE', gear: 'GEAR_DRIVE', speed: 35, odometerMi: 1225.0, kwhr: 83.0, soc: 69, socRaw: 69.8, hvacPower: 'HVAC_ON' }),
    // DC Fast Charge +15 kWh (69% -> 82%)
    mk(200, { odometerMi: 1225.0, chargeState: 'CHARGING', energyType: 'ENERGY_TYPE_DC', rateKw: 180, sessionKwh: 5.0, kwhr: 88.0, soc: 74, socRaw: 74.0, powerState: 'LIVE_CHARGE' }),
    mk(210, { odometerMi: 1225.0, chargeState: 'CHARGING', energyType: 'ENERGY_TYPE_DC', rateKw: 120, sessionKwh: 15.0, kwhr: 98.0, soc: 82, socRaw: 82.4, powerState: 'LIVE_CHARGE' }),
    mk(215, { odometerMi: 1225.0, chargeState: 'CHARGE_STATE_CHARGING_END_OK', energyType: 'ENERGY_TYPE_DC', rateKw: 0, sessionKwh: 15.0, kwhr: 98.0, soc: 82, socRaw: 82.4, powerState: 'SLEEP_CHARGE' }),
  ];

  assert.equal(classifyActivity(samples[0]), 'idle');
  assert.equal(classifyActivity(samples[2]), 'climate');
  assert.equal(classifyActivity(samples[6]), 'driving');
  assert.equal(classifyActivity(samples[9]), 'charging');

  const result = computeTrends(samples, { range: '24h', nowMs: base + 220 * 60_000 });
  assert.equal(result.summary.milesDriven, 25);
  assert.equal(result.summary.drivingKwh, 10);
  assert.equal(result.summary.efficiencyMiPerKwh, 2.5);
  assert.equal(result.summary.chargingAddedKwh, 15);
  assert.equal(result.summary.chargingSessionsCount, 1);
  assert.equal(result.drives.length, 1);
  assert.equal(result.drives[0].miPerKwh, 2.5);
  assert.equal(result.charges.length, 1);
  assert.equal(result.charges[0].energyType, 'DC');
  assert.equal(result.charges[0].peakKw, 180);
  assert.equal(result.climateRuns.length, 1);
  assert.equal(result.climateRuns[0].peakInTempF, 75);
  assert.equal(result.climateRuns[0].endReason, 'TEMP_REACHED');
  assert.equal(result.efficiencyBySoc.length, 2);
  assert.equal(result.efficiencyBySoc[0].miPerKwh, 2.5);
});
