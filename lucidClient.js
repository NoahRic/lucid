'use strict';

const path = require('path');
const crypto = require('crypto');
const grpc = require('@grpc/grpc-js');
const protoLoader = require('@grpc/proto-loader');

const REGIONS = {
  us: 'mobile.deneb.prod.infotainment.pdx.atieva.com',
  eu: 'mobile.do.prod.eu.lcid.io',
  sa: 'mobile.ksag.prod.do.lucidcars.io',
  me: 'mobile.ksap.prod.do.lucidcars.io',
};

const PROTO_DIR = path.join(__dirname, 'proto');
const PROTO_FILES = [
  'login_session.proto',
  'vehicle_state_service.proto',
  'charging_service.proto',
  'sentry_service.proto',
  'trip_service.proto',
  'user_profile_service.proto',
  'salesforce_service.proto',
].map((f) => path.join(PROTO_DIR, f));

const packageDefinition = protoLoader.loadSync(PROTO_FILES, {
  keepCase: true,
  longs: String,
  enums: String,
  defaults: false,
  oneofs: true,
  includeDirs: [PROTO_DIR],
});

const protoDescriptor = grpc.loadPackageDefinition(packageDefinition);
const protos = protoDescriptor.mobilegateway.protos;

const TIRE_PRESSURE_MAX_BAR = 6.3;
const CHARGE_SESSION_TIME_MAX = 65535;
const KM_TO_MI = 0.6213711922;
const BAR_TO_PSI = 14.5037738;

function getRegionDomain(region = 'us') {
  const key = String(region || 'us').toLowerCase();
  return REGIONS[key] || REGIONS.us;
}

function getJwtExpirySec(token) {
  if (!token || typeof token !== 'string') return 0;
  try {
    const parts = token.split('.');
    if (parts.length < 2) return 0;
    const payload = JSON.parse(Buffer.from(parts[1], 'base64url').toString('utf8'));
    return Number(payload.exp) || 0;
  } catch {
    return 0;
  }
}

function sleep(ms) {
  return new Promise((resolve) => setTimeout(resolve, ms));
}

function createClients(region) {
  const host = `${getRegionDomain(region)}:443`;
  const creds = grpc.credentials.createSsl();
  const options = {
    'grpc.keepalive_time_ms': 30000,
    'grpc.keepalive_timeout_ms': 10000,
  };
  return {
    login: new protos.LoginSession(host, creds, options),
    vehicle: new protos.VehicleStateService(host, creds, options),
    charging: new protos.ChargingService(host, creds, options),
    sentry: new protos.SentryService(host, creds, options),
    trip: new protos.TripService(host, creds, options),
    closeAll() {
      this.login.close();
      this.vehicle.close();
      this.charging.close();
      this.sentry.close();
      this.trip.close();
    },
  };
}

function grpcCall(client, method, request, metadata) {
  return new Promise((resolve, reject) => {
    const deadline = new Date(Date.now() + 20000);
    const cb = (err, response) => {
      if (err) return reject(err);
      resolve(response);
    };
    if (metadata) {
      client[method](request, metadata, { deadline }, cb);
    } else {
      client[method](request, { deadline }, cb);
    }
  });
}

function buildAuthMetadata(idToken) {
  const md = new grpc.Metadata();
  if (idToken) {
    md.add('authorization', `Bearer ${idToken}`);
  }
  return md;
}

async function grpcCallWithBackoff(client, method, request, metadata, attempts = 3) {
  let lastErr;
  for (let i = 0; i < attempts; i++) {
    try {
      return await grpcCall(client, method, request, metadata);
    } catch (err) {
      lastErr = err;
      if (err && err.code === grpc.status.RESOURCE_EXHAUSTED && i < attempts - 1) {
        await sleep(1500 * Math.pow(2, i));
        continue;
      }
      throw err;
    }
  }
  throw lastErr;
}

function pick(obj, ...keys) {
  if (!obj || typeof obj !== 'object') return undefined;
  for (const k of keys) {
    if (obj[k] !== undefined && obj[k] !== null) return obj[k];
  }
  return undefined;
}

function toNum(v) {
  if (v === undefined || v === null || v === '') return null;
  const n = Number(v);
  return Number.isFinite(n) ? n : null;
}

function cleanEnum(v) {
  if (v === undefined || v === null) return null;
  if (typeof v === 'number') return String(v);
  return String(v);
}

/**
 * Recursively find rangeProjection / range_projection anywhere in a raw vehicle payload.
 */
function findRangeProjection(node, depth = 0) {
  if (!node || typeof node !== 'object' || depth > 8) return null;
  if (Array.isArray(node)) {
    for (const item of node) {
      const found = findRangeProjection(item, depth + 1);
      if (found) return found;
    }
    return null;
  }
  for (const [k, v] of Object.entries(node)) {
    const lk = k.toLowerCase();
    if ((lk === 'rangeprojection' || lk === 'range_projection') && v && typeof v === 'object') {
      return v;
    }
  }
  for (const v of Object.values(node)) {
    if (v && typeof v === 'object') {
      const found = findRangeProjection(v, depth + 1);
      if (found) return found;
    }
  }
  return null;
}

/**
 * Fallback recursive finder for estimatedRange / estimated_range if outside rangeProjection.
 */
function findEstimatedRangeKm(node, depth = 0) {
  if (!node || typeof node !== 'object' || depth > 8) return null;
  if (Array.isArray(node)) {
    for (const item of node) {
      const found = findEstimatedRangeKm(item, depth + 1);
      if (found !== null) return found;
    }
    return null;
  }
  for (const [k, v] of Object.entries(node)) {
    const lk = k.toLowerCase();
    if (lk === 'estimatedrange' || lk === 'estimated_range') {
      const num = toNum(v);
      if (num !== null) return num;
    }
  }
  for (const v of Object.values(node)) {
    if (v && typeof v === 'object') {
      const found = findEstimatedRangeKm(v, depth + 1);
      if (found !== null) return found;
    }
  }
  return null;
}

function redactRawData(data) {
  const sensitiveKeys = new Set([
    'uid',
    'idtoken',
    'id_token',
    'refreshtoken',
    'refresh_token',
    'gigyajwt',
    'gigya_jwt',
    'jwttoken',
    'jwt_token',
    'email',
    'username',
    'firstname',
    'first_name',
    'lastname',
    'last_name',
    'vehicleid',
    'vehicle_id',
    'vin',
    'emaid',
    'ema_id',
    'latitude',
    'longitude',
  ]);
  const walk = (val) => {
    if (Array.isArray(val)) return val.map(walk);
    if (val && typeof val === 'object') {
      const out = {};
      for (const [k, v] of Object.entries(val)) {
        if (sensitiveKeys.has(k.toLowerCase())) {
          out[k] = '[redacted]';
        } else {
          out[k] = walk(v);
        }
      }
      return out;
    }
    return val;
  };
  return walk(data);
}

function normalizeTireBar(val) {
  const n = toNum(val);
  if (n === null || n <= 0 || n >= TIRE_PRESSURE_MAX_BAR) return null;
  return {
    bar: Number(n.toFixed(2)),
    psi: Number((n * BAR_TO_PSI).toFixed(1)),
  };
}

function normalizeTempC(val) {
  const n = toNum(val);
  if (n === null || n > 85 || n < -50) return null;
  return {
    c: Number(n.toFixed(1)),
    f: Number((n * 9 / 5 + 32).toFixed(1)),
  };
}

function normalizeVehicle(raw) {
  const vehicleId = pick(raw, 'vehicleId', 'vehicle_id') || '';
  const accessLevel = cleanEnum(pick(raw, 'accessLevel', 'access_level'));
  const cfg = pick(raw, 'vehicleConfig', 'config') || {};
  const st = pick(raw, 'vehicleState', 'state') || {};

  const bat = pick(st, 'batteryState', 'battery') || {};
  const cabin = pick(st, 'cabinState', 'cabin') || {};
  const body = pick(st, 'bodyState', 'body') || {};
  const chassis = pick(st, 'chassisState', 'chassis') || {};
  const chg = pick(st, 'chargingState', 'charging') || {};
  const gps = pick(st, 'gps') || {};
  const gpsLoc = pick(gps, 'location') || {};
  const hvac = pick(st, 'hvacStatus', 'hvacState', 'hvac') || {};
  const seatClimate = pick(hvac, 'seats', 'seatClimateState', 'seat_climate_state') || {};
  const sw = pick(st, 'softwareUpdate', 'software_update') || {};
  const alarm = pick(st, 'alarmState', 'alarm') || {};
  const sentry = pick(st, 'sentryState', 'sentry_state') || {};
  const sentryActive = pick(sentry, 'sentryActiveState', 'sentry_active_state') || {};
  const tcuRaw = pick(st, 'tcuState', 'tcu');
  const tcu = tcuRaw && typeof tcuRaw === 'object' ? tcuRaw : {};
  const tcuNet = pick(st, 'tcuInternetStatus', 'tcuInternetState', 'tcu_internet') || {};
  const mobileReq = pick(st, 'mobileAppReqStatus', 'mobileAppReqState', 'mobile_app_request') || {};
  const windows = pick(body, 'windowPosition', 'window_position') || {};

  function validRange(n, min, max) {
    return n !== null && n >= min && n <= max ? n : null;
  }

  function clampPct(n, min = 0, max = 100) {
    // Lucid's protobuf float32 values often carry ~1e-6 overshoot (e.g. 100.00000149 for 100%)
    if (n === null || n < min - 0.5 || n > max + 0.5) return null;
    return Math.min(max, Math.max(min, n));
  }

  // Filter CAN-bus BMS sleep/wake sentinel values (0xFF = 255%, 0xFFFF = 655.35 / 65.535 kWh, etc.)
  const rawChargePercent = toNum(pick(bat, 'chargePercent', 'charge_percent'));
  const rawCapacityKwhr = toNum(pick(bat, 'capacityKwHr', 'capacity_kwhr', 'capacity_kw_hr'));
  const rawKwhr = toNum(pick(bat, 'kwHr', 'kwhr', 'kw_hr'));

  const bmsSentinel =
    (rawChargePercent !== null && (rawChargePercent < -0.5 || rawChargePercent > 100.5)) ||
    (rawKwhr !== null && (rawKwhr < 0 || rawKwhr > 220)) ||
    (rawCapacityKwhr !== null && (Math.abs(rawCapacityKwhr - 65.535) <= 0.05 || rawCapacityKwhr > 220));

  const chargePercent = bmsSentinel ? null : clampPct(rawChargePercent, 0, 100);

  const capacityKwhr =
    !bmsSentinel &&
    rawCapacityKwhr !== null &&
    rawCapacityKwhr >= 70 &&
    rawCapacityKwhr <= 220 &&
    Math.abs(rawCapacityKwhr - 65.535) > 0.05
      ? rawCapacityKwhr
      : null;

  const kwhr =
    !bmsSentinel &&
    rawKwhr !== null &&
    rawKwhr >= 0 &&
    rawKwhr <= 220 &&
    (capacityKwhr === null || rawKwhr <= capacityKwhr * 1.1)
      ? rawKwhr
      : null;

  // Range Projection (Gravity estimated range in km -> miles!)
  const rangeProjRaw = findRangeProjection(raw);
  const rawEstKm =
    toNum(pick(rangeProjRaw, 'estimatedRange', 'estimated_range')) ??
    findEstimatedRangeKm(raw);
  const estimatedRangeKm = bmsSentinel ? null : validRange(rawEstKm, 0, 1200);

  const rawEpaKm = toNum(pick(bat, 'remainingRange', 'remaining_range', 'range'));
  const epaRangeKm = bmsSentinel ? null : validRange(rawEpaKm, 0, 1200);

  const rawUnavailKm = toNum(pick(bat, 'unavailableRange', 'unavailable_range'));
  const unavailableRangeKm = bmsSentinel ? null : validRange(rawUnavailKm, 0, 500);

  // Extract any extra numeric/string subfields inside rangeProjection so nothing is hidden
  const rangeProjectionExtras = {};
  if (rangeProjRaw && typeof rangeProjRaw === 'object') {
    for (const [k, v] of Object.entries(rangeProjRaw)) {
      rangeProjectionExtras[k] = v;
    }
  }

  const estimatedRangeMi = estimatedRangeKm !== null ? Number((estimatedRangeKm * KM_TO_MI).toFixed(1)) : null;
  const epaRangeMi = epaRangeKm !== null ? Number((epaRangeKm * KM_TO_MI).toFixed(1)) : null;
  const unavailableRangeMi = unavailableRangeKm !== null ? Number((unavailableRangeKm * KM_TO_MI).toFixed(1)) : null;

  // Derived range insights
  const fullEstimatedRangeMi =
    estimatedRangeMi !== null && chargePercent && chargePercent > 2
      ? Number(((estimatedRangeMi / chargePercent) * 100).toFixed(0))
      : null;
  const fullEpaRangeMi =
    epaRangeMi !== null && chargePercent && chargePercent > 2
      ? Number(((epaRangeMi / chargePercent) * 100).toFixed(0))
      : null;
  const impliedMiPerKwh =
    estimatedRangeMi !== null && kwhr && kwhr > 1
      ? Number((estimatedRangeMi / kwhr).toFixed(2))
      : epaRangeMi !== null && kwhr && kwhr > 1
        ? Number((epaRangeMi / kwhr).toFixed(2))
        : null;

  const rawOdometerKm = toNum(pick(chassis, 'odometer', 'odometerKm', 'odometer_km'));
  const odometerKm = validRange(rawOdometerKm, 0, 2000000);
  const odometerMi = odometerKm !== null ? Number((odometerKm * KM_TO_MI).toFixed(1)) : null;

  const sessionMinsRaw = toNum(pick(chg, 'sessionMinutesRemaining', 'session_minutes_remaining'));
  const sessionMinutesRemaining =
    sessionMinsRaw !== null && sessionMinsRaw < CHARGE_SESSION_TIME_MAX ? sessionMinsRaw : null;

  const preconTimeRaw = toNum(pick(bat, 'batteryPreconTimeRemaining', 'preconditioning_time_remaining', 'preconditioningTimeRemaining'));
  const preconTimeRemaining = preconTimeRaw !== null && preconTimeRaw < 255 ? preconTimeRaw : null;

  const exteriorTempRaw = toNum(pick(cabin, 'exteriorTemp', 'exterior_temp'));
  const exteriorTempGlitch = exteriorTempRaw !== null && (exteriorTempRaw > 85 || exteriorTempRaw < -50);
  const exteriorTemp = normalizeTempC(exteriorTempRaw);
  const maxCellTemp = normalizeTempC(pick(bat, 'maxCellTemp', 'max_cell_temp'));
  const minCellTemp = normalizeTempC(pick(bat, 'minCellTemp', 'min_cell_temp'));

  const notifications = pick(st, 'notifications') || {};
  const chargeNotice = cleanEnum(pick(notifications, 'chargingGeneralStatus', 'charging_general_status'));
  const batChargeNotice = cleanEnum(pick(notifications, 'batteryChargeStatus', 'battery_charge_status'));
  const tempPreconNotice =
    String(chargeNotice || '').includes('TEMP_PRECON') ||
    String(batChargeNotice || '').includes('TEMP_PRECON') ||
    String(chargeNotice) === '5' ||
    String(batChargeNotice) === '5';

  // Lucid shows the cold-battery snowflake around <= 4.5°C (~40°F) cell temp or when BMS locks away cold range
  const COLD_BATTERY_TEMP_C = 4.5;
  const hasColdUnavailableRange = unavailableRangeKm !== null && unavailableRangeKm >= 1.0;
  const coldBattery = Boolean(
    tempPreconNotice ||
    (minCellTemp !== null
      ? minCellTemp.c <= COLD_BATTERY_TEMP_C || (hasColdUnavailableRange && minCellTemp.c <= 15)
      : hasColdUnavailableRange || (exteriorTemp !== null && exteriorTemp.c <= COLD_BATTERY_TEMP_C))
  );

  const powerStateRaw = cleanEnum(pick(st, 'powerState', 'power'));
  const lastUpdatedMs = toNum(pick(st, 'lastUpdatedMs', 'last_updated_ms'));

  const chargingAccounts = pick(cfg, 'chargingAccounts', 'charging_accounts') || [];
  const primaryEmaId =
    pick(cfg, 'emaId', 'ema_id') ||
    (Array.isArray(chargingAccounts) && chargingAccounts[0]
      ? pick(chargingAccounts[0], 'emaId', 'ema_id', 'emaid')
      : null);

  return {
    vehicleId,
    accessLevel,
    bmsSentinel,
    config: {
      vin: pick(cfg, 'vin') || '',
      model: cleanEnum(pick(cfg, 'model')) || 'GRAVITY',
      variant: cleanEnum(pick(cfg, 'modelVariant', 'variant')) || '',
      nickname: pick(cfg, 'nickname') || 'Lucid Gravity',
      paintColor: cleanEnum(pick(cfg, 'paintColor', 'paint_color')) || '',
      interior: cleanEnum(pick(cfg, 'interior')) || '',
      wheels: cleanEnum(pick(cfg, 'wheels')) || '',
      look: cleanEnum(pick(cfg, 'look')) || '',
      roof: cleanEnum(pick(cfg, 'roof')) || '',
      rearSeatConfig: cleanEnum(pick(cfg, 'rearSeatConfig', 'rear_seat_config')) || '',
      batteryType: cleanEnum(pick(cfg, 'battery')) || '',
      edition: cleanEnum(pick(cfg, 'edition')) || '',
      frunkStrut: cleanEnum(pick(cfg, 'frunkStrut', 'frunk_strut')) || '',
      emaId: primaryEmaId || '',
      countryCode: pick(cfg, 'countryCode', 'country_code') || 'US',
      frontSeatsHeating: cleanEnum(pick(cfg, 'frontSeatsHeating', 'front_seats_heating')),
      frontSeatsVentilation: cleanEnum(pick(cfg, 'frontSeatsVentilation', 'front_seats_ventilation')),
      secondRowHeatedSeats: cleanEnum(pick(cfg, 'secondRowHeatedSeats', 'second_row_heated_seats')),
      heatedSteeringWheel: cleanEnum(pick(cfg, 'heatedSteeringWheel', 'heated_steering_wheel')),
    },
    range: {
      estimatedRangeKm,
      estimatedRangeMi,
      epaRangeKm,
      epaRangeMi,
      unavailableRangeKm,
      unavailableRangeMi,
      fullEstimatedRangeMi,
      fullEpaRangeMi,
      impliedMiPerKwh,
      rangeProjectionRaw: rangeProjRaw || null,
      rangeProjectionExtras,
    },
    battery: {
      chargePercent: chargePercent !== null ? Math.floor(chargePercent * 100) / 100 : null,
      kwhr: kwhr !== null ? Number(kwhr.toFixed(2)) : null,
      capacityKwhr: capacityKwhr !== null ? Number(capacityKwhr.toFixed(2)) : null,
      healthLevel: bmsSentinel ? null : clampPct(toNum(pick(bat, 'batteryHealthLevel', 'battery_health_level')), 0, 100),
      healthWarning: cleanEnum(pick(bat, 'batteryHealth', 'battery_health')),
      lowChargeWarning: cleanEnum(pick(bat, 'lowChargeLevel', 'low_charge_level')),
      criticalChargeWarning: cleanEnum(pick(bat, 'criticalChargeLevel', 'critical_charge_level')),
      unavailableChargePercent: bmsSentinel ? null : clampPct(toNum(pick(bat, 'unavailableChargePercent', 'unavailable_charge_percent')), 0, 100),
      preconditioningStatus: cleanEnum(pick(bat, 'batteryPreconStatus', 'preconditioning_status', 'preconditioningStatus')),
      preconditioningTimeRemaining: preconTimeRemaining,
      cellType: cleanEnum(pick(bat, 'batteryCellType', 'battery_cell_type')),
      packType: cleanEnum(pick(bat, 'batteryPackType', 'battery_pack_type')),
      maxCellTemp,
      minCellTemp,
      coldBattery,
      bmuVersion: [
        pick(bat, 'bmuSoftwareVersionMajor', 'bmu_software_version_major'),
        pick(bat, 'bmuSoftwareVersionMinor', 'bmu_software_version_minor'),
        pick(bat, 'bmuSoftwareVersionMicro', 'bmu_software_version_micro'),
      ].every((x) => x !== undefined && x !== null)
        ? `${pick(bat, 'bmuSoftwareVersionMajor', 'bmu_software_version_major')}.${pick(bat, 'bmuSoftwareVersionMinor', 'bmu_software_version_minor')}.${pick(bat, 'bmuSoftwareVersionMicro', 'bmu_software_version_micro')}`
        : null,
    },
    charging: {
      state: cleanEnum(pick(chg, 'chargeState', 'charge_state')),
      energyType: cleanEnum(pick(chg, 'energyType', 'energy_type')),
      sessionMi: validRange(toNum(pick(chg, 'chargeSessionMi', 'charge_session_mi')), 0, 1000),
      sessionKwh: validRange(toNum(pick(chg, 'chargeSessionKwh', 'charge_session_kwh')), 0, 250),
      minutesRemaining: sessionMinutesRemaining,
      limitPercent: (() => {
        const raw =
          clampPct(toNum(pick(chg, 'chargeLimitPercent', 'charge_limit_percent', 'chargeLimitPct')), 50, 100) ??
          clampPct(toNum(pick(chg, 'mobileChargingTargetSoeRequest', 'mobile_charging_target_soe_request')), 50, 100);
        return raw !== null ? Math.round(raw) : null;
      })(),
      cableLock: cleanEnum(pick(chg, 'cableLock', 'cable_lock')),
      rateKw: validRange(toNum(pick(chg, 'chargeRateKwhPrecise', 'charge_rate_kwh_precise')), 0, 500),
      rateMph: validRange(toNum(pick(chg, 'chargeRateMphPrecise', 'charge_rate_mph_precise')), 0, 2500),
      portPowerKw: validRange(toNum(pick(chg, 'portPower', 'port_power')), 0, 500),
      scheduledState: cleanEnum(pick(chg, 'scheduledChargeStatus', 'scheduledCharge', 'scheduled_charge', 'chargeScheduledStatus')),
      activeAcCurrentLimit: validRange(toNum(pick(chg, 'activeSessionAcCurrentLimit', 'active_session_ac_current_limit')), 1, 100),
      energyAcCurrentLimit: validRange(toNum(pick(chg, 'energyAcCurrentLimit', 'energy_ac_current_limit')), 1, 100),
      requestedAcCurrentLimit: validRange(toNum(pick(mobileReq, 'acCurrentLimitReq', 'ac_current_limit_req')), 1, 100),
      eaPncStatus: cleanEnum(pick(chg, 'eaPncStatus', 'ea_pnc_status')),
      dischargeSoeLimit: validRange(toNum(pick(chg, 'dischargeSoeLimit', 'discharge_soe_limit')), 0, 100),
    },
    cabin: {
      interiorTemp: normalizeTempC(pick(cabin, 'interiorTemp', 'interior_temp')),
      exteriorTemp: normalizeTempC(exteriorTempRaw),
      exteriorTempGlitch,
    },
    hvac: {
      power: cleanEnum(pick(hvac, 'powerMode', 'power', 'hvacPower')),
      defrost: cleanEnum(pick(hvac, 'defrost')),
      preconditionStatus: cleanEnum(pick(hvac, 'preconditionStatus', 'precondition_status')),
      keepClimateStatus: cleanEnum(pick(hvac, 'keepClimateStatus', 'keep_climate_status')),
      keepClimateCondition: cleanEnum(pick(hvac, 'keepClimateCondition', 'keep_climate_condition')),
      maxAcStatus: cleanEnum(pick(hvac, 'maxAcStatus', 'max_ac_status')),
      syncSet: cleanEnum(pick(hvac, 'syncSet', 'sync_set')),
      hvacLimited: cleanEnum(pick(hvac, 'hvacLimited', 'hvac_limited')),
      rearWindowHeating: cleanEnum(pick(hvac, 'rearWindowHeatingStatus', 'rear_window_heating_status')),
      setTemp: normalizeTempC(
        validRange(
          toNum(pick(hvac, 'frontLeftSetTemp', 'frontLeftSetTemperature', 'front_left_set_temperature', 'setTemperature', 'targetTemperature')),
          10,
          35
        )
      ),
      steeringHeater: cleanEnum(pick(hvac, 'steeringHeaterStatus', 'frontLeftHeatedSteeringWheelStatus', 'steering_heater', 'steeringHeater')),
      steeringHeaterLevel: cleanEnum(pick(hvac, 'steeringHeaterLevelStatus', 'steeringWheelHeaterLevel', 'steering_wheel_heater_level', 'steeringHeaterLevel', 'steering_heater_level')),
      creatureComfort: cleanEnum(pick(hvac, 'creatureComfortMode', 'creature_comfort_mode')),
      seats: {
        driverHeatBack: cleanEnum(pick(seatClimate, 'driverHeatBackrestZone1', 'driver_heat_backrest_zone1')),
        driverHeatCushion: cleanEnum(pick(seatClimate, 'driverHeatCushionZone2', 'driver_heat_cushion_zone2')),
        driverVentBack: cleanEnum(pick(seatClimate, 'driverVentBackrest', 'driver_vent_backrest')),
        driverVentCushion: cleanEnum(pick(seatClimate, 'driverVentCushion', 'driver_vent_cushion')),
        passengerHeatBack: cleanEnum(pick(seatClimate, 'frontPassengerHeatBackrestZone1', 'front_passenger_heat_backrest_zone1')),
        passengerHeatCushion: cleanEnum(pick(seatClimate, 'frontPassengerHeatCushionZone2', 'front_passenger_heat_cushion_zone2')),
        passengerVentBack: cleanEnum(pick(seatClimate, 'frontPassengerVentBackrest', 'front_passenger_vent_backrest')),
        passengerVentCushion: cleanEnum(pick(seatClimate, 'frontPassengerVentCushion', 'front_passenger_vent_cushion')),
        rearLeftHeat: cleanEnum(pick(seatClimate, 'rearPassengerHeatLeft', 'rear_passenger_heat_left')),
        rearCenterHeat: cleanEnum(pick(seatClimate, 'rearPassengerHeatCenter', 'rear_passenger_heat_center')),
        rearRightHeat: cleanEnum(pick(seatClimate, 'rearPassengerHeatRight', 'rear_passenger_heat_right')),
      },
    },
    body: {
      doorLocks: cleanEnum(pick(body, 'doorLocks', 'door_locks')),
      frontCargo: cleanEnum(pick(body, 'frontCargo', 'front_cargo')),
      rearCargo: cleanEnum(pick(body, 'rearCargo', 'rear_cargo')),
      frontLeftDoor: cleanEnum(pick(body, 'frontLeftDoor', 'front_left_door')),
      frontRightDoor: cleanEnum(pick(body, 'frontRightDoor', 'front_right_door')),
      rearLeftDoor: cleanEnum(pick(body, 'rearLeftDoor', 'rear_left_door')),
      rearRightDoor: cleanEnum(pick(body, 'rearRightDoor', 'rear_right_door')),
      chargePort: cleanEnum(pick(body, 'chargePortState', 'charge_port', 'chargePort')),
      walkawayLock: cleanEnum(pick(body, 'walkawayLockSts', 'walkaway_lock', 'walkawayLock')),
      keyfobBattery: cleanEnum(pick(body, 'keyfobBatteryStatus', 'keyfob_battery_status')),
      allWindows: cleanEnum(pick(body, 'allWindowPosition', 'all_window_position')),
      windows: {
        leftFront: cleanEnum(pick(windows, 'leftFront', 'left_front')),
        leftRear: cleanEnum(pick(windows, 'leftRear', 'left_rear')),
        rightFront: cleanEnum(pick(windows, 'rightFront', 'right_front')),
        rightRear: cleanEnum(pick(windows, 'rightRear', 'right_rear')),
      },
      mirrorFold: cleanEnum(pick(body, 'mirrorFoldState', 'mirror_fold_state')),
      rideHeight: cleanEnum(pick(body, 'rideHeightStatus', 'ride_height_status', 'rideHeight')),
      airSuspensionLevel: cleanEnum(pick(body, 'airSuspensionLevelStatus', 'air_suspension_level_status')),
    },
    chassis: {
      odometerKm,
      odometerMi,
      softwareVersion: pick(chassis, 'softwareVersion', 'software_version') || '',
      headlights: cleanEnum(pick(chassis, 'headlightState', 'headlights')),
      speed: toNum(pick(chassis, 'speed')),
      tires: {
        fl: {
          pressure: normalizeTireBar(pick(chassis, 'frontLeftTirePressBar', 'front_left_tire_pressure_bar')),
          hardWarn: cleanEnum(pick(chassis, 'hardWarnLeftFront', 'hard_warn_left_front')),
          softWarn: cleanEnum(pick(chassis, 'softWarnLeftFront', 'soft_warn_left_front')),
        },
        fr: {
          pressure: normalizeTireBar(pick(chassis, 'frontRightTirePressBar', 'front_right_tire_pressure_bar')),
          hardWarn: cleanEnum(pick(chassis, 'hardWarnRightFront', 'hard_warn_right_front')),
          softWarn: cleanEnum(pick(chassis, 'softWarnRightFront', 'soft_warn_right_front')),
        },
        rl: {
          pressure: normalizeTireBar(pick(chassis, 'rearLeftTirePressBar', 'rear_left_tire_pressure_bar')),
          hardWarn: cleanEnum(pick(chassis, 'hardWarnLeftRear', 'hard_warn_left_rear')),
          softWarn: cleanEnum(pick(chassis, 'softWarnLeftRear', 'soft_warn_left_rear')),
        },
        rr: {
          pressure: normalizeTireBar(pick(chassis, 'rearRightTirePressBar', 'rear_right_tire_pressure_bar')),
          hardWarn: cleanEnum(pick(chassis, 'hardWarnRightRear', 'hard_warn_right_rear')),
          softWarn: cleanEnum(pick(chassis, 'softWarnRightRear', 'soft_warn_right_rear')),
        },
      },
    },
    gps: {
      latitude: toNum(pick(gpsLoc, 'latitude')),
      longitude: toNum(pick(gpsLoc, 'longitude')),
      elevationM: toNum(pick(gps, 'elevation')),
      heading: toNum(pick(gps, 'headingPrecise', 'heading_precise')),
      positionTime: toNum(pick(gps, 'positionTime', 'positiontime', 'position_time')),
    },
    sentry: {
      enablement: cleanEnum(pick(sentry, 'enablementState', 'enablement_state')),
      threatLevel: cleanEnum(pick(sentry, 'threatLevel', 'threat_level')),
      usbDriveStatus: cleanEnum(pick(sentry, 'usbDriveStatus', 'usb_drive_status')),
      enhancedDeterrence: cleanEnum(pick(sentry, 'enhancedDeterrenceState', 'enhanced_deterrence_state')),
      rangeCostPerDay: toNum(pick(sentry, 'rangeCostPerDay', 'range_cost_per_day')),
      remoteAlarm: cleanEnum(pick(sentry, 'remoteAlarmState', 'remote_alarm_state')),
      isActive: Boolean(pick(sentryActive, 'isActive', 'is_active')),
      inactiveReasons: Object.entries(sentryActive)
        .filter(([k, v]) => k.toLowerCase().includes('inactive') && v === true)
        .map(([k]) => k.replace(/^inactive_?reason_?/i, '').replace(/([A-Z])/g, ' $1').replace(/_/g, ' ').trim()),
    },
    softwareUpdate: {
      versionAvailable: pick(sw, 'versionAvailable', 'version_available') || '',
      installDurationMinutes: toNum(pick(sw, 'installDurationMinutes', 'install_duration_minutes')),
      percentComplete: toNum(pick(sw, 'percentComplete', 'percent_complete')),
      state: cleanEnum(pick(sw, 'updateState', 'state')),
      availability: cleanEnum(pick(sw, 'updateAvailable', 'update_available')),
      downloadStatus: cleanEnum(pick(sw, 'downloadStatus', 'download_status')),
      scheduledStartTimeSec: toNum(pick(sw, 'scheduledStartTimeSec', 'scheduled_start_time_sec')),
    },
    system: {
      powerState: powerStateRaw,
      gearPosition: cleanEnum(pick(st, 'gearPosition', 'gear_position')),
      driveMode: cleanEnum(pick(st, 'driveMode', 'drive_mode')),
      alarmStatus: cleanEnum(pick(alarm, 'alarmStatus', 'status')),
      alarmMode: cleanEnum(pick(alarm, 'alarmMode', 'mode')),
      cloudConnection: cleanEnum(pick(st, 'cloudConnectionState', 'cloudConnection', 'cloud_connection')),
      keylessDriving: cleanEnum(pick(st, 'keylessDrivingState', 'keylessDriving', 'keyless_driving')),
      lowPowerMode: cleanEnum(pick(st, 'lowPowerModeStatus', 'low_power_mode_status')),
      lteStatus: cleanEnum(pick(tcuNet, 'lteStatus', 'lte_status')),
      lteType: cleanEnum(pick(tcuNet, 'lteType', 'lte_type')),
      tcuSoftwareVersion: pick(tcu, 'softwareVersion', 'software_version') || '',
      lastUpdatedMs,
    },
    rawRedacted: redactRawData(raw),
  };
}

async function lucidLogin({ username, password, region = 'us' }) {
  const domain = getRegionDomain(region);
  const deviceId = crypto.createHash('sha256').update(username.toLowerCase()).digest('hex').slice(0, 16);

  const payload = {
    username,
    password,
    os: 1,
    notification_channel_type: 1,
    notification_device_token: deviceId,
    locale: 'en_US',
    device_id: deviceId,
    client_name: 'lucid-gravity-web/1.0.0',
  };

  const resp = await fetch(`https://${domain}/v1/login`, {
    method: 'POST',
    headers: {
      'content-type': 'application/json',
      'user-agent': 'python-lucidmotors/1.5.0',
    },
    body: JSON.stringify(payload),
    signal: AbortSignal.timeout(20000),
  });

  const text = await resp.text();
  let json;
  try {
    json = JSON.parse(text);
  } catch {
    throw new Error(`Lucid API returned unexpected response (HTTP ${resp.status})`);
  }

  if (!resp.ok) {
    const msg = json.message || json.error || `Login failed (HTTP ${resp.status})`;
    const err = new Error(msg);
    err.statusCode = resp.status === 401 || resp.status === 403 ? 401 : 502;
    throw err;
  }

  const sess = json.sessionInfo || {};
  const idToken = sess.idToken || sess.jwtToken || '';
  const refreshToken = sess.refreshToken || '';
  const gigyaJwt = sess.gigyaJwt || '';
  const jwtExp = getJwtExpirySec(idToken);
  const expiryTimeSec = jwtExp || Math.floor(Number(sess.expiryTimeSec) || Date.now() / 1000 + 300);

  const vehiclesRaw = Array.isArray(json.userVehicleData) ? json.userVehicleData : [];
  const vehicles = vehiclesRaw.map(normalizeVehicle);

  const profile = json.userProfile || {};
  return {
    region,
    session: {
      idToken,
      refreshToken,
      gigyaJwt,
      expiryTimeSec,
    },
    userProfile: {
      firstName: profile.firstName || '',
      lastName: profile.lastName || '',
      email: profile.email || username,
      photoUrl: profile.photoUrl || '',
    },
    vehicles,
    rawRedacted: redactRawData(json),
  };
}

async function refreshSession({ refreshToken, region = 'us' }) {
  if (!refreshToken) {
    const err = new Error('Missing refresh token. Please sign in again.');
    err.statusCode = 401;
    throw err;
  }
  const clients = createClients(region);
  try {
    const reply = await grpcCallWithBackoff(
      clients.login,
      'GetNewJWTToken',
      { refresh_token: refreshToken },
      null,
      3
    );
    const info = reply.session_info || {};
    const idToken = info.id_token || '';
    const jwtExp = getJwtExpirySec(idToken);
    const expiryTimeSec = jwtExp || Math.floor(Number(info.expiry_time_sec) || Date.now() / 1000 + 300);
    return {
      idToken,
      refreshToken: info.refresh_token || refreshToken,
      gigyaJwt: info.gigya_jwt || '',
      expiryTimeSec,
    };
  } catch (err) {
    const wrapped = new Error(err.details || err.message || 'Session refresh failed');
    wrapped.statusCode = err.code === grpc.status.UNAUTHENTICATED ? 401 : 502;
    throw wrapped;
  } finally {
    clients.closeAll();
  }
}

async function ensureFreshSession({ idToken, refreshToken, expiryTimeSec, region = 'us' }) {
  const nowSec = Math.floor(Date.now() / 1000);
  const effectiveExp = expiryTimeSec || getJwtExpirySec(idToken);
  if (idToken && effectiveExp > nowSec + 55) {
    return {
      idToken,
      refreshToken,
      expiryTimeSec: effectiveExp,
      refreshed: false,
    };
  }
  if (!refreshToken) {
    if (idToken) {
      return { idToken, refreshToken: '', expiryTimeSec: effectiveExp, refreshed: false };
    }
    const err = new Error('Session expired. Please sign in again.');
    err.statusCode = 401;
    throw err;
  }
  const next = await refreshSession({ refreshToken, region });
  return { ...next, refreshed: true };
}

async function fetchVehicles({ idToken, refreshToken, expiryTimeSec, region = 'us' }) {
  let sess = await ensureFreshSession({ idToken, refreshToken, expiryTimeSec, region });
  const domain = getRegionDomain(region);

  const attemptRest = async (token) => {
    const resp = await fetch(`https://${domain}/v1/user_vehicles`, {
      method: 'GET',
      headers: {
        authorization: `Bearer ${token}`,
        'user-agent': 'python-lucidmotors/1.5.0',
      },
      signal: AbortSignal.timeout(20000),
    });
    const text = await resp.text();
    let json = null;
    try {
      json = JSON.parse(text);
    } catch {
      json = null;
    }
    return { status: resp.status, ok: resp.ok, json };
  };

  let res = await attemptRest(sess.idToken);
  if (res.status === 401 && sess.refreshToken && !sess.refreshed) {
    sess = { ...(await refreshSession({ refreshToken: sess.refreshToken, region })), refreshed: true };
    res = await attemptRest(sess.idToken);
  }

  if (res.ok && res.json && Array.isArray(res.json.userVehicleData)) {
    return {
      session: {
        idToken: sess.idToken,
        refreshToken: sess.refreshToken,
        expiryTimeSec: sess.expiryTimeSec,
      },
      vehicles: res.json.userVehicleData.map(normalizeVehicle),
      rawRedacted: redactRawData(res.json),
      source: 'rest',
    };
  }

  // Fallback to gRPC GetUserVehicles
  const clients = createClients(region);
  try {
    const reply = await grpcCallWithBackoff(
      clients.login,
      'GetUserVehicles',
      {},
      buildAuthMetadata(sess.idToken),
      3
    );
    const list = Array.isArray(reply.user_vehicle_data) ? reply.user_vehicle_data : [];
    return {
      session: {
        idToken: sess.idToken,
        refreshToken: sess.refreshToken,
        expiryTimeSec: sess.expiryTimeSec,
      },
      vehicles: list.map(normalizeVehicle),
      rawRedacted: redactRawData(reply),
      source: 'grpc',
    };
  } catch (err) {
    const wrapped = new Error(err.details || err.message || 'Failed to refresh vehicles');
    wrapped.statusCode = err.code === grpc.status.UNAUTHENTICATED ? 401 : 502;
    throw wrapped;
  } finally {
    clients.closeAll();
  }
}

async function runWithGrpcAuth({ idToken, refreshToken, expiryTimeSec, region = 'us' }, fn) {
  let sess = await ensureFreshSession({ idToken, refreshToken, expiryTimeSec, region });
  const clients = createClients(region);
  try {
    try {
      const data = await fn(clients, buildAuthMetadata(sess.idToken));
      return {
        data,
        session: {
          idToken: sess.idToken,
          refreshToken: sess.refreshToken,
          expiryTimeSec: sess.expiryTimeSec,
        },
      };
    } catch (err) {
      if (err && err.code === grpc.status.UNAUTHENTICATED && sess.refreshToken && !sess.refreshed) {
        sess = { ...(await refreshSession({ refreshToken: sess.refreshToken, region })), refreshed: true };
        const data = await fn(clients, buildAuthMetadata(sess.idToken));
        return {
          data,
          session: {
            idToken: sess.idToken,
            refreshToken: sess.refreshToken,
            expiryTimeSec: sess.expiryTimeSec,
          },
        };
      }
      throw err;
    }
  } catch (err) {
    const wrapped = new Error(err.details || err.message || 'Vehicle command failed');
    wrapped.statusCode =
      err.code === grpc.status.UNAUTHENTICATED
        ? 401
        : err.code === grpc.status.INVALID_ARGUMENT
          ? 400
          : 502;
    throw wrapped;
  } finally {
    clients.closeAll();
  }
}

const SEAT_MODE_MAP = {
  off: 2,
  low: 3,
  medium: 4,
  med: 4,
  high: 5,
};

const RIDE_HEIGHT_MAP = {
  lowest: 2,
  low: 3,
  standard: 4,
  high: 5,
  highest: 6,
};

const DEFAULT_CLIMATE_TEMP_C = ((72 - 32) * 5) / 9; // 72°F -> 22.2222...°C

function isSleepingPowerState(power) {
  const s = String(power ?? '').toUpperCase().trim();
  if (!s || s === '0' || s === 'UNKNOWN' || s === 'POWER_STATE_UNKNOWN') return true;
  if (s.includes('SLEEP_CHARGE') || s.includes('LIVE_CHARGE')) return false;
  return (
    s === 'SLEEP' ||
    s === 'POWER_STATE_SLEEP' ||
    s === '1' ||
    s === 'SLEEP_UPDATE' ||
    s === 'POWER_STATE_SLEEP_UPDATE' ||
    s === '8' ||
    s === '12' ||
    s === 'POWER_STATE_12' ||
    s === '13' ||
    s === 'POWER_STATE_13'
  );
}

async function executeCommand({ idToken, refreshToken, expiryTimeSec, region = 'us', vehicleId, command, params = {}, autoWake = false }) {
  if (!vehicleId) {
    const err = new Error('Missing vehicleId');
    err.statusCode = 400;
    throw err;
  }

  return runWithGrpcAuth({ idToken, refreshToken, expiryTimeSec, region }, async (clients, md) => {
    if (autoWake && command !== 'wakeup') {
      let shouldWake = true;
      try {
        // GetVehicleState is fast, unthrottled, and does not wake the car
        const vs = await grpcCall(clients.vehicle, 'GetVehicleState', { vehicle_id: vehicleId }, md);
        if (vs && vs.state && vs.state.power !== undefined && vs.state.power !== null) {
          shouldWake = isSleepingPowerState(vs.state.power);
        }
      } catch {
        // If state check fails, fall back to waking so the command still succeeds
        shouldWake = true;
      }
      if (shouldWake) {
        try {
          await grpcCall(clients.vehicle, 'WakeupVehicle', { vehicle_id: vehicleId }, md);
        } catch {
          // Proceed with command even if wake returns non-fatal error
        }
      }
    }

    switch (command) {
      case 'wakeup':
        return grpcCall(clients.vehicle, 'WakeupVehicle', { vehicle_id: vehicleId }, md);
      case 'lock':
        return grpcCall(clients.vehicle, 'DoorLocksControl', {
          vehicle_id: vehicleId,
          door_location: [1, 2, 3, 4],
          lock_state: 2,
        }, md);
      case 'unlock':
        return grpcCall(clients.vehicle, 'DoorLocksControl', {
          vehicle_id: vehicleId,
          door_location: [1, 2, 3, 4],
          lock_state: 1,
        }, md);
      case 'frunk_open':
        return grpcCall(clients.vehicle, 'FrontCargoControl', { vehicle_id: vehicleId, closure_state: 1 }, md);
      case 'frunk_close':
        return grpcCall(clients.vehicle, 'FrontCargoControl', { vehicle_id: vehicleId, closure_state: 2 }, md);
      case 'trunk_open':
        return grpcCall(clients.vehicle, 'RearCargoControl', { vehicle_id: vehicleId, closure_state: 1 }, md);
      case 'trunk_close':
        return grpcCall(clients.vehicle, 'RearCargoControl', { vehicle_id: vehicleId, closure_state: 2 }, md);
      case 'charge_port_open':
        return grpcCall(clients.vehicle, 'ControlChargePort', { vehicle_id: vehicleId, closure_state: 1 }, md);
      case 'charge_port_close':
        return grpcCall(clients.vehicle, 'ControlChargePort', { vehicle_id: vehicleId, closure_state: 2 }, md);
      case 'windows_vent':
        return grpcCall(clients.vehicle, 'AllWindowControl', { vehicle_id: vehicleId, state: 3 }, md);
      case 'windows_open':
        return grpcCall(clients.vehicle, 'AllWindowControl', { vehicle_id: vehicleId, state: 4 }, md);
      case 'windows_close':
        return grpcCall(clients.vehicle, 'AllWindowControl', { vehicle_id: vehicleId, state: 2 }, md);
      case 'lights_flash':
        return grpcCall(clients.vehicle, 'LightsControl', { vehicle_id: vehicleId, action: 1 }, md);
      case 'lights_on':
        return grpcCall(clients.vehicle, 'LightsControl', { vehicle_id: vehicleId, action: 2 }, md);
      case 'lights_off':
        return grpcCall(clients.vehicle, 'LightsControl', { vehicle_id: vehicleId, action: 3 }, md);
      case 'honk':
        return grpcCall(clients.vehicle, 'HonkHorn', { vehicle_id: vehicleId }, md);
      case 'climate_on': {
        const tempC = Math.min(30, Math.max(15, Number(params.tempC ?? DEFAULT_CLIMATE_TEMP_C)));
        return grpcCall(clients.vehicle, 'SetCabinTemperature', {
          vehicle_id: vehicleId,
          temperature: tempC,
          state: 3, // HVAC_PRECONDITION
        }, md);
      }
      case 'climate_keep': {
        const tempC = Math.min(30, Math.max(15, Number(params.tempC ?? DEFAULT_CLIMATE_TEMP_C)));
        return grpcCall(clients.vehicle, 'SetCabinTemperature', {
          vehicle_id: vehicleId,
          temperature: tempC,
          state: 6, // HVAC_KEEP_TEMP
        }, md);
      }
      case 'climate_off':
        return grpcCall(clients.vehicle, 'SetCabinTemperature', {
          vehicle_id: vehicleId,
          temperature: 0.0,
          state: 2, // HVAC_OFF
        }, md);
      case 'defrost_on':
        return grpcCall(clients.vehicle, 'HvacDefrostControl', { vehicle_id: vehicleId, hvac_defrost: 1 }, md);
      case 'defrost_off':
        return grpcCall(clients.vehicle, 'HvacDefrostControl', { vehicle_id: vehicleId, hvac_defrost: 2 }, md);
      case 'max_ac_on':
        return grpcCall(clients.vehicle, 'SetMaxAC', { vehicle_id: vehicleId, state: 2 }, md);
      case 'max_ac_off':
        return grpcCall(clients.vehicle, 'SetMaxAC', { vehicle_id: vehicleId, state: 1 }, md);
      case 'creature_comfort_on':
        return grpcCall(clients.vehicle, 'SetCreatureComfortMode', { vehicle_id: vehicleId, mode: 2 }, md);
      case 'creature_comfort_off':
        return grpcCall(clients.vehicle, 'SetCreatureComfortMode', { vehicle_id: vehicleId, mode: 1 }, md);
      case 'steering_heater': {
        const lvl = Math.min(3, Math.max(0, Number(params.level ?? 0)));
        return grpcCall(clients.vehicle, 'SteeringWheelHeater', {
          vehicle_id: vehicleId,
          level: lvl + 1, // 1=OFF, 2=L1, 3=L2, 4=L3
        }, md);
      }
      case 'seat_climate': {
        const req = { vehicle_id: vehicleId };
        const mapVal = (v) => SEAT_MODE_MAP[String(v || '').toLowerCase()] || 0;
        if (params.driverHeat !== undefined) {
          const m = mapVal(params.driverHeat);
          req.driver_heat_backrest_zone1 = m;
          req.driver_heat_backrest_zone3 = m;
          req.driver_heat_cushion_zone2 = m;
          req.driver_heat_cushion_zone4 = m;
        }
        if (params.driverVent !== undefined) {
          const m = mapVal(params.driverVent);
          req.driver_vent_backrest = m;
          req.driver_vent_cushion = m;
        }
        if (params.passengerHeat !== undefined) {
          const m = mapVal(params.passengerHeat);
          req.front_passenger_heat_backrest_zone1 = m;
          req.front_passenger_heat_backrest_zone3 = m;
          req.front_passenger_heat_cushion_zone2 = m;
          req.front_passenger_heat_cushion_zone4 = m;
        }
        if (params.passengerVent !== undefined) {
          const m = mapVal(params.passengerVent);
          req.front_passenger_vent_backrest = m;
          req.front_passenger_vent_cushion = m;
        }
        if (params.rearLeftHeat !== undefined) req.rear_passenger_heat_left = mapVal(params.rearLeftHeat);
        if (params.rearCenterHeat !== undefined) req.rear_passenger_heat_center = mapVal(params.rearCenterHeat);
        if (params.rearRightHeat !== undefined) req.rear_passenger_heat_right = mapVal(params.rearRightHeat);
        return grpcCall(clients.vehicle, 'SeatClimateControl', req, md);
      }
      case 'battery_precon_on':
        return grpcCall(clients.vehicle, 'SetBatteryPrecon', { vehicle_id: vehicleId, status: 2 }, md);
      case 'battery_precon_off':
        return grpcCall(clients.vehicle, 'SetBatteryPrecon', { vehicle_id: vehicleId, status: 1 }, md);
      case 'charge_start':
        return grpcCall(clients.vehicle, 'ChargeControl', { vehicle_id: vehicleId, action: 1 }, md);
      case 'charge_stop':
        return grpcCall(clients.vehicle, 'ChargeControl', { vehicle_id: vehicleId, action: 2 }, md);
      case 'set_charge_limit': {
        const limit = Math.min(100, Math.max(50, Math.round(Number(params.limitPercent ?? 80))));
        return grpcCall(clients.vehicle, 'SetChargeLimit', { vehicle_id: vehicleId, limit_percent: limit }, md);
      }
      case 'set_ac_current_limit': {
        const amps = Math.min(80, Math.max(6, Math.round(Number(params.amps ?? 48))));
        return grpcCall(clients.vehicle, 'SetACCurrLimit', { vehicle_id: vehicleId, ac_curr_lim: amps }, md);
      }
      case 'set_charging_schedule':
        return grpcCall(clients.vehicle, 'UpdateChargingSchedule', {
          vehicle_id: vehicleId,
          schedule_on: Boolean(params.scheduleOn),
          start_time: String(params.startTime || '22:00'),
          end_time: String(params.endTime || '06:00'),
          weekday_on: Boolean(params.weekdayOn),
        }, md);
      case 'sentry_on':
        return grpcCall(clients.sentry, 'SetSentryMode', { vehicle_id: vehicleId, state: 1 }, md);
      case 'sentry_off':
        return grpcCall(clients.sentry, 'SetSentryMode', { vehicle_id: vehicleId, state: 2 }, md);
      case 'sentry_deterrence_on':
        return grpcCall(clients.sentry, 'SetEnhancedDeterrence', { vehicle_id: vehicleId, state: 1 }, md);
      case 'sentry_deterrence_off':
        return grpcCall(clients.sentry, 'SetEnhancedDeterrence', { vehicle_id: vehicleId, state: 2 }, md);
      case 'sentry_home_on':
        return grpcCall(clients.sentry, 'SetSentryModeAtHome', { vehicle_id: vehicleId, state: 1 }, md);
      case 'sentry_home_off':
        return grpcCall(clients.sentry, 'SetSentryModeAtHome', { vehicle_id: vehicleId, state: 2 }, md);
      case 'sentry_work_on':
        return grpcCall(clients.sentry, 'SetSentryModeAtWork', { vehicle_id: vehicleId, state: 1 }, md);
      case 'sentry_work_off':
        return grpcCall(clients.sentry, 'SetSentryModeAtWork', { vehicle_id: vehicleId, state: 2 }, md);
      case 'sentry_alarm_off':
        return grpcCall(clients.sentry, 'TurnOffSentryAlarm', { vehicle_id: vehicleId }, md);
      case 'keyless_driving_on':
        return grpcCall(clients.vehicle, 'KeylessDrivingAction', { vehicle_id: vehicleId, action: 1 }, md);
      case 'keyless_driving_off':
        return grpcCall(clients.vehicle, 'KeylessDrivingAction', { vehicle_id: vehicleId, action: 2 }, md);
      case 'ride_height': {
        const level = RIDE_HEIGHT_MAP[String(params.level || '').toLowerCase()];
        if (!level) {
          const err = new Error('Invalid ride height level');
          err.statusCode = 400;
          throw err;
        }
        return grpcCall(clients.vehicle, 'RideHeightControl', {
          vehicle_id: vehicleId,
          ride_height: level,
        }, md);
      }
      case 'share_trip': {
        const lat = Number(params.latitude);
        const lon = Number(params.longitude);
        if (!Number.isFinite(lat) || !Number.isFinite(lon)) {
          const err = new Error('Valid latitude and longitude are required');
          err.statusCode = 400;
          throw err;
        }
        const name = String(params.name || 'Shared Destination').slice(0, 120);
        const address = String(params.address || `${lat.toFixed(5)}, ${lon.toFixed(5)}`).slice(0, 200);
        return grpcCall(clients.trip, 'ShareTrip', {
          vehicle_id: vehicleId,
          trip: {
            trip_id: crypto.randomUUID(),
            destination_name: name,
            created_time_ms: String(Date.now()),
            sender: 'Lucid Companion',
            waypoints: [
              {
                latitude: lat,
                longitude: lon,
                address,
                waypoint_name: name,
                waypoint_type: 1,
              },
            ],
          },
        }, md);
      }
      default: {
        const err = new Error(`Unknown command: ${command}`);
        err.statusCode = 400;
        throw err;
      }
    }
  });
}

async function fetchExtras({ idToken, refreshToken, expiryTimeSec, region = 'us', vehicleId, vin, emaId, model, softwareVersion }) {
  return runWithGrpcAuth({ idToken, refreshToken, expiryTimeSec, region }, async (clients, md) => {
    const isGravity = String(model || '').toUpperCase().includes('GRAVITY');

    const [stateRes, otaRes, cdrsRes, releaseNotesRes, recallRes] = await Promise.allSettled([
      vehicleId
        ? grpcCall(clients.vehicle, 'GetVehicleState', { vehicle_id: vehicleId }, md)
        : Promise.resolve(null),
      vin
        ? grpcCall(clients.vehicle, 'GetOtaVersionHistory', { vin, offset: 0, limit: 25 }, md)
        : Promise.resolve(null),
      emaId
        ? grpcCall(clients.charging, 'GetCdrs', { ema_id: emaId, offset: 0, limit: 25 }, md)
        : Promise.resolve(null),
      vehicleId && vin && softwareVersion
        ? grpcCall(clients.vehicle, 'GetDocumentInfo', {
            vehicle_id: vehicleId,
            vin,
            version: softwareVersion,
            document_type: isGravity ? 6 : 1, // RELEASE_NOTES_GTY vs RELEASE_NOTES_PRE
          }, md)
        : Promise.resolve(null),
      vehicleId && vin && softwareVersion
        ? grpcCall(clients.vehicle, 'GetDocumentInfo', {
            vehicle_id: vehicleId,
            vin,
            version: softwareVersion,
            document_type: isGravity ? 10 : 9, // RECALL_NOTICE_GTY vs RECALL_NOTICE_AIR
          }, md)
        : Promise.resolve(null),
    ]);

    const schedule = stateRes.status === 'fulfilled' && stateRes.value ? stateRes.value.charging_schedule || null : null;
    const otaValues =
      otaRes.status === 'fulfilled' && otaRes.value && Array.isArray(otaRes.value.values)
        ? otaRes.value.values
            .filter((v) => v && v.version)
            .map((v) => ({ version: v.version, updateTime: v.updateTime || '' }))
        : [];
    const cdrs =
      cdrsRes.status === 'fulfilled' && cdrsRes.value && Array.isArray(cdrsRes.value.cdr)
        ? cdrsRes.value.cdr.map((c) => ({
            id: c.id || '',
            startTime: c.start_datetime ? c.start_datetime.seconds : null,
            stopTime: c.stop_datetime ? c.stop_datetime.seconds : null,
            totalEnergyKwh: toNum(c.total_energy),
            chargeTimeSec: toNum(c.charge_time),
            idleTimeSec: toNum(c.idle_time),
            locationName: c.location ? c.location.name || c.location.address || '' : '',
            locationCity: c.location ? c.location.city || '' : '',
          }))
        : [];

    const releaseNotesUrl =
      releaseNotesRes.status === 'fulfilled' && releaseNotesRes.value ? releaseNotesRes.value.url || '' : '';
    const recallNoticeUrl =
      recallRes.status === 'fulfilled' && recallRes.value ? recallRes.value.url || '' : '';

    return {
      chargingSchedule: schedule,
      otaHistory: otaValues,
      chargingRecords: cdrs,
      documents: {
        releaseNotesUrl,
        recallNoticeUrl,
      },
    };
  });
}

module.exports = {
  REGIONS,
  lucidLogin,
  refreshSession,
  fetchVehicles,
  executeCommand,
  fetchExtras,
  normalizeVehicle,
};
