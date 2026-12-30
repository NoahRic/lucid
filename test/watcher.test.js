const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const {
  isCharging,
  isChargeComplete,
  isDCFastCharging,
  climateDirection,
  buildLiveActivityContentState,
  appendHistorySample,
} = require('../watcher');

test('watcher charge state & DC fast charge rules match Swift parity', () => {
  const base = {
    vehicleId: 'v1',
    config: { nickname: 'My Gravity' },
    battery: { chargePercent: 75.8, coldBattery: false },
    range: { estimatedRangeKm: 350, epaRangeKm: 420, unavailableRangeKm: 0 },
    charging: {
      state: 'CHARGE_STATE_CHARGING',
      energyType: 'ENERGY_TYPE_DC',
      limitPercent: 80,
      rateKw: 185,
      rateMph: 520,
      minutesRemaining: 6,
      sessionKwh: 32.4,
      sessionMi: 88,
    },
    cabin: { interiorTemp: { c: 23.8 }, exteriorTemp: { c: 12.0 }, exteriorTempGlitch: false },
    hvac: { power: 'HVAC_OFF', frontLeftSetTemperature: 22.2047 },
    system: { powerState: 'SLEEP_CHARGE', gearPosition: 'GEAR_PARK' },
    chassis: { speed: 0 },
  };

  assert.equal(isCharging(base), true);
  assert.equal(isDCFastCharging(base), true);
  assert.equal(isChargeComplete(base), false);

  // Ambient-aware overshoot guard: 74.8F cabin when 53.6F outside stays 'on' (not 'cooling')
  assert.equal(climateDirection(base, 22.2222), 'on');

  // Live Activity ContentState uses Apple Reference Date (Jan 1, 2001)
  const la = buildLiveActivityContentState(base);
  assert.equal(la.mode, 'charging');
  assert.equal(la.socPercent, 75);
  assert.ok(la.updatedAt > 700_000_000 && la.updatedAt < 900_000_000);
  assert.ok(la.estimatedFinishDate > la.updatedAt);

  // Charge complete state
  const done = structuredClone(base);
  done.charging.state = 'CHARGE_STATE_CHARGING_END_OK';
  done.battery.chargePercent = 80.1;
  done.charging.rateKw = 0;
  done.charging.minutesRemaining = 0;
  assert.equal(isCharging(done), false);
  assert.equal(isChargeComplete(done), true);
  assert.equal(buildLiveActivityContentState(done), null);

  const doneBanner = buildLiveActivityContentState(done, 'chargeComplete');
  assert.equal(doneBanner.mode, 'chargeComplete');
  assert.equal(doneBanner.chargeLimitPercent, 80);

  // History NDJSON append (PII-free)
  const tmpHist = path.join(os.tmpdir(), `lucid-hist-${Date.now()}.ndjson`);
  try {
    const sample = appendHistorySample(base, tmpHist);
    assert.equal(sample.soc, 75);
    assert.equal(sample.inTempF, 74.8);
    assert.equal(sample.rateKw, 185);
    const lines = fs.readFileSync(tmpHist, 'utf8').trim().split('\n');
    assert.equal(lines.length, 1);
    const parsed = JSON.parse(lines[0]);
    assert.equal(parsed.chargeState, 'CHARGE_STATE_CHARGING');
    assert.equal(parsed.vin, undefined);
  } finally {
    fs.rmSync(tmpHist, { force: true });
  }
});
