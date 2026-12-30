'use strict';

(function () {
  const KM_TO_MI = 0.6213711922;
  const STORAGE_KEYS = {
    session: 'lucid_gravity_session_v1',
    prefs: 'lucid_gravity_prefs_v1',
    snapshots: 'lucid_gravity_snapshots_v1',
    favTrips: 'lucid_gravity_fav_trips_v1',
    trustedClosures: 'lucid_gravity_trusted_closures_v1',
  };

  const DEFAULT_TEMP_C = ((72 - 32) * 5) / 9; // 72°F -> 22.2222...°C

  const state = {
    demo: false,
    region: 'us',
    session: null, // { idToken, refreshToken, expiryTimeSec }
    userProfile: null,
    vehicles: [],
    selectedVehicleIndex: 0,
    extras: null,
    rawRedacted: null,
    vinRevealed: false,
    targetTempC: DEFAULT_TEMP_C, // 72 F (unrounded °C)
    targetTempEditedAt: 0,
    tempCommitTimer: null,
    autoRefreshTimer: null,
    autoRefreshMode: null, // null | 'climate' | 'normal'
    lastOpenRefreshAt: 0,
    lastOpenWakeAt: 0,
    openRefreshInFlight: false,
    wakeSettleTimers: [],
    prefs: {
      unit: 'mi', // 'mi' | 'km'
      autoRefresh: false,
      autoWake: true,
      wakeOnOpen: true,
      customApiUrl: '',
      paintColor: 'auto',
      appearance: 'auto',
      theme: 'system',
    },
  };

  const DEMO_VEHICLE = {
    vehicleId: 'demo-gravity-gt',
    accessLevel: 'PRIMARY_OWNER',
    config: {
      vin: '50EAG1GA7SA000412',
      model: 'GRAVITY',
      variant: 'GRAND_TOURING',
      nickname: 'Gravity GT',
      paintColor: 'ABYSS_BLACK',
      interior: 'TAHOE',
      wheels: 'ORION',
      look: 'STEALTH',
      roof: 'GLASS_CANOPY',
      rearSeatConfig: 'REAR_SEAT_CONFIG_7_SEAT',
      batteryType: 'BATTERY_TYPE_22',
      edition: 'EDITION_STANDARD',
      frunkStrut: 'POWER_STRUT',
      emaId: 'USLCDDEMO0001',
      countryCode: 'US',
    },
    range: {
      estimatedRangeKm: 492.4,
      estimatedRangeMi: 306.0,
      epaRangeKm: 550.4,
      epaRangeMi: 342.0,
      unavailableRangeKm: 0,
      unavailableRangeMi: 0,
      fullEstimatedRangeMi: 392,
      fullEpaRangeMi: 438,
      impliedMiPerKwh: 3.29,
      rangeProjectionRaw: {
        estimatedRange: 492.4,
        estimatedRangeMin: 461.0,
        estimatedRangeMax: 528.2,
      },
      rangeProjectionExtras: {
        estimatedRange: 492.4,
        estimatedRangeMin: 461.0,
        estimatedRangeMax: 528.2,
      },
    },
    battery: {
      chargePercent: 78.0,
      kwhr: 93.1,
      capacityKwhr: 119.4,
      healthLevel: 99.6,
      healthWarning: 'WARNING_OFF',
      lowChargeWarning: 'WARNING_OFF',
      criticalChargeWarning: 'WARNING_OFF',
      unavailableChargePercent: 0,
      preconditioningStatus: 'BATTERY_PRECON_OFF',
      preconditioningTimeRemaining: null,
      cellType: 'BATTERY_CELL_TYPE_PANA_2170M',
      packType: 'BATTERY_PACK_TYPE_UNKNOWN',
      maxCellTemp: { c: 22.5, f: 72.5 },
      minCellTemp: { c: 20.8, f: 69.4 },
      coldBattery: false,
      bmuVersion: '3.4.12',
    },
    charging: {
      state: 'NOT_CONNECTED',
      energyType: 'AC',
      sessionMi: 0,
      sessionKwh: 0,
      minutesRemaining: null,
      limitPercent: 80,
      cableLock: 'UNLOCKED',
      rateKw: 0,
      rateMph: 0,
      portPowerKw: 0,
      scheduledState: 'SCHEDULED_CHARGE_OFF',
      activeAcCurrentLimit: 48,
      energyAcCurrentLimit: 48,
      requestedAcCurrentLimit: 48,
      eaPncStatus: 'EA_PNC_STATUS_ENABLE',
    },
    cabin: {
      interiorTemp: { c: 20.6, f: 69.1 },
      exteriorTemp: { c: 13.3, f: 55.9 },
      exteriorTempGlitch: false,
    },
    hvac: {
      power: 'HVAC_OFF',
      defrost: 'DEFROST_OFF',
      preconditionStatus: 'HVAC_PRECONDITION_STATUS_NOT_ACTIVE_PRECONDITION',
      keepClimateStatus: 'KEEP_CLIMATE_STATUS_INACTIVE',
      maxAcStatus: 'MAX_AC_STATE_OFF',
      steeringHeater: 'STEERING_HEATER_STATUS_OFF',
      steeringHeaterLevel: 'STEERING_WHEEL_HEATER_LEVEL_OFF',
      creatureComfort: 'CREATURE_COMFORT_MODE_OFF',
      seats: {
        driverHeatBack: 'SEAT_CLIMATE_MODE_OFF',
        driverVentBack: 'SEAT_CLIMATE_MODE_OFF',
        passengerHeatBack: 'SEAT_CLIMATE_MODE_OFF',
        passengerVentBack: 'SEAT_CLIMATE_MODE_OFF',
        rearLeftHeat: 'SEAT_CLIMATE_MODE_OFF',
        rearCenterHeat: 'SEAT_CLIMATE_MODE_OFF',
        rearRightHeat: 'SEAT_CLIMATE_MODE_OFF',
      },
    },
    body: {
      doorLocks: 'LOCKED',
      frontCargo: 'CLOSED',
      rearCargo: 'CLOSED',
      frontLeftDoor: 'CLOSED',
      frontRightDoor: 'CLOSED',
      rearLeftDoor: 'CLOSED',
      rearRightDoor: 'CLOSED',
      chargePort: 'CLOSED',
      walkawayLock: 'WALKAWAY_ACTIVE',
      keyfobBattery: 'KEYFOB_BATTERY_STATUS_SUFFICIENT',
      allWindows: 'ALL_WINDOW_POSITION_CLOSED',
      windows: {},
      mirrorFold: 'MIRROR_FOLD_STATE_FOLDED_IN',
      rideHeight: 'RIDE_HEIGHT_STATUS_STANDARD',
      airSuspensionLevel: 'AIR_SUSPENSION_LEVEL_STATUS_IDLE',
    },
    chassis: {
      odometerKm: 5218.6,
      odometerMi: 3242.7,
      softwareVersion: '3.2.14',
      headlights: 'LIGHTS_OFF',
      tires: {
        fl: { pressure: { bar: 2.9, psi: 42.1 }, hardWarn: 'WARNING_OFF', softWarn: 'WARNING_OFF' },
        fr: { pressure: { bar: 2.9, psi: 42.0 }, hardWarn: 'WARNING_OFF', softWarn: 'WARNING_OFF' },
        rl: { pressure: { bar: 3.1, psi: 44.9 }, hardWarn: 'WARNING_OFF', softWarn: 'WARNING_OFF' },
        rr: { pressure: { bar: 3.1, psi: 45.0 }, hardWarn: 'WARNING_OFF', softWarn: 'WARNING_OFF' },
      },
    },
    gps: {
      latitude: 37.5485,
      longitude: -122.0586,
      elevationM: 18,
      heading: 214.5,
      positionTime: Math.floor(Date.now() / 1000) - 90,
    },
    sentry: {
      enablement: 'SENTRY_STATE_ENABLED',
      threatLevel: 'SENTRY_THREAT_NO_THREAT',
      usbDriveStatus: 'SENTRY_USB_DRIVE_CONNECTED',
      enhancedDeterrence: 'ENHANCED_DETERRENCE_ENABLED',
      rangeCostPerDay: 9,
      remoteAlarm: 'SENTRY_REMOTE_ALARM_OFF',
      isActive: true,
      inactiveReasons: [],
    },
    softwareUpdate: {
      versionAvailable: '',
      availability: 'UPDATE_AVAILABILITY_UNKNOWN',
    },
    system: {
      powerState: 'POWER_STATE_SLEEP',
      gearPosition: 'GEAR_PARK',
      driveMode: 'DRIVE_MODE_SMOOTH',
      alarmStatus: 'ALARM_STATUS_ARMED',
      alarmMode: 'ALARM_MODE_ON',
      cloudConnection: 'CLOUD_CONNECTION_CONNECTED',
      keylessDriving: 'KEYLESS_DRIVING_OFF',
      lowPowerMode: 'LOW_POWER_MODE_STATUS_INACTIVE',
      lteStatus: 'INTERNET_CONNECTED',
      lteType: 'LTE_4G',
      lastUpdatedMs: Date.now() - 45000,
    },
    rawRedacted: {
      vehicleConfig: { model: 'GRAVITY', modelVariant: 'GRAND_TOURING', rearSeatConfig: '7_SEAT' },
      vehicleState: {
        rangeProjection: {
          estimatedRange: 492.4,
          estimatedRangeMin: 461.0,
          estimatedRangeMax: 528.2,
        },
        batteryState: {
          range: 550.4,
          chargePercent: 78.0,
          kwHr: 93.1,
          capacityKwHr: 119.4,
          unavailableRange: 4.8,
        },
      },
    },
  };

  // DOM helpers
  const $ = (id) => document.getElementById(id);

  const lightSchemeMq =
    typeof window !== 'undefined' && window.matchMedia
      ? window.matchMedia('(prefers-color-scheme: light)')
      : null;

  function isLightThemeActive() {
    const mode = state.prefs.theme || 'system';
    if (mode === 'light') return true;
    if (mode === 'dark') return false;
    return Boolean(lightSchemeMq && lightSchemeMq.matches);
  }

  function syncThemeCarAssets() {
    const authHero = $('auth-hero-img');
    if (authHero) {
      const target = isLightThemeActive() ? './assets/gravity-hero-light.jpg' : './assets/gravity-hero.jpg';
      if (authHero.getAttribute('src') !== target) {
        authHero.setAttribute('src', target);
      }
    }
    const v = currentVehicle();
    const heroImg = $('hero-car-img');
    if (v && heroImg) {
      const targetSrc = `./assets/${resolvePaintAsset(v)}`;
      if (heroImg.getAttribute('src') !== targetSrc) {
        heroImg.setAttribute('src', targetSrc);
      }
    }
  }

  function applyTheme() {
    const mode = state.prefs.theme || 'system';
    if (mode === 'light' || mode === 'dark') {
      document.documentElement.setAttribute('data-theme', mode);
    } else {
      document.documentElement.removeAttribute('data-theme');
    }
    syncThemeCarAssets();
  }

  if (lightSchemeMq && typeof lightSchemeMq.addEventListener === 'function') {
    lightSchemeMq.addEventListener('change', () => {
      if ((state.prefs.theme || 'system') === 'system') {
        syncThemeCarAssets();
      }
    });
  }

  function loadPrefs() {
    try {
      const saved = JSON.parse(localStorage.getItem(STORAGE_KEYS.prefs) || '{}');
      state.prefs = { ...state.prefs, ...saved };
    } catch {
      // ignore
    }
    applyTheme();
  }

  function savePrefs() {
    try {
      localStorage.setItem(STORAGE_KEYS.prefs, JSON.stringify(state.prefs));
    } catch {
      // ignore
    }
  }

  function getApiBase() {
    if (state.prefs.customApiUrl && state.prefs.customApiUrl.trim()) {
      return state.prefs.customApiUrl.trim().replace(/\/+$/, '');
    }
    const cfg = (window.LUCID_APP_CONFIG && window.LUCID_APP_CONFIG.defaultApiBaseUrl) || '';
    const host = window.location.hostname;
    if (host === 'localhost' || host === '127.0.0.1' || host.endsWith('.run.app') || host.endsWith('.cloud.run')) {
      return '';
    }
    return cfg.replace(/\/+$/, '');
  }

  async function apiPost(endpoint, body) {
    const base = getApiBase();
    const url = `${base}${endpoint}`;
    const resp = await fetch(url, {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
        'X-Lucid-Client': 'noahric-gravity-pwa',
      },
      body: JSON.stringify(body),
    });
    const data = await resp.json().catch(() => ({}));
    if (!resp.ok) {
      const err = new Error(data.error || `Request failed (${resp.status})`);
      err.status = resp.status;
      throw err;
    }
    return data;
  }

  function showToast(message, type = 'info') {
    const container = $('toast-container');
    const el = document.createElement('div');
    el.className = `toast toast-${type}`;
    el.textContent = message;
    container.appendChild(el);
    setTimeout(() => {
      el.style.opacity = '0';
      el.style.transition = 'opacity 0.25s ease';
      setTimeout(() => el.remove(), 260);
    }, 3400);
  }

  function formatLabel(raw) {
    if (!raw) return '--';
    return String(raw)
      .replace(/^(POWER_STATE|CHARGE_STATE|DOOR_STATE|LOCK_STATE|HVAC_POWER|HVAC|DEFROST_STATE|DEFROST|MAX_AC_STATE|CREATURE_COMFORT_MODE|STEERING_WHEEL_HEATER_LEVEL|SEAT_CLIMATE_MODE|RIDE_HEIGHT_STATUS|AIR_SUSPENSION_LEVEL_STATUS|SENTRY_STATE|SENTRY_ENABLEMENT_STATE|SENTRY_THREAT|SENTRY_USB_DRIVE|KEYFOB_BATTERY_STATUS|WALKAWAY|MIRROR_FOLD_STATE|ALL_WINDOW_POSITION|REAR_SEAT_CONFIG|BATTERY_PRECON|BATTERY_CELL_TYPE|BATTERY_PACK_TYPE|MODEL_VARIANT|EDITION|INTERNET|LTE|KEYLESS_DRIVING|ALARM_STATUS|ALARM_MODE|DRIVE_MODE|GEAR)_?/i, '')
      .replace(/_/g, ' ')
      .toLowerCase()
      .replace(/\b\w/g, (c) => c.toUpperCase())
      .trim() || String(raw);
  }

  function formatPowerState(raw) {
    const s = String(raw || '').toUpperCase();
    if (s === '12' || s === '13' || s.includes('MONITOR')) return 'Standby';
    if (s.includes('SLEEP_CHARGE')) return 'Charging (Asleep)';
    if (s.includes('LIVE_CHARGE')) return 'Charging';
    if (s.includes('SLEEP')) return 'Asleep';
    if (s.includes('DRIVE')) return 'Driving';
    if (s.includes('WINK') || s.includes('CLOUD')) return 'Awake';
    if (s.includes('ACCESSORY')) return 'Accessory';
    return formatLabel(raw);
  }

  function isChargingState(raw) {
    const s = String(raw || '').toUpperCase();
    return s === '8' || (s.includes('CHARGING') && !s.includes('NOT') && !s.includes('STOP'));
  }

  function isActiveHvac(raw) {
    const s = String(raw || '').toUpperCase();
    return ['1', '3', '5', '6', '7'].includes(s) ||
      s.includes('ON') || s.includes('PRECONDITION') || s.includes('KEEP') || s.includes('RESIDUAL');
  }

  function isLocked(raw) {
    const s = String(raw || '').toUpperCase();
    return s === '2' || (s.includes('LOCKED') && !s.includes('UNLOCKED'));
  }

  function isOpenClosure(raw) {
    const s = String(raw || '').toUpperCase();
    return s === '1' || s === '3' || /(^|_)(OPEN|AJAR)$/.test(s);
  }

  function isEnumOn(raw) {
    const s = String(raw || '').toUpperCase().trim();
    if (!s || /(^|_)(OFF|DISABLED|UNAVAILABLE|INACTIVE|UNKNOWN|IDLE)$/.test(s)) return false;
    return /(^|_)(ON|ENABLED|ACTIVE)$/.test(s) || s === 'TRUE';
  }

  function fmtDist(kmVal, decimals = 0) {
    if (kmVal === null || kmVal === undefined || Number.isNaN(Number(kmVal))) return '--';
    const val = state.prefs.unit === 'mi' ? Number(kmVal) * KM_TO_MI : Number(kmVal);
    return decimals > 0 ? val.toFixed(decimals) : Math.round(val).toString();
  }

  function fmtTemp(tempObj) {
    if (!tempObj || tempObj.c === null || tempObj.c === undefined) return '--';
    if (state.prefs.unit === 'mi') return `${Math.round(tempObj.f)}\u00B0F`;
    return `${tempObj.c.toFixed(1)}\u00B0C`;
  }

  function fmtRelativeTime(ms) {
    if (!ms) return 'Unknown';
    const diffSec = Math.max(0, Math.round((Date.now() - ms) / 1000));
    if (diffSec < 15) return 'Just now';
    if (diffSec < 60) return `${diffSec}s ago`;
    const mins = Math.round(diffSec / 60);
    if (mins < 60) return `${mins}m ago`;
    const hrs = Math.round(mins / 60);
    return `${hrs}h ago`;
  }

  function currentVehicle() {
    return state.vehicles[state.selectedVehicleIndex] || null;
  }

  function persistSessionIfAllowed() {
    const remember = $('remember-session') ? $('remember-session').checked : true;
    if (!remember || state.demo || !state.session || !state.session.refreshToken) return;
    try {
      const compactVehicles = (state.vehicles || []).map((v) => {
        const copy = { ...v };
        delete copy.rawRedacted;
        return copy;
      });
      localStorage.setItem(
        STORAGE_KEYS.session,
        JSON.stringify({
          region: state.region,
          refreshToken: state.session.refreshToken,
          idToken: state.session.idToken,
          expiryTimeSec: state.session.expiryTimeSec,
          userProfile: state.userProfile,
          selectedVehicleIndex: state.selectedVehicleIndex,
          cachedVehicles: compactVehicles,
        })
      );
    } catch {
      // ignore
    }
  }

  function clearSavedSession() {
    try {
      localStorage.removeItem(STORAGE_KEYS.session);
    } catch {
      // ignore
    }
  }

  function resolveAppearance(v) {
    if (state.prefs.appearance === 'stealth' || state.prefs.appearance === 'platinum') {
      return state.prefs.appearance;
    }
    const look = String((v && v.config && v.config.look) || '').toUpperCase();
    if (look.includes('PLATINUM') || look === '1') return 'platinum';
    return 'stealth';
  }

  function resolvePaintAsset(v, variant = 'auto') {
    const appearance = resolveAppearance(v);
    const baseMap = {
      green: appearance === 'platinum' ? 'gravity-green-platinum' : 'gravity-green-stealth',
      white: 'gravity-white',
      grey: 'gravity-grey',
      silver: 'gravity-silver',
      bronze: 'gravity-bronze',
      black: 'gravity-hero',
    };
    let key = 'black';
    if (state.prefs.paintColor && state.prefs.paintColor !== 'auto' && baseMap[state.prefs.paintColor]) {
      key = state.prefs.paintColor;
    } else {
      const raw = String((v && v.config && v.config.paintColor) || '').toUpperCase();
      if (raw.includes('GREEN') || raw.includes('AURORA') || raw === '11') key = 'green';
      else if (raw.includes('WHITE') || raw.includes('STELLAR') || raw === '2') key = 'white';
      else if (raw.includes('GREY') || raw.includes('GRAY') || raw.includes('QUANTUM') || raw === '5') key = 'grey';
      else if (raw.includes('TITANIUM') || raw.includes('SILVER') || raw.includes('LUNAR') || raw === '10' || raw === '4') key = 'silver';
      else if (raw.includes('BRONZE') || raw.includes('GOLD') || raw.includes('SUPERNOVA') || raw === '12' || raw === '1') key = 'bronze';
    }
    const base = baseMap[key];
    if (variant === 'cutout') return `${base}-cutout.png`;
    const useLight = variant === 'light' || (variant === 'auto' && isLightThemeActive());
    return useLight ? `${base}-light.jpg` : `${base}.jpg`;
  }

  function isIdleSleepState(powerState) {
    const s = String(powerState || '').toUpperCase().trim();
    if (!s || s.includes('SLEEP_CHARGE') || s.includes('LIVE_CHARGE')) return false;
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

  function isCablePluggedIn(v) {
    if (!v || !v.charging) return false;
    if (isChargingState(v.charging.chargeState)) return true;
    const cs = String(v.charging.chargeState || '').toUpperCase().trim();
    const disconnected =
      !cs ||
      cs === '0' ||
      cs === '1' ||
      /(^|_)(UNKNOWN|NOT_CONNECTED|DISCONNECTED)$/.test(cs);
    if (!disconnected) return true;
    const lock = String(v.charging.cableLock || '').toUpperCase().trim();
    return lock === '2' || /(^|_)LOCKED$/.test(lock);
  }

  function resolveTrustedClosures(v) {
    const body = (v && v.body) || {};
    if (state.demo) {
      return {
        chargePort: body.chargePort || 'CLOSED',
        frontCargo: body.frontCargo || 'CLOSED',
        rearCargo: body.rearCargo || 'CLOSED',
        chargePortReliable: true,
        cargoReliable: true,
      };
    }
    const vid = (v && v.vehicleId) || 'default';
    let store = {};
    try {
      store = JSON.parse(localStorage.getItem(STORAGE_KEYS.trustedClosures) || '{}') || {};
    } catch {
      store = {};
    }
    const prev = store[vid] || {};
    const asleep = isIdleSleepState(v && v.system && v.system.powerState);
    const pluggedIn = isCablePluggedIn(v);

    // On Lucid Gravity, firmware falsely reports charge_port = OPEN while asleep & unplugged,
    // and front_cargo / rear_cargo can report OPEN while asleep. Keep the last trusted awake
    // reading (defaulting to CLOSED if never seen awake, since closures cannot move without waking).
    const chargePortReliable = !asleep || pluggedIn;
    const cargoReliable = !asleep;

    const next = { ...prev };
    const chargePort = chargePortReliable
      ? (body.chargePort || 'CLOSED')
      : (prev.chargePort || 'CLOSED');
    const frontCargo = cargoReliable
      ? (body.frontCargo || 'CLOSED')
      : (prev.frontCargo || 'CLOSED');
    const rearCargo = cargoReliable
      ? (body.rearCargo || 'CLOSED')
      : (prev.rearCargo || 'CLOSED');

    let changed = false;
    if (chargePortReliable && body.chargePort && next.chargePort !== body.chargePort) {
      next.chargePort = body.chargePort;
      changed = true;
    }
    if (cargoReliable && body.frontCargo && next.frontCargo !== body.frontCargo) {
      next.frontCargo = body.frontCargo;
      changed = true;
    }
    if (cargoReliable && body.rearCargo && next.rearCargo !== body.rearCargo) {
      next.rearCargo = body.rearCargo;
      changed = true;
    }
    if (changed && !state.demo) {
      try {
        store[vid] = next;
        localStorage.setItem(STORAGE_KEYS.trustedClosures, JSON.stringify(store));
      } catch {
        // ignore
      }
    }

    return {
      chargePort,
      frontCargo,
      rearCargo,
      chargePortReliable,
      cargoReliable,
    };
  }

  function isColdBattery(v) {
    if (!v || !v.battery) return false;
    if (v.battery.coldBattery === true) return true;
    const COLD_C = 4.5;
    const minC = v.battery.minCellTemp && v.battery.minCellTemp.c !== null && v.battery.minCellTemp.c !== undefined
      ? v.battery.minCellTemp.c
      : null;
    const unavailKm = v.range && v.range.unavailableRangeKm !== null && v.range.unavailableRangeKm !== undefined
      ? v.range.unavailableRangeKm
      : null;
    const hasColdUnavail = unavailKm !== null && unavailKm >= 1.0;
    if (minC !== null) {
      return minC <= COLD_C || (hasColdUnavail && minC <= 15);
    }
    const extC = v.cabin && !v.cabin.exteriorTempGlitch && v.cabin.exteriorTemp && v.cabin.exteriorTemp.c !== null
      ? v.cabin.exteriorTemp.c
      : null;
    return hasColdUnavail || (extC !== null && extC <= COLD_C);
  }

  function renderAll() {
    const v = currentVehicle();
    if (!v) return;

    const heroImg = $('hero-car-img');
    if (heroImg) {
      const targetSrc = `./assets/${resolvePaintAsset(v)}`;
      if (heroImg.getAttribute('src') !== targetSrc) {
        heroImg.setAttribute('src', targetSrc);
      }
    }

    const unit = state.prefs.unit;
    document.querySelectorAll('[data-dist-unit]').forEach((el) => {
      el.textContent = unit;
    });
    $('unit-mi-btn').classList.toggle('active', unit === 'mi');
    $('unit-km-btn').classList.toggle('active', unit === 'km');

    // Header
    $('vehicle-name').textContent = v.config.nickname || `Lucid ${formatLabel(v.config.model)}`;
    $('vehicle-subtitle').textContent = [
      formatLabel(v.config.model),
      formatLabel(v.config.variant),
    ]
      .filter((x) => x && x !== '--')
      .join(' ');
    $('power-state-label').textContent = formatPowerState(v.system.powerState);
    $('last-updated-label').textContent = fmtRelativeTime(v.system.lastUpdatedMs);
    $('demo-pill').hidden = !state.demo;
    $('sign-in-live-btn').hidden = !state.demo;

    // Vehicle switcher
    const switcher = $('vehicle-select');
    if (state.vehicles.length > 1) {
      switcher.hidden = false;
      switcher.innerHTML = state.vehicles
        .map(
          (veh, idx) =>
            `<option value="${idx}" ${idx === state.selectedVehicleIndex ? 'selected' : ''}>${
              veh.config.nickname || formatLabel(veh.config.model)
            }</option>`
        )
        .join('');
    } else {
      switcher.hidden = true;
    }

    // HERO RANGE
    const hasEstimated = v.range.estimatedRangeKm !== null;
    const primaryKm = hasEstimated ? v.range.estimatedRangeKm : v.range.epaRangeKm;
    $('hero-estimated-range').textContent = fmtDist(primaryKm, 0);
    $('range-source-note').textContent = hasEstimated ? 'Live Projection' : 'EPA Rated';
    $('hero-epa-range').textContent = fmtDist(v.range.epaRangeKm, 0);

    const deltaEl = $('range-delta-badge');
    if (hasEstimated && v.range.epaRangeKm !== null) {
      const est = unit === 'mi' ? v.range.estimatedRangeKm * KM_TO_MI : v.range.estimatedRangeKm;
      const epa = unit === 'mi' ? v.range.epaRangeKm * KM_TO_MI : v.range.epaRangeKm;
      const diff = Math.round(est - epa);
      deltaEl.textContent = `${diff >= 0 ? '+' : ''}${diff} ${unit} vs EPA`;
      deltaEl.hidden = false;
    } else {
      deltaEl.hidden = true;
    }

    // SOC & Battery Bar
    const soc = v.battery.chargePercent;
    const limitPct = v.charging.limitPercent;
    const chargingNow = isChargingState(v.charging.state);

    $('hero-soc-pct').textContent = soc !== null ? `${Math.floor(soc)}%` : '--%';
    if ($('hero-cold-badge')) {
      $('hero-cold-badge').hidden = !isColdBattery(v);
    }
    $('hero-kwh-ratio').textContent =
      v.battery.kwhr !== null && v.battery.capacityKwhr !== null
        ? `${v.battery.kwhr.toFixed(1)} / ${v.battery.capacityKwhr.toFixed(1)} kWh`
        : v.battery.kwhr !== null
          ? `${v.battery.kwhr.toFixed(1)} kWh`
          : '-- kWh';

    const socFill = $('soc-fill');
    socFill.style.width = `${Math.max(0, Math.min(100, soc ?? 0))}%`;
    socFill.classList.toggle('is-charging', chargingNow);
    const limitMarker = $('soc-limit-marker');
    if (limitPct !== null && limitPct >= 50 && limitPct < 100) {
      limitMarker.hidden = false;
      limitMarker.style.left = `${limitPct}%`;
    } else {
      limitMarker.hidden = true;
    }

    const fullEstKm =
      primaryKm !== null && soc && soc > 2 ? (primaryKm / soc) * 100 : null;
    $('hero-full-est').textContent = fullEstKm ? `${fmtDist(fullEstKm, 0)} ${unit}` : '--';

    if (primaryKm !== null && v.battery.kwhr && v.battery.kwhr > 1) {
      const distVal = unit === 'mi' ? primaryKm * KM_TO_MI : primaryKm;
      $('hero-eff').textContent = `${(distVal / v.battery.kwhr).toFixed(2)} ${unit}/kWh`;
    } else {
      $('hero-eff').textContent = '--';
    }

    $('hero-unavail-range').textContent =
      v.range.unavailableRangeKm !== null && v.range.unavailableRangeKm > 0
        ? `${fmtDist(v.range.unavailableRangeKm, 1)} ${unit}`
        : `0 ${unit}`;
    $('hero-limit-pct').textContent = limitPct !== null ? `${Math.round(limitPct)}%` : '--';

    // Hero overlay badges
    const locked = isLocked(v.body.doorLocks);
    const hvacActive = isActiveHvac(v.hvac.power);
    const inTemp = fmtTemp(v.cabin.interiorTemp);
    const exTemp = v.cabin.exteriorTempGlitch ? 'Sensor Glitch' : fmtTemp(v.cabin.exteriorTemp);

    $('hero-lock-badge').textContent = locked ? 'Locked' : 'Unlocked';
    $('hero-lock-badge').className = `status-chip ${locked ? '' : 'chip-warn'}`;

    if (
      hvacActive &&
      v.hvac.setTemp &&
      v.hvac.setTemp.c !== null &&
      v.hvac.setTemp.c !== undefined &&
      Date.now() - state.targetTempEditedAt > 10000
    ) {
      state.targetTempC = v.hvac.setTemp.c;
    }

    const targetTempLabel =
      state.prefs.unit === 'mi'
        ? `${Math.round((state.targetTempC * 9) / 5 + 32)}\u00B0F`
        : `${state.targetTempC.toFixed(1)}\u00B0C`;
    const inTempC =
      v.cabin && v.cabin.interiorTemp && v.cabin.interiorTemp.c !== null && v.cabin.interiorTemp.c !== undefined
        ? v.cabin.interiorTemp.c
        : null;
    let climateDir = 'on';
    if (inTempC !== null) {
      if (state.prefs.unit === 'mi') {
        const inF = Math.round((inTempC * 9) / 5 + 32);
        const targetF = Math.round((state.targetTempC * 9) / 5 + 32);
        if (inF < targetF - 2) climateDir = 'heating';
        else if (inF > targetF + 2) climateDir = 'cooling';
      } else {
        if (inTempC < state.targetTempC - 1.1) climateDir = 'heating';
        else if (inTempC > state.targetTempC + 1.1) climateDir = 'cooling';
      }
    }
    const climateDirWord =
      climateDir === 'heating' ? 'Heating' : climateDir === 'cooling' ? 'Cooling' : 'On';

    $('hero-charge-badge').hidden = !chargingNow;
    $('hero-charge-badge').textContent = chargingNow
      ? `Charging ${v.charging.rateKw ? v.charging.rateKw.toFixed(1) + ' kW' : ''}`
      : 'Charging';

    const heroClimBadge = $('hero-climate-badge');
    heroClimBadge.hidden = !hvacActive;
    if (hvacActive) {
      const fromPart = inTemp !== '--' ? `${inTemp} \u2192 ` : '';
      heroClimBadge.textContent =
        climateDir === 'on'
          ? `Climate On \u00B7 ${targetTempLabel}`
          : `${climateDirWord} ${fromPart}${targetTempLabel}`;
      heroClimBadge.className = `status-chip ${
        climateDir === 'heating' ? 'chip-heat' : climateDir === 'cooling' ? 'chip-cool' : 'chip-accent'
      }`;
    }

    // Quick Action Tiles
    $('btn-toggle-lock').classList.toggle('is-active', !locked);
    $('lbl-toggle-lock').textContent = locked ? 'Unlock' : 'Lock';
    $('sub-toggle-lock').textContent = locked ? 'Locked' : 'Unlocked';
    const lockIconEl = $('icon-toggle-lock');
    if (lockIconEl) {
      lockIconEl.innerHTML = locked
        ? '<svg viewBox="0 0 24 24" width="20" height="20" fill="none" stroke="currentColor" stroke-width="1.7" stroke-linecap="round" stroke-linejoin="round"><rect x="5" y="11" width="14" height="10" rx="2.5"/><path d="M8 11V7a4 4 0 0 1 8 0v4"/></svg>'
        : '<svg viewBox="0 0 24 24" width="20" height="20" fill="none" stroke="currentColor" stroke-width="1.7" stroke-linecap="round" stroke-linejoin="round"><rect x="5" y="11" width="14" height="10" rx="2.5"/><path d="M8 11V7a4 4 0 0 1 7.6-1.7"/></svg>';
    }

    const climBtn = $('btn-toggle-climate');
    climBtn.classList.toggle('is-active', hvacActive);
    climBtn.classList.toggle('is-heating', hvacActive && climateDir === 'heating');
    climBtn.classList.toggle('is-cooling', hvacActive && climateDir === 'cooling');
    $('sub-toggle-climate').textContent = hvacActive
      ? `${climateDirWord} \u00B7 ${targetTempLabel}`
      : 'Off';

    const keylessActive = isEnumOn(v.system.keylessDriving) || String(v.system.keylessDriving) === '1';
    if ($('btn-toggle-keyless')) {
      $('btn-toggle-keyless').classList.toggle('is-active', keylessActive);
    }
    if ($('sub-toggle-keyless')) {
      $('sub-toggle-keyless').textContent = keylessActive ? 'Active' : 'Off';
    }

    const trustedClosures = resolveTrustedClosures(v);
    const frunkOpen = isOpenClosure(trustedClosures.frontCargo);
    $('btn-toggle-frunk').classList.toggle('is-active', frunkOpen);
    $('sub-toggle-frunk').textContent = frunkOpen ? 'Open' : 'Closed';

    const trunkOpen = isOpenClosure(trustedClosures.rearCargo);
    $('btn-toggle-trunk').classList.toggle('is-active', trunkOpen);
    $('sub-toggle-trunk').textContent = trunkOpen ? 'Open' : 'Closed';

    const portOpen = isOpenClosure(trustedClosures.chargePort);
    if ($('btn-toggle-port')) {
      $('btn-toggle-port').classList.toggle('is-active', portOpen);
    }
    if ($('sub-toggle-port')) {
      $('sub-toggle-port').textContent = portOpen ? 'Open' : 'Closed';
    }

    $('sub-wake').textContent = formatPowerState(v.system.powerState);

    // Overview Closures & Temps
    $('ov-temps').textContent = `${inTemp} cabin \u00B7 ${exTemp} outside`;

    const openDoors = [
      ['FL', v.body.frontLeftDoor],
      ['FR', v.body.frontRightDoor],
      ['RL', v.body.rearLeftDoor],
      ['RR', v.body.rearRightDoor],
    ]
      .filter(([, st]) => isOpenClosure(st))
      .map(([lbl]) => lbl);
    $('ov-doors').textContent = openDoors.length ? `Open: ${openDoors.join(', ')}` : 'All Closed';
    $('ov-windows').textContent = formatLabel(v.body.allWindows);
    if ($('ov-charge-port')) {
      $('ov-charge-port').textContent = portOpen ? 'Open' : 'Closed';
    }
    $('ov-ride-height').textContent = formatLabel(v.body.rideHeight);
    $('ov-sentry').textContent = v.sentry.isActive
      ? 'Active'
      : formatLabel(v.sentry.enablement);
    $('ov-odometer').textContent =
      v.chassis.odometerKm !== null ? `${Number(fmtDist(v.chassis.odometerKm, 0)).toLocaleString()} ${unit}` : '--';

    // Tires
    const tireMap = {
      fl: $('tire-fl'),
      fr: $('tire-fr'),
      rl: $('tire-rl'),
      rr: $('tire-rr'),
    };
    $('tire-unit-note').textContent = unit === 'mi' ? 'PSI (updates when awake)' : 'bar (updates when awake)';
    for (const [corner, el] of Object.entries(tireMap)) {
      const t = v.chassis.tires[corner];
      const valEl = el.querySelector('.tire-val');
      const stEl = el.querySelector('.tire-status');
      const hasWarn =
        (t.hardWarn && t.hardWarn.includes('ON')) || (t.softWarn && t.softWarn.includes('ON'));
      el.classList.toggle('warn', Boolean(hasWarn));
      if (t.pressure) {
        valEl.textContent = unit === 'mi' ? `${t.pressure.psi} PSI` : `${t.pressure.bar} bar`;
        stEl.textContent = hasWarn ? 'Low Pressure Warning' : 'Normal';
      } else {
        valEl.textContent = '--';
        stEl.textContent = 'Asleep / Unavailable';
      }
    }

    // TAB 2: CHARGING & BATTERY
    const chgBadge = $('chg-state-badge');
    chgBadge.textContent = chargingNow ? 'Charging' : formatLabel(v.charging.state);
    chgBadge.className = `status-chip ${chargingNow ? 'chip-good' : ''}`;
    $('chg-rate-kw').textContent = `${(v.charging.rateKw ?? 0).toFixed(1)} kW`;
    const speedVal =
      unit === 'mi'
        ? `${Math.round(v.charging.rateMph ?? 0)} mi/hr`
        : `${Math.round((v.charging.rateMph ?? 0) / KM_TO_MI)} km/hr`;
    $('chg-rate-mph').textContent = speedVal;
    $('chg-time-left').textContent =
      v.charging.minutesRemaining !== null
        ? formatMinutes(v.charging.minutesRemaining)
        : '--';
    $('chg-session-added').textContent =
      v.charging.sessionKwh
        ? `${v.charging.sessionKwh.toFixed(1)} kWh (${
            unit === 'mi'
              ? Math.round(v.charging.sessionMi || 0) + ' mi'
              : Math.round((v.charging.sessionMi || 0) / KM_TO_MI) + ' km'
          })`
        : '--';

    const limitRounded = limitPct !== null ? Math.round(limitPct) : 80;
    $('charge-limit-slider').value = String(limitRounded);
    $('charge-limit-value').textContent = limitPct !== null ? `${limitRounded}%` : '--';

    const swCharging = $('switch-charging');
    const chgNotConnected = String(v.charging.state || '').toUpperCase().includes('NOT_CONNECTED') ||
      String(v.charging.state || '') === '1' || String(v.charging.state || '') === '0';
    if (swCharging) {
      swCharging.checked = chargingNow;
      swCharging.disabled = chgNotConnected && !state.demo;
    }
    const subChg = $('sub-switch-charging');
    if (subChg) {
      subChg.textContent = chargingNow
        ? `Charging at ${(v.charging.rateKw ?? 0).toFixed(1)} kW`
        : chgNotConnected
          ? 'Plug in charger to start'
          : `${formatLabel(v.charging.state)} — toggle on to resume`;
    }

    const amps = v.charging.activeAcCurrentLimit || v.charging.energyAcCurrentLimit || 48;
    $('ac-amps-slider').value = String(Math.min(80, Math.max(6, amps)));
    $('ac-amps-value').textContent = `${amps} A`;
    $('ac-amps-note').textContent = `Active: ${v.charging.activeAcCurrentLimit ?? '--'} A · Energy: ${v.charging.energyAcCurrentLimit ?? '--'} A`;

    // Pack Health & Preconditioning (fixed: BATTERY_PRECON_OFF no longer matches 'ON')
    const preconRaw = String(v.battery.preconditioningStatus || '').toUpperCase();
    const preconActive = isEnumOn(preconRaw) || preconRaw === '2';
    const preconUnavail = preconRaw.includes('UNAVAILABLE') || preconRaw === '3';
    $('bat-precon-badge').textContent = preconActive ? 'Heating Pack' : 'Normal';
    $('bat-precon-badge').className = `status-chip ${preconActive ? 'chip-accent' : ''}`;
    $('bat-kwhr').textContent = v.battery.kwhr !== null ? `${v.battery.kwhr.toFixed(2)} kWh` : '--';
    $('bat-capacity').textContent =
      v.battery.capacityKwhr !== null ? `${v.battery.capacityKwhr.toFixed(2)} kWh` : '--';
    $('bat-cell-temps').textContent =
      v.battery.minCellTemp || v.battery.maxCellTemp
        ? `${fmtTemp(v.battery.minCellTemp)} / ${fmtTemp(v.battery.maxCellTemp)}`
        : '--';
    const swPrecon = $('switch-battery-precon');
    if (swPrecon) {
      swPrecon.checked = preconActive;
      swPrecon.disabled = false;
    }
    $('bat-precon-detail').textContent = preconActive
      ? `Active${v.battery.preconditioningTimeRemaining ? ` · ${v.battery.preconditioningTimeRemaining} min left` : ' — heating pack'}`
      : preconUnavail
        ? 'Off — will wake vehicle to warm pack'
        : 'Off — warm pack before DC fast charging';
    $('bat-chemistry').textContent = [formatLabel(v.battery.cellType), formatLabel(v.battery.packType)]
      .filter((x) => x !== '--' && x !== 'Unknown')
      .join(' · ') || 'Standard Pack';
    $('bat-bmu').textContent = v.battery.bmuVersion || '--';

    // TAB 3: CLIMATE
    const hvacPowerStr = String(v.hvac.power || '').toUpperCase();
    let climateMode = 'off';
    if (hvacPowerStr.includes('KEEP') || hvacPowerStr === '6') climateMode = 'keep';
    else if (hvacActive) climateMode = 'precondition';

    $('hvac-power-badge').textContent = !hvacActive
      ? 'Off'
      : climateDir === 'on'
        ? `On \u00B7 ${targetTempLabel}`
        : `${climateDirWord} \u2192 ${targetTempLabel}`;
    $('hvac-power-badge').className = `status-chip ${
      !hvacActive
        ? ''
        : climateDir === 'heating'
          ? 'chip-heat'
          : climateDir === 'cooling'
            ? 'chip-cool'
            : 'chip-accent'
    }`;
    $('clim-interior').textContent = inTemp;
    $('clim-exterior').textContent = exTemp;
    renderTargetTemp();
    document.querySelectorAll('[data-climate-mode]').forEach((btn) => {
      btn.classList.toggle('active', btn.dataset.climateMode === climateMode);
    });

    const defrostOn = isEnumOn(v.hvac.defrost) || String(v.hvac.defrost) === '1';
    if ($('switch-defrost')) $('switch-defrost').checked = defrostOn;
    $('lbl-defrost').textContent = defrostOn ? 'On — defrosting glass' : 'Off';

    const maxAcOn = isEnumOn(v.hvac.maxAcStatus) || String(v.hvac.maxAcStatus) === '2';
    if ($('switch-max-ac')) $('switch-max-ac').checked = maxAcOn;
    $('lbl-max-ac').textContent = maxAcOn ? 'On — maximum cooling' : 'Off';

    const creatureOn = isEnumOn(v.hvac.creatureComfort) || String(v.hvac.creatureComfort) === '2';
    if ($('switch-creature')) $('switch-creature').checked = creatureOn;
    $('lbl-creature').textContent = creatureOn ? 'On — maintaining cabin temp for pets' : 'Off';

    const steerStr = String(v.hvac.steeringHeaterLevel || v.hvac.steeringHeater || 'OFF');
    let steerNum = 0;
    if (steerStr.includes('1') || steerStr.includes('LOW')) steerNum = 1;
    else if (steerStr.includes('2') || steerStr.includes('MED')) steerNum = 2;
    else if (steerStr.includes('3') || steerStr.includes('HIGH')) steerNum = 3;
    $('steering-level-lbl').textContent = ['Off', 'Low', 'Med', 'High'][steerNum];
    document.querySelectorAll('[data-steer]').forEach((btn) => {
      btn.classList.toggle('active', Number(btn.dataset.steer) === steerNum);
    });

    // Seats
    const seatStates = {
      driverHeat: normalizeSeatLabel(v.hvac.seats.driverHeatBack),
      driverVent: normalizeSeatLabel(v.hvac.seats.driverVentBack),
      passengerHeat: normalizeSeatLabel(v.hvac.seats.passengerHeatBack),
      passengerVent: normalizeSeatLabel(v.hvac.seats.passengerVentBack),
      rearLeftHeat: normalizeSeatLabel(v.hvac.seats.rearLeftHeat),
      rearCenterHeat: normalizeSeatLabel(v.hvac.seats.rearCenterHeat),
      rearRightHeat: normalizeSeatLabel(v.hvac.seats.rearRightHeat),
    };
    for (const [k, lbl] of Object.entries(seatStates)) {
      const el = $(`seat-${k}`);
      if (el) {
        el.textContent = lbl;
        const btn = el.closest('.seat-btn');
        if (btn) btn.classList.toggle('is-active', lbl !== 'Off');
      }
    }

    // TAB 4: CONTROL & NAV
    const rideNorm = formatLabel(v.body.rideHeight).toLowerCase();
    $('ride-height-badge').textContent = formatLabel(v.body.rideHeight);
    document.querySelectorAll('[data-ride]').forEach((btn) => {
      btn.classList.toggle('active', btn.dataset.ride === rideNorm);
    });

    const windowsOpen = isOpenClosure(v.body.allWindows);
    if ($('ctrl-windows-lbl')) $('ctrl-windows-lbl').textContent = formatLabel(v.body.allWindows);
    document.querySelectorAll('[data-windows]').forEach((btn) => {
      btn.classList.toggle('active', (windowsOpen && btn.dataset.windows === 'vent') || (!windowsOpen && btn.dataset.windows === 'close'));
    });

    const keylessOn = isEnumOn(v.system.keylessDriving) || String(v.system.keylessDriving) === '1';
    if ($('switch-keyless')) $('switch-keyless').checked = keylessOn;
    $('lbl-keyless').textContent = keylessOn ? 'On — driving enabled without keyfob' : 'Off — keyfob required';
    $('ctrl-walkaway').textContent = formatLabel(v.body.walkawayLock);
    $('ctrl-keyfob').textContent = formatLabel(v.body.keyfobBattery);
    $('ctrl-mirrors').textContent = formatLabel(v.body.mirrorFold);

    const sentryEnabled = v.sentry.isActive || isEnumOn(v.sentry.enablement) || String(v.sentry.enablement) === '1';
    const deterrenceEnabled = isEnumOn(v.sentry.enhancedDeterrence) || String(v.sentry.enhancedDeterrence) === '1';
    if ($('switch-sentry')) $('switch-sentry').checked = sentryEnabled;
    if ($('sub-switch-sentry')) {
      $('sub-switch-sentry').textContent = v.sentry.isActive
        ? 'Active — monitoring surroundings'
        : sentryEnabled
          ? 'Enabled (standby)'
          : 'Off';
    }
    if ($('switch-deterrence')) $('switch-deterrence').checked = deterrenceEnabled;
    if ($('sub-switch-deterrence')) {
      $('sub-switch-deterrence').textContent = deterrenceEnabled ? 'On — headlights & alarm deterrent' : 'Off';
    }
    $('sentry-status-badge').textContent = v.sentry.isActive
      ? 'Active'
      : sentryEnabled
        ? 'Standby'
        : 'Off';
    $('sentry-status-badge').className = `status-chip ${v.sentry.isActive ? 'chip-good' : ''}`;
    $('sentry-threat').textContent = formatLabel(v.sentry.threatLevel);
    $('sentry-usb').textContent = formatLabel(v.sentry.usbDriveStatus);
    $('sentry-cost').textContent =
      v.sentry.rangeCostPerDay !== null ? `~${fmtDist(v.sentry.rangeCostPerDay, 0)} ${unit}/day` : '--';
    $('sentry-reasons').textContent =
      v.sentry.inactiveReasons && v.sentry.inactiveReasons.length
        ? v.sentry.inactiveReasons.join(', ')
        : 'None';

    // GPS
    const { latitude, longitude, elevationM, heading } = v.gps;
    if (latitude !== null && longitude !== null) {
      $('gps-coords').textContent = `${latitude.toFixed(5)}, ${longitude.toFixed(5)}`;
      $('open-apple-maps').href = `https://maps.apple.com/?ll=${latitude},${longitude}&q=${encodeURIComponent(
        v.config.nickname || 'Lucid Gravity'
      )}`;
      $('open-google-maps').href = `https://www.google.com/maps/search/?api=1&query=${latitude},${longitude}`;
    } else {
      $('gps-coords').textContent = 'Unavailable';
    }
    $('gps-heading').textContent = heading !== null ? `${Math.round(heading)}\u00B0 ${compassDir(heading)}` : '--';
    $('gps-elevation').textContent =
      elevationM !== null
        ? unit === 'mi'
          ? `${Math.round(elevationM * 3.28084).toLocaleString()} ft`
          : `${elevationM} m`
        : '--';

    // TAB 5: SPECS & RAW API
    const vinText = v.config.vin
      ? state.vinRevealed
        ? v.config.vin
        : `${v.config.vin.slice(0, 6)}•••••${v.config.vin.slice(-4)}`
      : '--';
    const specs = [
      ['Model', `${formatLabel(v.config.model)} ${formatLabel(v.config.variant)}`],
      ['VIN', vinText],
      ['Paint', formatLabel(v.config.paintColor)],
      ['Interior', formatLabel(v.config.interior)],
      ['Wheels', formatLabel(v.config.wheels)],
      ['Appearance', formatLabel(v.config.look)],
      ['Roof', formatLabel(v.config.roof)],
      ['Seating', formatLabel(v.config.rearSeatConfig)],
      ['Battery Config', formatLabel(v.config.batteryType)],
      ['Drive Mode', formatLabel(v.system.driveMode)],
    ];
    $('spec-list').innerHTML = specs
      .map(([k, val]) => `<div class="kv-row"><span>${escapeHtml(k)}</span><strong>${escapeHtml(val)}</strong></div>`)
      .join('');
    $('reveal-vin-btn').textContent = state.vinRevealed ? 'Hide VIN' : 'Reveal VIN';

    $('sw-installed').textContent = v.chassis.softwareVersion || '--';
    $('sw-available').textContent = v.softwareUpdate.versionAvailable || 'Up to date';
    $('sw-lte').textContent = [formatLabel(v.system.lteType), formatLabel(v.system.lteStatus)]
      .filter((x) => x !== '--')
      .join(' · ');

    renderRawJson();
    renderSnapshots();
    renderFavTrips();
    syncAutoRefresh();
  }

  function renderTargetTemp() {
    const el = $('target-temp-display');
    if (state.prefs.unit === 'mi') {
      el.textContent = `${Math.round((state.targetTempC * 9) / 5 + 32)}\u00B0F`;
    } else {
      el.textContent = `${state.targetTempC.toFixed(1)}\u00B0C`;
    }
  }

  function normalizeSeatLabel(raw) {
    const s = String(raw || '').toUpperCase();
    if (s.includes('HIGH') || s === '5') return 'High';
    if (s.includes('MED') || s === '4') return 'Med';
    if (s.includes('LOW') || s === '3') return 'Low';
    return 'Off';
  }

  function formatMinutes(mins) {
    if (mins < 60) return `${mins} min`;
    const h = Math.floor(mins / 60);
    const m = mins % 60;
    return `${h}h ${m}m`;
  }

  function compassDir(deg) {
    const dirs = ['N', 'NE', 'E', 'SE', 'S', 'SW', 'W', 'NW'];
    return dirs[Math.round(((deg % 360) / 45)) % 8];
  }

  function escapeHtml(str) {
    return String(str)
      .replace(/&/g, '&amp;')
      .replace(/</g, '&lt;')
      .replace(/>/g, '&gt;')
      .replace(/"/g, '&quot;');
  }

  function renderRawJson() {
    const v = currentVehicle();
    const pre = $('raw-json-pre');
    const filter = ($('raw-filter-input').value || '').trim().toLowerCase();
    const payload = {
      rangeProjection: v ? v.range.rangeProjectionRaw : null,
      vehicle: v ? v.rawRedacted : state.rawRedacted,
    };
    const fullStr = JSON.stringify(payload, null, 2);
    if (!filter) {
      pre.textContent = fullStr;
      return;
    }
    const lines = fullStr.split('\n');
    const matched = [];
    for (let i = 0; i < lines.length; i++) {
      if (lines[i].toLowerCase().includes(filter)) {
        const start = Math.max(0, i - 2);
        const end = Math.min(lines.length - 1, i + 4);
        for (let j = start; j <= end; j++) {
          matched.push(lines[j]);
        }
        matched.push('---');
        i = end;
      }
    }
    pre.textContent = matched.length ? matched.join('\n') : `No lines matching "${filter}"`;
  }

  // SNAPSHOT HISTORY (Local device storage)
  function getSnapshots() {
    try {
      return JSON.parse(localStorage.getItem(STORAGE_KEYS.snapshots) || '[]');
    } catch {
      return [];
    }
  }

  function saveCurrentSnapshot() {
    const v = currentVehicle();
    if (!v) return;
    if (v.bmsSentinel || v.battery.chargePercent === null) {
      showToast('Wait for battery telemetry to finish waking up before saving a snapshot', 'info');
      return;
    }
    const list = getSnapshots();
    list.unshift({
      ts: Date.now(),
      nickname: v.config.nickname,
      estimatedRangeKm: v.range.estimatedRangeKm,
      epaRangeKm: v.range.epaRangeKm,
      soc: v.battery.chargePercent,
      kwhr: v.battery.kwhr,
      capacityKwhr: v.battery.capacityKwhr,
      odometerKm: v.chassis.odometerKm,
    });
    const trimmed = list.slice(0, 120);
    localStorage.setItem(STORAGE_KEYS.snapshots, JSON.stringify(trimmed));
    renderSnapshots();
    showToast('Saved range & battery snapshot', 'success');
  }

  function renderSnapshots() {
    const list = getSnapshots();
    const unit = state.prefs.unit;
    const chartWrap = $('snapshot-chart-wrap');
    const listEl = $('snapshot-list');

    if (!list.length) {
      chartWrap.innerHTML = '<span class="muted-empty">Save snapshots to chart estimated range &amp; pack capacity over time.</span>';
      listEl.innerHTML = '';
      return;
    }

    const recent = [...list].slice(0, 20).reverse();
    const values = recent
      .map((s) => {
        const km = s.estimatedRangeKm ?? s.epaRangeKm;
        if (km === null || km === undefined) return null;
        return unit === 'mi' ? km * KM_TO_MI : km;
      })
      .filter((n) => n !== null);

    if (values.length >= 2) {
      const min = Math.min(...values) * 0.92;
      const max = Math.max(...values) * 1.05 || 1;
      const w = 320;
      const h = 72;
      const pts = values
        .map((val, i) => {
          const x = (i / (values.length - 1)) * (w - 16) + 8;
          const y = h - 10 - ((val - min) / (max - min || 1)) * (h - 20);
          return `${x.toFixed(1)},${y.toFixed(1)}`;
        })
        .join(' ');
      chartWrap.innerHTML = `
        <svg viewBox="0 0 ${w} ${h}" width="100%" height="72" aria-label="Range snapshot trend">
          <polyline fill="none" stroke="var(--gold)" stroke-width="2.4" stroke-linecap="round" stroke-linejoin="round" points="${pts}" />
        </svg>`;
    } else {
      chartWrap.innerHTML = '<span class="muted-empty">Add one more snapshot to plot a trend line.</span>';
    }

    listEl.innerHTML = list
      .slice(0, 12)
      .map((s) => {
        const dateStr = new Date(s.ts).toLocaleString([], {
          month: 'short',
          day: 'numeric',
          hour: 'numeric',
          minute: '2-digit',
        });
        const est = s.estimatedRangeKm !== null ? `${fmtDist(s.estimatedRangeKm, 0)} ${unit} est` : `${fmtDist(s.epaRangeKm, 0)} ${unit} EPA`;
        const cap = s.capacityKwhr ? `${s.capacityKwhr.toFixed(1)} kWh cap` : '';
        return `
          <div class="record-item">
            <div>
              <strong>${escapeHtml(est)} &middot; ${s.soc !== null && s.soc !== undefined ? Math.floor(s.soc) : '--'}%</strong>
              <small>${escapeHtml(dateStr)} ${cap ? '&middot; ' + escapeHtml(cap) : ''}</small>
            </div>
            <span class="mono-muted">${s.odometerKm ? fmtDist(s.odometerKm, 0) + ' ' + unit : ''}</span>
          </div>`;
      })
      .join('');
  }

  function exportSnapshotsCsv() {
    const list = getSnapshots();
    if (!list.length) {
      showToast('No snapshots saved yet', 'error');
      return;
    }
    const header = 'timestamp,vehicle,estimated_range_mi,epa_range_mi,soc_pct,kwhr,capacity_kwhr,odometer_mi\n';
    const rows = list
      .map((s) => [
        new Date(s.ts).toISOString(),
        `"${(s.nickname || '').replace(/"/g, '""')}"`,
        s.estimatedRangeKm !== null ? (s.estimatedRangeKm * KM_TO_MI).toFixed(1) : '',
        s.epaRangeKm !== null ? (s.epaRangeKm * KM_TO_MI).toFixed(1) : '',
        s.soc ?? '',
        s.kwhr ?? '',
        s.capacityKwhr ?? '',
        s.odometerKm !== null ? (s.odometerKm * KM_TO_MI).toFixed(1) : '',
      ].join(','))
      .join('\n');
    const blob = new Blob([header + rows], { type: 'text/csv;charset=utf-8' });
    const a = document.createElement('a');
    a.href = URL.createObjectURL(blob);
    a.download = `lucid-gravity-snapshots-${new Date().toISOString().slice(0, 10)}.csv`;
    a.click();
    URL.revokeObjectURL(a.href);
  }

  // FAVORITE TRIPS
  function getFavTrips() {
    try {
      return JSON.parse(localStorage.getItem(STORAGE_KEYS.favTrips) || '[]');
    } catch {
      return [];
    }
  }

  function renderFavTrips() {
    const favs = getFavTrips();
    const wrap = $('fav-trips-list');
    if (!favs.length) {
      wrap.innerHTML = '';
      return;
    }
    wrap.innerHTML = favs
      .map(
        (f, i) =>
          `<button type="button" class="trip-chip" data-fav-idx="${i}"><svg viewBox="0 0 24 24" width="13" height="13" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M12 21s-6-5.686-6-10a6 6 0 1 1 12 0c0 4.314-6 10-6 10z"/><circle cx="12" cy="11" r="2"/></svg>${escapeHtml(f.label)}</button>`
      )
      .join('');
    wrap.querySelectorAll('.trip-chip').forEach((btn) => {
      btn.addEventListener('click', () => {
        const item = favs[Number(btn.dataset.favIdx)];
        if (item) {
          $('trip-query').value = item.query;
          sendDestinationToCar(item.query);
        }
      });
    });
  }

  // API ACTIONS
  async function handleLogin(email, password, region) {
    const errEl = $('login-error');
    const btn = $('login-submit-btn');
    errEl.hidden = true;
    btn.disabled = true;
    btn.textContent = 'Signing in...';

    try {
      const data = await apiPost('/api/login', { username: email, password, region });
      state.demo = false;
      state.region = region;
      state.session = data.session;
      state.userProfile = data.userProfile;
      state.vehicles = data.vehicles || [];
      state.selectedVehicleIndex = 0;
      state.rawRedacted = data.rawRedacted;
      persistSessionIfAllowed();
      enterMainView();
      showToast('Connected to Lucid Motors', 'success');
    } catch (err) {
      errEl.textContent = err.message || 'Sign in failed';
      errEl.hidden = false;
    } finally {
      btn.disabled = false;
      btn.textContent = 'Sign In to Lucid';
    }
  }

  function sanitizeCachedVehicle(v) {
    if (!v || !v.battery) return v;
    const soc = v.battery.chargePercent;
    const kwhr = v.battery.kwhr;
    const cap = v.battery.capacityKwhr;
    const badSoc = soc !== null && soc !== undefined && (soc < 0 || soc > 100);
    const badKwh = kwhr !== null && kwhr !== undefined && (kwhr < 0 || kwhr > 220);
    const badCap = cap !== null && cap !== undefined && (cap < 70 || cap > 220 || Math.abs(cap - 65.535) <= 0.05);
    if (!badSoc && !badKwh && !badCap) return v;
    const clean = {
      ...v,
      bmsSentinel: true,
      battery: {
        ...v.battery,
        chargePercent: badSoc ? null : soc,
        kwhr: badSoc || badKwh ? null : kwhr,
        capacityKwhr: badSoc || badCap ? null : cap,
      },
    };
    if (badSoc && v.range) {
      clean.range = {
        ...v.range,
        estimatedRangeKm: v.range.estimatedRangeKm !== null && v.range.estimatedRangeKm <= 1200 ? v.range.estimatedRangeKm : null,
        estimatedRangeMi: v.range.estimatedRangeKm !== null && v.range.estimatedRangeKm <= 1200 ? v.range.estimatedRangeMi : null,
        epaRangeKm: v.range.epaRangeKm !== null && v.range.epaRangeKm <= 1200 ? v.range.epaRangeKm : null,
        epaRangeMi: v.range.epaRangeKm !== null && v.range.epaRangeKm <= 1200 ? v.range.epaRangeMi : null,
      };
    }
    return clean;
  }

  function mergeVehicleWithLastGood(prevRaw, nextRaw) {
    const prev = sanitizeCachedVehicle(prevRaw);
    const next = sanitizeCachedVehicle(nextRaw);
    if (!prev || !next || prev.vehicleId !== next.vehicleId) return next;
    const merged = { ...next };
    if (next.bmsSentinel || next.battery.chargePercent === null) {
      merged.battery = {
        ...next.battery,
        chargePercent: next.battery.chargePercent ?? prev.battery.chargePercent,
        kwhr: next.battery.kwhr ?? prev.battery.kwhr,
        capacityKwhr: next.battery.capacityKwhr ?? prev.battery.capacityKwhr,
        healthLevel: next.battery.healthLevel ?? prev.battery.healthLevel,
        unavailableChargePercent: next.battery.unavailableChargePercent ?? prev.battery.unavailableChargePercent,
        minCellTemp: next.battery.minCellTemp ?? prev.battery.minCellTemp,
        maxCellTemp: next.battery.maxCellTemp ?? prev.battery.maxCellTemp,
        coldBattery: next.battery.coldBattery ?? prev.battery.coldBattery,
      };
      merged.range = {
        ...next.range,
        estimatedRangeKm: next.range.estimatedRangeKm ?? prev.range.estimatedRangeKm,
        estimatedRangeMi: next.range.estimatedRangeMi ?? prev.range.estimatedRangeMi,
        epaRangeKm: next.range.epaRangeKm ?? prev.range.epaRangeKm,
        epaRangeMi: next.range.epaRangeMi ?? prev.range.epaRangeMi,
        unavailableRangeKm: next.range.unavailableRangeKm ?? prev.range.unavailableRangeKm,
        unavailableRangeMi: next.range.unavailableRangeMi ?? prev.range.unavailableRangeMi,
        fullEstimatedRangeMi: next.range.fullEstimatedRangeMi ?? prev.range.fullEstimatedRangeMi,
        fullEpaRangeMi: next.range.fullEpaRangeMi ?? prev.range.fullEpaRangeMi,
        impliedMiPerKwh: next.range.impliedMiPerKwh ?? prev.range.impliedMiPerKwh,
      };
    }
    if (next.charging.limitPercent === null && prev.charging.limitPercent !== null) {
      merged.charging = { ...next.charging, limitPercent: prev.charging.limitPercent };
    }
    if (next.cabin.interiorTemp === null || next.cabin.exteriorTemp === null) {
      merged.cabin = {
        ...next.cabin,
        interiorTemp: next.cabin.interiorTemp ?? prev.cabin.interiorTemp,
        exteriorTemp: next.cabin.exteriorTemp ?? prev.cabin.exteriorTemp,
      };
    }
    if (next.chassis.odometerKm === null && prev.chassis.odometerKm !== null) {
      merged.chassis = {
        ...next.chassis,
        odometerKm: prev.chassis.odometerKm,
        odometerMi: prev.chassis.odometerMi,
      };
    }
    return merged;
  }

  function mergeVehiclesList(prevList, nextList) {
    if (!Array.isArray(nextList) || !nextList.length) return prevList;
    const prevById = new Map((prevList || []).map((v) => [v.vehicleId, v]));
    return nextList.map((v) => mergeVehicleWithLastGood(prevById.get(v.vehicleId), v));
  }

  async function refreshVehicles(silent = false, opts = {}) {
    if (state.demo) {
      DEMO_VEHICLE.system.lastUpdatedMs = Date.now();
      renderAll();
      if (!silent) showToast('Preview telemetry refreshed', 'info');
      return;
    }
    if (!state.session) return;

    const btn = $('refresh-btn');
    btn.classList.add('is-refreshing');
    try {
      const activeVeh = currentVehicle();
      const needsWake = Boolean(
        opts &&
        opts.wake &&
        activeVeh &&
        activeVeh.vehicleId &&
        isIdleSleepState(activeVeh.system && activeVeh.system.powerState)
      );
      if (needsWake) {
        try {
          const wData = await apiPost('/api/command', {
            idToken: state.session.idToken,
            refreshToken: state.session.refreshToken,
            expiryTimeSec: state.session.expiryTimeSec,
            region: state.region,
            vehicleId: activeVeh.vehicleId,
            command: 'wakeup',
            params: {},
            autoWake: false,
          });
          if (wData && wData.session) {
            state.session = wData.session;
          }
          await new Promise((r) => setTimeout(r, 1200));
        } catch {
          // Proceed with refresh even if wake returns non-fatal error
        }
      }
      const data = await apiPost('/api/refresh', {
        idToken: state.session.idToken,
        refreshToken: state.session.refreshToken,
        expiryTimeSec: state.session.expiryTimeSec,
        region: state.region,
      });
      if (data.session) {
        state.session = data.session;
      }
      let sawSentinel = false;
      if (Array.isArray(data.vehicles) && data.vehicles.length) {
        sawSentinel = data.vehicles.some((v) => v.bmsSentinel);
        state.vehicles = mergeVehiclesList(state.vehicles, data.vehicles);
      }
      if (data.rawRedacted) {
        state.rawRedacted = data.rawRedacted;
      }
      persistSessionIfAllowed();
      renderAll();
      if (!silent) {
        showToast(
          sawSentinel
            ? 'BMS waking up — kept last valid battery reading'
            : 'Vehicle state updated',
          sawSentinel ? 'info' : 'success'
        );
      }
    } catch (err) {
      if (err.status === 401) {
        showToast('Session expired — please sign in again', 'error');
        signOut();
      } else if (!silent) {
        showToast(err.message || 'Refresh failed', 'error');
      }
    } finally {
      btn.classList.remove('is-refreshing');
    }
  }

  async function sendCommand(command, params = {}, label = 'Command sent', buttonEl = null) {
    const v = currentVehicle();
    if (!v) return;

    if (state.demo) {
      applyDemoMutation(v, command, params);
      renderAll();
      showToast(`${label} (preview mode)`, 'success');
      return;
    }

    if (buttonEl) buttonEl.classList.add('is-busy');
    try {
      const pwr = v.system && v.system.powerState;
      const updatedMs = Number(v.system && v.system.lastUpdatedMs) || 0;
      const isStale = !updatedMs || Date.now() - updatedMs > 180000;
      const shouldAutoWake = Boolean(
        state.prefs.autoWake &&
        command !== 'wakeup' &&
        (!pwr || isIdleSleepState(pwr) || isStale)
      );
      const data = await apiPost('/api/command', {
        idToken: state.session.idToken,
        refreshToken: state.session.refreshToken,
        expiryTimeSec: state.session.expiryTimeSec,
        region: state.region,
        vehicleId: v.vehicleId,
        command,
        params,
        autoWake: shouldAutoWake,
      });
      if (data.session) {
        state.session = data.session;
        persistSessionIfAllowed();
      }
      applyDemoMutation(v, command, params);
      renderAll();
      showToast(label, 'success');
      setTimeout(() => refreshVehicles(true), 3000);
      setTimeout(() => refreshVehicles(true), 8000);
    } catch (err) {
      renderAll();
      showToast(err.message || 'Command failed', 'error');
    } finally {
      if (buttonEl) buttonEl.classList.remove('is-busy');
    }
  }

  function applyDemoMutation(v, cmd, params) {
    switch (cmd) {
      case 'lock': v.body.doorLocks = 'LOCKED'; break;
      case 'unlock': v.body.doorLocks = 'UNLOCKED'; break;
      case 'frunk_open': v.body.frontCargo = 'OPEN'; break;
      case 'frunk_close': v.body.frontCargo = 'CLOSED'; break;
      case 'trunk_open': v.body.rearCargo = 'OPEN'; break;
      case 'trunk_close': v.body.rearCargo = 'CLOSED'; break;
      case 'charge_port_open': v.body.chargePort = 'OPEN'; break;
      case 'charge_port_close': v.body.chargePort = 'CLOSED'; break;
      case 'climate_on': v.hvac.power = 'HVAC_PRECONDITION'; break;
      case 'climate_keep': v.hvac.power = 'HVAC_KEEP_TEMP'; break;
      case 'climate_off': v.hvac.power = 'HVAC_OFF'; break;
      case 'defrost_on': v.hvac.defrost = 'DEFROST_ON'; break;
      case 'defrost_off': v.hvac.defrost = 'DEFROST_OFF'; break;
      case 'max_ac_on': v.hvac.maxAcStatus = 'MAX_AC_STATE_ON'; break;
      case 'max_ac_off': v.hvac.maxAcStatus = 'MAX_AC_STATE_OFF'; break;
      case 'creature_comfort_on': v.hvac.creatureComfort = 'CREATURE_COMFORT_MODE_ON'; break;
      case 'creature_comfort_off': v.hvac.creatureComfort = 'CREATURE_COMFORT_MODE_OFF'; break;
      case 'battery_precon_on': v.battery.preconditioningStatus = 'BATTERY_PRECON_ON'; break;
      case 'battery_precon_off': v.battery.preconditioningStatus = 'BATTERY_PRECON_OFF'; break;
      case 'set_charge_limit': v.charging.limitPercent = params.limitPercent; break;
      case 'set_ac_current_limit': v.charging.activeAcCurrentLimit = params.amps; break;
      case 'charge_start': v.charging.state = 'CHARGING'; v.charging.rateKw = 11.4; v.charging.rateMph = 34; break;
      case 'charge_stop': v.charging.state = 'STOPPED'; v.charging.rateKw = 0; v.charging.rateMph = 0; break;
      case 'steering_heater': v.hvac.steeringHeaterLevel = `STEERING_WHEEL_HEATER_LEVEL_${params.level || 'OFF'}`; break;
      case 'ride_height': v.body.rideHeight = `RIDE_HEIGHT_STATUS_${String(params.level).toUpperCase()}`; break;
      case 'sentry_on': v.sentry.isActive = true; v.sentry.enablement = 'SENTRY_STATE_ENABLED'; break;
      case 'sentry_off': v.sentry.isActive = false; v.sentry.enablement = 'SENTRY_STATE_DISABLED'; break;
      case 'sentry_deterrence_on': v.sentry.enhancedDeterrence = 'ENHANCED_DETERRENCE_ENABLED'; break;
      case 'sentry_deterrence_off': v.sentry.enhancedDeterrence = 'ENHANCED_DETERRENCE_DISABLED'; break;
      case 'keyless_driving_on': v.system.keylessDriving = 'KEYLESS_DRIVING_ON'; break;
      case 'keyless_driving_off': v.system.keylessDriving = 'KEYLESS_DRIVING_OFF'; break;
      case 'windows_vent': v.body.allWindows = 'ALL_WINDOW_POSITION_OPEN'; break;
      case 'windows_close': v.body.allWindows = 'ALL_WINDOW_POSITION_CLOSED'; break;
      case 'wakeup': v.system.powerState = 'POWER_STATE_WINK'; break;
      case 'seat_climate':
        if (params.driverHeat) v.hvac.seats.driverHeatBack = `SEAT_CLIMATE_MODE_${params.driverHeat.toUpperCase()}`;
        if (params.driverVent) v.hvac.seats.driverVentBack = `SEAT_CLIMATE_MODE_${params.driverVent.toUpperCase()}`;
        if (params.passengerHeat) v.hvac.seats.passengerHeatBack = `SEAT_CLIMATE_MODE_${params.passengerHeat.toUpperCase()}`;
        if (params.passengerVent) v.hvac.seats.passengerVentBack = `SEAT_CLIMATE_MODE_${params.passengerVent.toUpperCase()}`;
        if (params.rearLeftHeat) v.hvac.seats.rearLeftHeat = `SEAT_CLIMATE_MODE_${params.rearLeftHeat.toUpperCase()}`;
        if (params.rearCenterHeat) v.hvac.seats.rearCenterHeat = `SEAT_CLIMATE_MODE_${params.rearCenterHeat.toUpperCase()}`;
        if (params.rearRightHeat) v.hvac.seats.rearRightHeat = `SEAT_CLIMATE_MODE_${params.rearRightHeat.toUpperCase()}`;
        break;
      default: break;
    }
  }

  async function loadExtras() {
    const v = currentVehicle();
    if (!v) return;
    if (state.demo) {
      renderExtras({
        chargingSchedule: { schedule_on: true, start_time: '22:00', end_time: '06:00', weekday_on: false },
        otaHistory: [
          { version: '3.2.14', updateTime: '2026-11-18T08:12:00Z' },
          { version: '3.1.51', updateTime: '2026-09-24T06:40:00Z' },
          { version: '3.0.18', updateTime: '2026-07-02T05:15:00Z' },
        ],
        chargingRecords: [
          {
            startTime: Math.floor(Date.now() / 1000) - 86400 * 5,
            totalEnergyKwh: 64.2,
            chargeTimeSec: 1680,
            locationName: 'Electrify America — Kettleman City',
            locationCity: 'CA',
          },
          {
            startTime: Math.floor(Date.now() / 1000) - 86400 * 14,
            totalEnergyKwh: 51.8,
            chargeTimeSec: 1320,
            locationName: 'Tesla Supercharger V4 — Gilroy',
            locationCity: 'CA',
          },
        ],
        documents: {},
      });
      showToast('Loaded sample history & schedule', 'info');
      return;
    }

    try {
      const data = await apiPost('/api/extras', {
        idToken: state.session.idToken,
        refreshToken: state.session.refreshToken,
        expiryTimeSec: state.session.expiryTimeSec,
        region: state.region,
        vehicleId: v.vehicleId,
        vin: v.config.vin,
        emaId: v.config.emaId,
        model: v.config.model,
        softwareVersion: v.chassis.softwareVersion,
      });
      if (data.session) {
        state.session = data.session;
        persistSessionIfAllowed();
      }
      renderExtras(data);
      showToast('Synced schedule, OTA history & charging records', 'success');
    } catch (err) {
      showToast(err.message || 'Could not load extended data', 'error');
    }
  }

  function renderExtras(data) {
    state.extras = data;
    if (data.chargingSchedule) {
      $('sched-enabled').checked = Boolean(data.chargingSchedule.schedule_on);
      if (data.chargingSchedule.start_time) $('sched-start').value = data.chargingSchedule.start_time.slice(0, 5);
      if (data.chargingSchedule.end_time) $('sched-end').value = data.chargingSchedule.end_time.slice(0, 5);
      $('sched-weekday').checked = Boolean(data.chargingSchedule.weekday_on);
    }

    const otaEl = $('ota-history-list');
    if (data.otaHistory && data.otaHistory.length) {
      otaEl.innerHTML = [...data.otaHistory]
        .reverse()
        .map((entry) => {
          const dt = entry.updateTime ? new Date(entry.updateTime).toLocaleDateString() : '';
          return `<div class="record-item"><strong class="mono">${escapeHtml(entry.version)}</strong><span class="mono-muted">${escapeHtml(dt)}</span></div>`;
        })
        .join('');
    } else {
      otaEl.innerHTML = '<p class="muted-empty">No OTA history returned for this vehicle.</p>';
    }

    const docRow = $('doc-links-row');
    const links = [];
    if (data.documents && data.documents.releaseNotesUrl) {
      links.push(`<a class="btn btn-subtle btn-xs" target="_blank" rel="noopener noreferrer" href="${escapeHtml(data.documents.releaseNotesUrl)}">Release Notes PDF</a>`);
    }
    if (data.documents && data.documents.recallNoticeUrl) {
      links.push(`<a class="btn btn-subtle btn-xs" target="_blank" rel="noopener noreferrer" href="${escapeHtml(data.documents.recallNoticeUrl)}">Recall Notices</a>`);
    }
    docRow.innerHTML = links.join('');

    const cdrEl = $('cdr-list');
    if (data.chargingRecords && data.chargingRecords.length) {
      cdrEl.innerHTML = data.chargingRecords
        .map((r) => {
          const dt = r.startTime ? new Date(Number(r.startTime) * 1000).toLocaleDateString() : '';
          const mins = r.chargeTimeSec ? `${Math.round(r.chargeTimeSec / 60)} min` : '';
          return `
            <div class="record-item">
              <div>
                <strong>${escapeHtml(r.locationName || 'Public Charger')}</strong>
                <small>${escapeHtml([r.locationCity, dt, mins].filter(Boolean).join(' · '))}</small>
              </div>
              <span class="mono-strong">${r.totalEnergyKwh ? r.totalEnergyKwh.toFixed(1) + ' kWh' : '--'}</span>
            </div>`;
        })
        .join('');
    } else {
      cdrEl.innerHTML = '<p class="muted-empty">No public charging records found.</p>';
    }
  }

  async function sendDestinationToCar(rawInput) {
    const query = rawInput.trim();
    if (!query) return;
    let lat = null;
    let lon = null;
    let name = query;
    let address = query;

    const coordMatch = query.match(/^(-?\d{1,3}\.\d+)\s*,\s*(-?\d{1,3}\.\d+)$/);
    if (coordMatch) {
      lat = Number(coordMatch[1]);
      lon = Number(coordMatch[2]);
      name = 'Pinned Coordinates';
    } else {
      try {
        showToast('Looking up destination coordinates...', 'info');
        const res = await fetch(
          `https://nominatim.openstreetmap.org/search?format=json&limit=1&q=${encodeURIComponent(query)}`
        );
        const hits = await res.json();
        if (!hits || !hits.length) {
          showToast('Address not found — try entering lat, lon directly', 'error');
          return;
        }
        lat = Number(hits[0].lat);
        lon = Number(hits[0].lon);
        name = hits[0].name || query;
        address = hits[0].display_name || query;
      } catch {
        showToast('Could not geocode address — enter lat, lon coordinates instead', 'error');
        return;
      }
    }

    await sendCommand('share_trip', { latitude: lat, longitude: lon, name, address }, `Sent "${name}" to Gravity nav`);
  }

  function enterMainView() {
    document.documentElement.classList.add('has-session');
    $('auth-view').hidden = true;
    $('main-view').hidden = false;
    $('pref-auto-refresh').checked = state.prefs.autoRefresh;
    $('pref-auto-wake').checked = state.prefs.autoWake;
    if ($('pref-wake-on-open')) $('pref-wake-on-open').checked = state.prefs.wakeOnOpen !== false;
    if ($('pref-theme')) $('pref-theme').value = state.prefs.theme || 'system';
    if ($('pref-paint-color')) $('pref-paint-color').value = state.prefs.paintColor || 'auto';
    if ($('pref-appearance')) $('pref-appearance').value = state.prefs.appearance || 'auto';
    $('pref-api-url').value = state.prefs.customApiUrl || '';
    renderAll();
    syncAutoRefresh();
  }

  function clearWakeSettleTimers() {
    if (Array.isArray(state.wakeSettleTimers) && state.wakeSettleTimers.length) {
      state.wakeSettleTimers.forEach((id) => clearTimeout(id));
      state.wakeSettleTimers = [];
    }
  }

  function scheduleWakeSettle(vehicleId, prevUpdatedMs) {
    clearWakeSettleTimers();
    const delaysMs = [5000, 12000, 22000];
    let settled = false;

    for (const delay of delaysMs) {
      const tid = setTimeout(async () => {
        if (settled || state.demo || !state.session || document.visibilityState !== 'visible') {
          clearWakeSettleTimers();
          return;
        }
        await refreshVehicles(true);
        const v = currentVehicle();
        if (!v || (vehicleId && v.vehicleId !== vehicleId)) {
          settled = true;
          clearWakeSettleTimers();
          return;
        }
        const nowAwake = !isIdleSleepState(v.system && v.system.powerState);
        const nowUpdatedMs = Number(v.system && v.system.lastUpdatedMs) || 0;
        const freshTelemetry = prevUpdatedMs > 0 ? nowUpdatedMs > prevUpdatedMs : nowAwake;
        if (nowAwake || freshTelemetry) {
          settled = true;
          clearWakeSettleTimers();
          showToast('Gravity awake — telemetry updated', 'success');
        }
      }, delay);
      state.wakeSettleTimers.push(tid);
    }
  }

  async function maybeWakeIfAsleepAfterRefresh() {
    if (state.demo || !state.session || state.prefs.wakeOnOpen === false) return;
    if (document.visibilityState !== 'visible') return;
    const v = currentVehicle();
    if (!v || !v.vehicleId) return;
    if (!isIdleSleepState(v.system && v.system.powerState)) return;

    // 2-minute cooldown so quick app switching never spams wakes
    if (Date.now() - state.lastOpenWakeAt < 120000) return;
    state.lastOpenWakeAt = Date.now();

    const prevUpdatedMs = Number(v.system && v.system.lastUpdatedMs) || 0;
    showToast('Waking Gravity for fresh telemetry…', 'info');
    try {
      const wData = await apiPost('/api/command', {
        idToken: state.session.idToken,
        refreshToken: state.session.refreshToken,
        expiryTimeSec: state.session.expiryTimeSec,
        region: state.region,
        vehicleId: v.vehicleId,
        command: 'wakeup',
        params: {},
        autoWake: false,
      });
      if (wData && wData.session) {
        state.session = wData.session;
        persistSessionIfAllowed();
      }
      scheduleWakeSettle(v.vehicleId, prevUpdatedMs);
    } catch {
      // Non-fatal; cached state is already displayed
    }
  }

  async function handleAppResume() {
    if (state.demo || !state.session || state.openRefreshInFlight) return;
    if (document.visibilityState !== 'visible') return;
    // Debounce rapid visibilitychange/pageshow bursts or quick app switches (<15s)
    if (Date.now() - state.lastOpenRefreshAt < 15000) return;

    state.openRefreshInFlight = true;
    state.lastOpenRefreshAt = Date.now();
    try {
      await refreshVehicles(true);
      await maybeWakeIfAsleepAfterRefresh();
    } finally {
      state.openRefreshInFlight = false;
    }
  }

  function signOut() {
    clearWakeSettleTimers();
    clearSavedSession();
    document.documentElement.classList.remove('has-session');
    state.demo = false;
    state.session = null;
    state.vehicles = [];
    state.rawRedacted = null;
    if (state.autoRefreshTimer) {
      clearInterval(state.autoRefreshTimer);
      state.autoRefreshTimer = null;
      state.autoRefreshMode = null;
    }
    $('main-view').hidden = true;
    $('auth-view').hidden = false;
    $('login-password').value = '';
  }

  function syncAutoRefresh() {
    const v = currentVehicle();
    const climateRunning = Boolean(v && v.hvac && isActiveHvac(v.hvac.power));
    let desiredMode = null;
    if (!state.demo && state.session) {
      if (climateRunning) desiredMode = 'climate';
      else if (state.prefs.autoRefresh) desiredMode = 'normal';
    }
    if (desiredMode === state.autoRefreshMode && (desiredMode === null || state.autoRefreshTimer)) {
      return;
    }
    if (state.autoRefreshTimer) {
      clearInterval(state.autoRefreshTimer);
      state.autoRefreshTimer = null;
    }
    state.autoRefreshMode = desiredMode;
    if (desiredMode === 'climate') {
      // Refresh every 45s (at least once a minute) and wake the car while cabin climate is running
      state.autoRefreshTimer = setInterval(() => {
        if (document.visibilityState === 'visible') {
          refreshVehicles(true, { wake: true });
        }
      }, 45000);
    } else if (desiredMode === 'normal') {
      state.autoRefreshTimer = setInterval(() => {
        if (document.visibilityState === 'visible') {
          refreshVehicles(true);
        }
      }, 60000);
    }
  }

  function switchTab(tabName) {
    document.querySelectorAll('.tab-panel').forEach((p) => {
      p.classList.toggle('active', p.id === `tab-${tabName}`);
    });
    document.querySelectorAll('[data-tab]').forEach((btn) => {
      btn.classList.toggle('active', btn.dataset.tab === tabName);
    });
    window.scrollTo({ top: 0, behavior: 'smooth' });
    if (tabName === 'trends' && typeof window.loadLucidTrends === 'function') {
      window.loadLucidTrends({ isDemo: state.demo, unit: state.prefs.unit });
    }
  }

  function bindEvents() {
    // Password visibility
    $('toggle-password-btn').addEventListener('click', () => {
      const inp = $('login-password');
      const showing = inp.type === 'text';
      inp.type = showing ? 'password' : 'text';
      $('toggle-password-btn').textContent = showing ? 'Show' : 'Hide';
    });

    // Login form
    $('login-form').addEventListener('submit', (e) => {
      e.preventDefault();
      handleLogin($('login-email').value, $('login-password').value, $('login-region').value);
    });

    // Demo mode
    $('demo-mode-btn').addEventListener('click', () => {
      state.demo = true;
      state.vehicles = [structuredClone(DEMO_VEHICLE)];
      state.selectedVehicleIndex = 0;
      state.rawRedacted = DEMO_VEHICLE.rawRedacted;
      enterMainView();
      showToast('Previewing sample Lucid Gravity GT telemetry', 'info');
    });

    $('sign-in-live-btn').addEventListener('click', () => {
      signOut();
    });

    // Navigation
    document.querySelectorAll('[data-tab]').forEach((btn) => {
      btn.addEventListener('click', () => switchTab(btn.dataset.tab));
    });

    // Unit toggle
    document.querySelectorAll('.unit-btn').forEach((btn) => {
      btn.addEventListener('click', () => {
        state.prefs.unit = btn.dataset.unit;
        savePrefs();
        renderAll();
        if (typeof window.rerenderLucidTrends === 'function') {
          window.rerenderLucidTrends({ unit: state.prefs.unit });
        }
      });
    });

    // Vehicle switcher
    $('vehicle-select').addEventListener('change', (e) => {
      state.selectedVehicleIndex = Number(e.target.value) || 0;
      renderAll();
    });

    // Refresh
    $('refresh-btn').addEventListener('click', () => refreshVehicles(false));

    // Direct commands & smart toggles
    document.querySelectorAll('[data-cmd]').forEach((btn) => {
      btn.addEventListener('click', () => {
        const v = currentVehicle();
        if (!v) return;
        const cmd = btn.dataset.cmd;
        if (cmd === 'toggle_lock') {
          const locked = isLocked(v.body.doorLocks);
          sendCommand(locked ? 'unlock' : 'lock', {}, locked ? 'Doors unlocked' : 'Doors locked', btn);
        } else if (cmd === 'toggle_climate') {
          const active = isActiveHvac(v.hvac.power);
          sendCommand(
            active ? 'climate_off' : 'climate_on',
            active ? {} : { tempC: state.targetTempC },
            active ? 'Climate turned off' : 'Cabin preconditioning started',
            btn
          );
        } else if (cmd === 'toggle_frunk') {
          const open = isOpenClosure(resolveTrustedClosures(v).frontCargo);
          sendCommand(open ? 'frunk_close' : 'frunk_open', {}, open ? 'Closing frunk' : 'Opening frunk', btn);
        } else if (cmd === 'toggle_trunk') {
          const open = isOpenClosure(resolveTrustedClosures(v).rearCargo);
          sendCommand(open ? 'trunk_close' : 'trunk_open', {}, open ? 'Closing trunk' : 'Opening trunk', btn);
        } else if (cmd === 'toggle_charge_port') {
          const open = isOpenClosure(resolveTrustedClosures(v).chargePort);
          sendCommand(open ? 'charge_port_close' : 'charge_port_open', {}, open ? 'Closing charge port' : 'Opening charge port', btn);
        } else if (cmd === 'toggle_defrost') {
          const on = String(v.hvac.defrost || '').includes('ON');
          sendCommand(on ? 'defrost_off' : 'defrost_on', {}, on ? 'Defrost off' : 'Defrost on', btn);
        } else if (cmd === 'toggle_max_ac') {
          const on = String(v.hvac.maxAcStatus || '').includes('ON');
          sendCommand(on ? 'max_ac_off' : 'max_ac_on', {}, on ? 'Max A/C off' : 'Max A/C on', btn);
        } else if (cmd === 'toggle_creature') {
          const on = String(v.hvac.creatureComfort || '').includes('ON');
          sendCommand(on ? 'creature_comfort_off' : 'creature_comfort_on', {}, on ? 'Creature Comfort off' : 'Creature Comfort enabled', btn);
        } else if (cmd === 'toggle_keyless') {
          const on = String(v.system.keylessDriving || '').includes('ON');
          sendCommand(on ? 'keyless_driving_off' : 'keyless_driving_on', {}, on ? 'Keyless driving disabled' : 'Keyless driving enabled', btn);
        } else {
          sendCommand(cmd, {}, formatLabel(cmd), btn);
        }
      });
    });

    // Charge limit & AC amps
    $('charge-limit-slider').addEventListener('input', (e) => {
      $('charge-limit-value').textContent = `${e.target.value}%`;
    });
    $('apply-charge-limit-btn').addEventListener('click', () => {
      const val = Number($('charge-limit-slider').value);
      sendCommand('set_charge_limit', { limitPercent: val }, `Charge limit set to ${val}%`);
    });

    $('ac-amps-slider').addEventListener('input', (e) => {
      $('ac-amps-value').textContent = `${e.target.value} A`;
    });
    $('apply-ac-amps-btn').addEventListener('click', () => {
      const amps = Number($('ac-amps-slider').value);
      sendCommand('set_ac_current_limit', { amps }, `AC current limit set to ${amps} A`);
    });

    // Schedule
    $('schedule-form').addEventListener('submit', (e) => {
      e.preventDefault();
      sendCommand(
        'set_charging_schedule',
        {
          scheduleOn: $('sched-enabled').checked,
          startTime: $('sched-start').value || '22:00',
          endTime: $('sched-end').value || '06:00',
          weekdayOn: $('sched-weekday').checked,
        },
        'Charging schedule updated'
      );
    });

    // Extras loaders
    $('load-extras-btn-1').addEventListener('click', loadExtras);
    $('load-cdrs-btn').addEventListener('click', loadExtras);
    $('load-ota-btn').addEventListener('click', loadExtras);

    // Snapshots
    $('save-snapshot-btn').addEventListener('click', saveCurrentSnapshot);
    $('export-snapshots-btn').addEventListener('click', exportSnapshotsCsv);

    // Climate stepper & HIG mode segmented control
    const commitTargetTempIfActive = () => {
      state.targetTempEditedAt = Date.now();
      renderAll();
      const v = currentVehicle();
      if (!v || !v.hvac || !isActiveHvac(v.hvac.power)) return;
      if (state.tempCommitTimer) clearTimeout(state.tempCommitTimer);
      state.tempCommitTimer = setTimeout(() => {
        state.tempCommitTimer = null;
        const cur = currentVehicle();
        if (!cur || !cur.hvac || !isActiveHvac(cur.hvac.power)) return;
        const pwr = String(cur.hvac.power || '').toUpperCase();
        const isKeep = pwr.includes('KEEP') || pwr === '6';
        const disp =
          state.prefs.unit === 'mi'
            ? `${Math.round((state.targetTempC * 9) / 5 + 32)}\u00B0F`
            : `${state.targetTempC.toFixed(1)}\u00B0C`;
        sendCommand(
          isKeep ? 'climate_keep' : 'climate_on',
          { tempC: state.targetTempC },
          `Target temperature set to ${disp}`
        );
      }, 650);
    };
    $('temp-down-btn').addEventListener('click', () => {
      if (state.prefs.unit === 'mi') {
        const nextF = Math.max(59, Math.round((state.targetTempC * 9) / 5 + 32) - 1);
        state.targetTempC = ((nextF - 32) * 5) / 9;
      } else {
        state.targetTempC = Math.max(15, Number((state.targetTempC - 0.5).toFixed(1)));
      }
      commitTargetTempIfActive();
    });
    $('temp-up-btn').addEventListener('click', () => {
      if (state.prefs.unit === 'mi') {
        const nextF = Math.min(86, Math.round((state.targetTempC * 9) / 5 + 32) + 1);
        state.targetTempC = ((nextF - 32) * 5) / 9;
      } else {
        state.targetTempC = Math.min(30, Number((state.targetTempC + 0.5).toFixed(1)));
      }
      commitTargetTempIfActive();
    });
    document.querySelectorAll('[data-climate-mode]').forEach((btn) => {
      btn.addEventListener('click', () => {
        const mode = btn.dataset.climateMode;
        if (mode === 'off') {
          sendCommand('climate_off', {}, 'Cabin climate turned off');
        } else if (mode === 'precondition') {
          sendCommand('climate_on', { tempC: state.targetTempC }, 'Cabin preconditioning started');
        } else if (mode === 'keep') {
          sendCommand('climate_keep', { tempC: state.targetTempC }, 'Keep Temp enabled');
        }
      });
    });

    // Apple HIG Binary Toggle Switches
    const bindSwitch = (id, onCmd, offCmd, onLabel, offLabel) => {
      const el = $(id);
      if (!el) return;
      el.addEventListener('change', () => {
        const nextOn = el.checked;
        sendCommand(nextOn ? onCmd : offCmd, {}, nextOn ? onLabel : offLabel);
      });
    };
    bindSwitch('switch-charging', 'charge_start', 'charge_stop', 'Charging started', 'Charging stopped');
    bindSwitch('switch-battery-precon', 'battery_precon_on', 'battery_precon_off', 'Battery preconditioning started', 'Battery preconditioning stopped');
    bindSwitch('switch-defrost', 'defrost_on', 'defrost_off', 'Defrost turned on', 'Defrost turned off');
    bindSwitch('switch-max-ac', 'max_ac_on', 'max_ac_off', 'Max A/C turned on', 'Max A/C turned off');
    bindSwitch('switch-creature', 'creature_comfort_on', 'creature_comfort_off', 'Creature Comfort enabled', 'Creature Comfort turned off');
    bindSwitch('switch-keyless', 'keyless_driving_on', 'keyless_driving_off', 'Keyless driving enabled', 'Keyless driving disabled');
    bindSwitch('switch-sentry', 'sentry_on', 'sentry_off', 'Halo / Sentry Mode enabled', 'Halo / Sentry Mode disabled');
    bindSwitch('switch-deterrence', 'sentry_deterrence_on', 'sentry_deterrence_off', 'Enhanced Deterrence enabled', 'Enhanced Deterrence disabled');

    // All Windows segmented control
    document.querySelectorAll('[data-windows]').forEach((btn) => {
      btn.addEventListener('click', () => {
        const action = btn.dataset.windows;
        if (action === 'vent') {
          sendCommand('windows_vent', {}, 'Venting all windows');
        } else {
          sendCommand('windows_close', {}, 'Closing all windows');
        }
      });
    });

    // Steering heater
    document.querySelectorAll('[data-steer]').forEach((btn) => {
      btn.addEventListener('click', () => {
        const level = Number(btn.dataset.steer);
        sendCommand('steering_heater', { level }, `Steering wheel heater: ${['Off', 'Low', 'Med', 'High'][level]}`);
      });
    });

    // Seats cycle
    const SEAT_CYCLE = ['off', 'low', 'medium', 'high'];
    document.querySelectorAll('[data-seat]').forEach((btn) => {
      btn.addEventListener('click', () => {
        const seatKey = btn.dataset.seat;
        const lblEl = $(`seat-${seatKey}`);
        const cur = (lblEl ? lblEl.textContent : 'Off').toLowerCase();
        const normCur = cur === 'med' ? 'medium' : cur;
        const next = SEAT_CYCLE[(SEAT_CYCLE.indexOf(normCur) + 1) % SEAT_CYCLE.length];
        sendCommand('seat_climate', { [seatKey]: next }, `Seat climate updated (${next})`);
      });
    });

    // Ride height
    document.querySelectorAll('[data-ride]').forEach((btn) => {
      btn.addEventListener('click', () => {
        const level = btn.dataset.ride;
        sendCommand('ride_height', { level }, `Ride height set to ${formatLabel(level)}`);
      });
    });

    // Share Trip & Favorites
    $('share-trip-form').addEventListener('submit', (e) => {
      e.preventDefault();
      sendDestinationToCar($('trip-query').value);
    });
    $('save-fav-trip-btn').addEventListener('click', () => {
      const q = $('trip-query').value.trim();
      if (!q) {
        showToast('Enter an address or coordinates first', 'error');
        return;
      }
      const favs = getFavTrips();
      favs.unshift({ label: q.slice(0, 28), query: q });
      localStorage.setItem(STORAGE_KEYS.favTrips, JSON.stringify(favs.slice(0, 12)));
      renderFavTrips();
      showToast('Saved favorite destination', 'success');
    });

    // VIN reveal & Raw JSON filter/copy
    $('reveal-vin-btn').addEventListener('click', () => {
      state.vinRevealed = !state.vinRevealed;
      renderAll();
    });
    $('raw-filter-input').addEventListener('input', renderRawJson);
    $('copy-raw-btn').addEventListener('click', async () => {
      try {
        await navigator.clipboard.writeText($('raw-json-pre').textContent);
        showToast('Copied redacted JSON to clipboard', 'success');
      } catch {
        showToast('Copy failed — select text manually', 'error');
      }
    });

    // Copy / Download Scriptable iOS Home Screen Widget
    const buildScriptableWidget = () => {
      const v = currentVehicle();
      const apiBase =
        getApiBase() ||
        (window.LUCID_APP_CONFIG && window.LUCID_APP_CONFIG.defaultApiBaseUrl) ||
        window.location.origin;
      const refreshToken = (state.session && state.session.refreshToken) || '';
      const vehicleId = (v && v.vehicleId && !state.demo) ? v.vehicleId : '';
      const region = state.region || 'us';
      const unit = state.prefs.unit || 'mi';
      const defaultTempC = state.targetTempC || DEFAULT_TEMP_C;
      const paintFile = resolvePaintAsset(v, 'cutout');
      const heroImageUrl = `https://noahric.dev/lucid/assets/${paintFile}`;

      return `// Variables used by Scriptable.
// These must be at the very top of the file. Do not edit.
// icon-color: deep-gray; icon-glyph: car;
//
// Lucid Gravity — iOS Home Screen Widget (Medium / Small / Large)
// Displays Estimated Range (mi), Battery %, live Charging Rate & ETA,
// plus interactive Unlock, Climate, and Keyless Drive quick actions.

const CONFIG = {
  apiBase: ${JSON.stringify(apiBase)},
  appUrl: "https://noahric.dev/lucid/",
  heroImageUrl: ${JSON.stringify(heroImageUrl)},
  region: ${JSON.stringify(region)},
  vehicleId: ${JSON.stringify(vehicleId)},
  refreshToken: ${JSON.stringify(refreshToken)},
  unit: ${JSON.stringify(unit)}, // "mi" or "km"
  climateTempC: ${JSON.stringify(defaultTempC)},
  coldBatteryTempC: 4.5, // ~40°F cell temp threshold (or BMS unavailable_range >= 1 km)
  autoWake: true,
};

const KM_TO_MI = 0.6213711922;
const fm = FileManager.local();
const docsDir = fm.documentsDirectory();
const cacheDir = fm.cacheDirectory();
const statePath = fm.joinPath(docsDir, "gravity_widget_state_v2.json");
const legacyStatePath = fm.joinPath(cacheDir, "gravity_widget_state_v1.json");
const imgPath = fm.joinPath(docsDir, ${JSON.stringify('gravity_widget_' + paintFile)});

function loadCache() {
  try {
    if (fm.fileExists(statePath)) {
      return JSON.parse(fm.readString(statePath));
    }
    if (fm.fileExists(legacyStatePath)) {
      return JSON.parse(fm.readString(legacyStatePath));
    }
  } catch (e) {}
  return { session: null, vehicle: null, updatedAt: 0 };
}

function saveCache(obj) {
  try {
    fm.writeString(statePath, JSON.stringify(obj));
  } catch (e) {}
}

async function apiPost(path, body) {
  const req = new Request(CONFIG.apiBase + path);
  req.method = "POST";
  req.timeoutInterval = 22;
  req.headers = {
    "Content-Type": "application/json",
    "X-Lucid-Client": "scriptable-gravity-widget",
  };
  req.body = JSON.stringify(body);
  const res = await req.loadJSON();
  if (res && res.error) throw new Error(res.error);
  return res;
}

async function loadHeroImage() {
  try {
    if (fm.fileExists(imgPath)) {
      return fm.readImage(imgPath);
    }
    const req = new Request(CONFIG.heroImageUrl);
    req.timeoutInterval = 15;
    const img = await req.loadImage();
    if (img) {
      fm.writeImage(imgPath, img);
      return img;
    }
  } catch (e) {}
  return null;
}

function isEnumOn(raw) {
  const s = String(raw || "").toUpperCase().trim();
  if (!s || /(^|_)(OFF|DISABLED|UNAVAILABLE|INACTIVE|UNKNOWN|IDLE)$/.test(s)) return false;
  return /(^|_)(ON|ENABLED|ACTIVE)$/.test(s) || s === "TRUE";
}

function isLocked(v) {
  const s = String((v && v.body && v.body.doorLocks) || "").toUpperCase();
  return s === "2" || (s.includes("LOCKED") && !s.includes("UNLOCKED"));
}

function isClimateActive(v) {
  const s = String((v && v.hvac && v.hvac.power) || "").toUpperCase();
  return ["1", "3", "5", "6", "7"].includes(s) ||
    s.includes("ON") || s.includes("PRECONDITION") || s.includes("KEEP");
}

function isKeylessActive(v) {
  const raw = v && v.system && v.system.keylessDriving;
  return isEnumOn(raw) || String(raw) === "1";
}

function isCharging(v) {
  const s = String((v && v.charging && v.charging.state) || "").toUpperCase();
  return s === "8" || (s.includes("CHARGING") && !s.includes("NOT") && !s.includes("STOP"));
}

function isColdBattery(v) {
  if (!v || !v.battery) return false;
  if (v.battery.coldBattery === true) return true;
  const coldC = typeof CONFIG.coldBatteryTempC === "number" ? CONFIG.coldBatteryTempC : 4.5;
  const minC = v.battery.minCellTemp && v.battery.minCellTemp.c !== null && v.battery.minCellTemp.c !== undefined
    ? v.battery.minCellTemp.c
    : null;
  const unavailKm = v.range && v.range.unavailableRangeKm !== null && v.range.unavailableRangeKm !== undefined
    ? v.range.unavailableRangeKm
    : null;
  const hasColdUnavail = unavailKm !== null && unavailKm >= 1.0;
  if (minC !== null) {
    return minC <= coldC || (hasColdUnavail && minC <= 15);
  }
  const extC = v.cabin && !v.cabin.exteriorTempGlitch && v.cabin.exteriorTemp && v.cabin.exteriorTemp.c !== null
    ? v.cabin.exteriorTemp.c
    : null;
  return hasColdUnavail || (extC !== null && extC <= coldC);
}

function resolveTargetTempC(v) {
  if (
    v &&
    v.hvac &&
    v.hvac.setTemp &&
    v.hvac.setTemp.c !== null &&
    v.hvac.setTemp.c !== undefined &&
    isClimateActive(v)
  ) {
    return v.hvac.setTemp.c;
  }
  return Number(CONFIG.climateTempC || ((72 - 32) * 5) / 9);
}

function formatTargetTempShort(v) {
  const c = resolveTargetTempC(v);
  if (CONFIG.unit === "mi") {
    return Math.round((c * 9) / 5 + 32) + "\u00B0";
  }
  return c.toFixed(1) + "\u00B0";
}

function getClimateDirection(v) {
  const targetC = resolveTargetTempC(v);
  const inC =
    v && v.cabin && v.cabin.interiorTemp && v.cabin.interiorTemp.c !== null && v.cabin.interiorTemp.c !== undefined
      ? v.cabin.interiorTemp.c
      : null;
  if (inC !== null) {
    if (CONFIG.unit === "mi") {
      const inF = Math.round((inC * 9) / 5 + 32);
      const targetF = Math.round((targetC * 9) / 5 + 32);
      if (inF < targetF - 2) return "heating";
      if (inF > targetF + 2) return "cooling";
    } else {
      if (inC < targetC - 1.1) return "heating";
      if (inC > targetC + 1.1) return "cooling";
    }
  }
  return "on";
}

function waitMs(ms) {
  return new Promise((resolve) => {
    try {
      Timer.schedule(ms, false, resolve);
    } catch (e) {
      resolve();
    }
  });
}

function isIdleSleepPower(powerState) {
  const s = String(powerState || "").toUpperCase().trim();
  if (!s || s.includes("SLEEP_CHARGE") || s.includes("LIVE_CHARGE")) return false;
  return (
    s === "SLEEP" ||
    s === "POWER_STATE_SLEEP" ||
    s === "1" ||
    s === "SLEEP_UPDATE" ||
    s === "POWER_STATE_SLEEP_UPDATE" ||
    s === "8" ||
    s === "12" ||
    s === "POWER_STATE_12" ||
    s === "13" ||
    s === "POWER_STATE_13"
  );
}

async function fetchLiveVehicle(cache, wakeCar) {
  if (!CONFIG.refreshToken) {
    throw new Error("Sign in at noahric.dev/lucid first, then copy the widget script from Specs & API.");
  }
  let sess = cache.session || {};
  const wakeId = CONFIG.vehicleId || (cache.vehicle && cache.vehicle.vehicleId);
  const asleep = isIdleSleepPower(cache.vehicle && cache.vehicle.system && cache.vehicle.system.powerState);
  if (wakeCar && wakeId && asleep) {
    try {
      const wRes = await apiPost("/api/command", {
        idToken: sess.idToken || "",
        refreshToken: sess.refreshToken || CONFIG.refreshToken,
        expiryTimeSec: sess.expiryTimeSec || 0,
        region: CONFIG.region,
        vehicleId: wakeId,
        command: "wakeup",
        params: {},
        autoWake: false,
      });
      if (wRes && wRes.session) sess = wRes.session;
      await waitMs(1200);
    } catch (e) {}
  }
  const data = await apiPost("/api/refresh", {
    idToken: sess.idToken || "",
    refreshToken: sess.refreshToken || CONFIG.refreshToken,
    expiryTimeSec: sess.expiryTimeSec || 0,
    region: CONFIG.region,
  });
  const vehicles = Array.isArray(data.vehicles) ? data.vehicles : [];
  let chosen =
    (CONFIG.vehicleId && vehicles.find((x) => x.vehicleId === CONFIG.vehicleId)) ||
    vehicles[0] ||
    cache.vehicle;
  const prev = cache.vehicle;
  if (chosen && prev && prev.vehicleId === chosen.vehicleId) {
    if (chosen.bmsSentinel || !chosen.battery || chosen.battery.chargePercent === null) {
      const prevSoc = prev.battery && prev.battery.chargePercent;
      const prevValid = prevSoc !== null && prevSoc !== undefined && prevSoc >= 0 && prevSoc <= 100;
      if (prevValid) {
        chosen = {
          ...chosen,
          battery: {
            ...chosen.battery,
            chargePercent: chosen.battery.chargePercent ?? prev.battery.chargePercent,
            kwhr: chosen.battery.kwhr ?? prev.battery.kwhr,
            capacityKwhr: chosen.battery.capacityKwhr ?? prev.battery.capacityKwhr,
            minCellTemp: chosen.battery.minCellTemp ?? prev.battery.minCellTemp,
            maxCellTemp: chosen.battery.maxCellTemp ?? prev.battery.maxCellTemp,
            coldBattery: chosen.battery.coldBattery ?? prev.battery.coldBattery,
          },
          range: {
            ...chosen.range,
            estimatedRangeKm: chosen.range.estimatedRangeKm ?? prev.range.estimatedRangeKm,
            estimatedRangeMi: chosen.range.estimatedRangeMi ?? prev.range.estimatedRangeMi,
            epaRangeKm: chosen.range.epaRangeKm ?? prev.range.epaRangeKm,
            epaRangeMi: chosen.range.epaRangeMi ?? prev.range.epaRangeMi,
            unavailableRangeKm: chosen.range.unavailableRangeKm ?? prev.range.unavailableRangeKm,
            unavailableRangeMi: chosen.range.unavailableRangeMi ?? prev.range.unavailableRangeMi,
          },
        };
      }
    }
    if (chosen.charging && chosen.charging.limitPercent === null && prev.charging && prev.charging.limitPercent !== null) {
      chosen = { ...chosen, charging: { ...chosen.charging, limitPercent: prev.charging.limitPercent } };
    }
    if (chosen.cabin && prev.cabin && (chosen.cabin.interiorTemp === null || chosen.cabin.exteriorTemp === null)) {
      chosen = {
        ...chosen,
        cabin: {
          ...chosen.cabin,
          interiorTemp: chosen.cabin.interiorTemp ?? prev.cabin.interiorTemp,
          exteriorTemp: chosen.cabin.exteriorTemp ?? prev.cabin.exteriorTemp,
        },
      };
    }
  }
  const nextCache = {
    session: data.session || sess,
    vehicle: chosen,
    updatedAt: Date.now(),
  };
  saveCache(nextCache);
  return nextCache;
}

async function runAction(actionName) {
  const cache = loadCache();
  let current = cache;
  if (!current.vehicle) {
    current = await fetchLiveVehicle(cache);
  }
  const v = current.vehicle;
  if (!v || !v.vehicleId) throw new Error("No vehicle found");

  let command = actionName;
  let params = {};
  let toastTitle = "Gravity";
  let toastBody = "Command sent";

  if (actionName === "toggle_lock") {
    const locked = isLocked(v);
    command = locked ? "unlock" : "lock";
    toastBody = locked ? "Doors unlocked" : "Doors locked";
  } else if (actionName === "toggle_climate") {
    const active = isClimateActive(v);
    command = active ? "climate_off" : "climate_on";
    if (!active) params = { tempC: CONFIG.climateTempC };
    const dir = getClimateDirection(v);
    const targetStr = formatTargetTempShort() + (CONFIG.unit === "mi" ? "F" : "C");
    toastBody = active
      ? "Cabin climate turned off"
      : dir === "heating"
        ? "Heating cabin to " + targetStr
        : dir === "cooling"
          ? "Cooling cabin to " + targetStr
          : "Cabin climate set to " + targetStr;
  } else if (actionName === "toggle_keyless") {
    const active = isKeylessActive(v);
    command = active ? "keyless_driving_off" : "keyless_driving_on";
    toastBody = active ? "Keyless Drive turned off" : "Keyless Drive enabled";
  }

  const sess = current.session || {};
  const pwr = v.system && v.system.powerState;
  const updatedMs = Number((v.system && v.system.lastUpdatedMs) || current.updatedAt) || 0;
  const isStale = !updatedMs || Date.now() - updatedMs > 180000;
  const shouldAutoWake = Boolean(
    CONFIG.autoWake &&
    command !== "wakeup" &&
    (!pwr || isIdleSleepPower(pwr) || isStale)
  );
  const res = await apiPost("/api/command", {
    idToken: sess.idToken || "",
    refreshToken: sess.refreshToken || CONFIG.refreshToken,
    expiryTimeSec: sess.expiryTimeSec || 0,
    region: CONFIG.region,
    vehicleId: v.vehicleId,
    command,
    params,
    autoWake: shouldAutoWake,
  });

  if (res && res.session) {
    current.session = res.session;
    saveCache(current);
  }

  // Optimistically update cached state so widget reflects change right away
  v.body = v.body || {};
  v.hvac = v.hvac || {};
  v.system = v.system || {};
  if (command === "unlock") v.body.doorLocks = "UNLOCKED";
  if (command === "lock") v.body.doorLocks = "LOCKED";
  if (command === "climate_on") v.hvac.power = "HVAC_PRECONDITION";
  if (command === "climate_off") v.hvac.power = "HVAC_OFF";
  if (command === "keyless_driving_on") v.system.keylessDriving = "KEYLESS_DRIVING_ON";
  if (command === "keyless_driving_off") v.system.keylessDriving = "KEYLESS_DRIVING_OFF";
  current.lastActionAt = Date.now();
  saveCache(current);

  try {
    const n = new Notification();
    n.title = toastTitle;
    n.body = toastBody;
    await n.schedule();
  } catch (e) {}
  return current;
}

function dyn(lightHex, darkHex, lightAlpha, darkAlpha) {
  const l = lightAlpha !== undefined ? new Color(lightHex, lightAlpha) : new Color(lightHex);
  const d = darkAlpha !== undefined ? new Color(darkHex, darkAlpha) : new Color(darkHex);
  return Color.dynamic(l, d);
}

function drawSocBar(pct, limitPct, charging, width, coldBattery, unavailPct) {
  const w = width || 156;
  const h = 7;
  const ctx = new DrawContext();
  ctx.size = new Size(w, h);
  ctx.opaque = false;
  ctx.respectScreenScale = true;

  // Appearance-agnostic mid-contrast track & fills readable in both Light and Dark Mode
  const track = new Path();
  track.addRoundedRect(new Rect(0, 1, w, h - 2), 3, 3);
  ctx.addPath(track);
  ctx.setFillColor(new Color("#8892a4", 0.30));
  ctx.fillPath();

  const fillW = Math.max(4, Math.min(w, (Math.max(0, Math.min(100, Number(pct) || 0)) / 100) * w));
  const fill = new Path();
  fill.addRoundedRect(new Rect(0, 1, fillW, h - 2), 3, 3);
  ctx.addPath(fill);
  ctx.setFillColor(new Color(charging ? "#2fb37c" : "#cfa45c"));
  ctx.fillPath();

  // When cold-soaked with unavailable range, tint the locked-away portion icy blue like the Lucid app
  if (coldBattery && unavailPct > 0 && fillW > 8) {
    const coldW = Math.max(4, Math.min(fillW * 0.45, (unavailPct / 100) * w));
    const coldPath = new Path();
    coldPath.addRoundedRect(new Rect(fillW - coldW, 1, coldW, h - 2), 3, 3);
    ctx.addPath(coldPath);
    ctx.setFillColor(new Color("#38bdf8"));
    ctx.fillPath();
  }

  // Only draw the charge-limit tick when the API reports a real cap below 100% (dual-tone for light/dark legibility)
  if (limitPct !== null && limitPct !== undefined && limitPct >= 50 && limitPct < 100) {
    const limX = Math.max(2, Math.min(w - 3, (limitPct / 100) * w));
    ctx.setFillColor(new Color("#1e293b", 0.75));
    ctx.fillRect(new Rect(limX - 0.5, 0, 2.5, h));
    ctx.setFillColor(new Color("#ffffff", 0.92));
    ctx.fillRect(new Rect(limX, 0.5, 1.5, h - 1));
  }

  return ctx.getImage();
}

function formatTempShort(t) {
  if (!t || t.c === null || t.c === undefined) return null;
  return (CONFIG.unit === "mi" ? Math.round(t.f) : Math.round(t.c)) + "\\u00B0";
}

function formatDuration(mins) {
  if (mins === null || mins === undefined) return "";
  if (mins < 60) return mins + "m";
  return Math.floor(mins / 60) + "h " + (mins % 60) + "m";
}

function formatEtaShort(mins) {
  if (mins === null || mins === undefined) return "";
  const d = new Date(Date.now() + mins * 60000);
  const h = d.getHours();
  const m = String(d.getMinutes()).padStart(2, "0");
  const ampm = h >= 12 ? "p" : "a";
  const h12 = h % 12 || 12;
  return h12 + ":" + m + ampm;
}

function addActionButton(parentStack, symbolName, fallbackSymbol, label, active, actionKey, tone) {
  const btn = parentStack.addStack();
  btn.layoutHorizontally();
  btn.centerAlignContent();
  btn.cornerRadius = 11;
  let bg = dyn("#0f172a", "#ffffff", 0.06, 0.14);
  let border = dyn("#0f172a", "#ffffff", 0.12, 0.20);
  let fg = dyn("#14171f", "#ffffff");
  if (active) {
    if (tone === "heat") {
      bg = dyn("#ea580c", "#fb923c", 0.16, 0.28);
      border = dyn("#ea580c", "#fb923c", 0.45, 0.65);
      fg = dyn("#c2410c", "#fdba74");
    } else if (tone === "cool") {
      bg = dyn("#0284c7", "#38bdf8", 0.16, 0.28);
      border = dyn("#0284c7", "#7dd3fc", 0.45, 0.65);
      fg = dyn("#0369a1", "#bae6fd");
    } else {
      bg = dyn("#b88d44", "#e6c896", 0.18, 0.28);
      border = dyn("#a87d36", "#f0d7a8", 0.45, 0.65);
      fg = dyn("#7d5b1f", "#f5dfb8");
    }
  }
  btn.backgroundColor = bg;
  btn.borderWidth = 1;
  btn.borderColor = border;
  btn.setPadding(7, 6, 7, 6);
  btn.size = new Size(0, 34);
  if (typeof btn.setAction === "function") {
    btn.setAction(label, { id: actionKey });
  } else {
    btn.url = URLScheme.forRunningScript() + "?action=" + encodeURIComponent(actionKey);
  }

  btn.addSpacer();
  const sym = SFSymbol.named(symbolName) || SFSymbol.named(fallbackSymbol);
  if (sym) {
    sym.applyMediumWeight();
    const img = btn.addImage(sym.image);
    img.imageSize = new Size(14, 14);
    img.tintColor = fg;
    btn.addSpacer(4);
  }
  const txt = btn.addText(label);
  txt.font = Font.semiboldSystemFont(11.5);
  txt.textColor = fg;
  txt.lineLimit = 1;
  txt.minimumScaleFactor = 0.75;
  btn.addSpacer();
}

async function buildWidget(v, stale, updatedAt) {
  const w = new ListWidget();
  w.url = CONFIG.appUrl;
  w.setPadding(12, 14, 12, 14);

  const grad = new LinearGradient();
  grad.locations = [0, 1];
  grad.colors = [dyn("#f8f9fb", "#3a414f"), dyn("#eef0f4", "#2a303b")];
  w.backgroundGradient = grad;

  if (!v) {
    w.refreshAfterDate = new Date(Date.now() + 1000 * 60 * 10);
    const t = w.addText("Gravity");
    t.font = Font.boldSystemFont(16);
    t.textColor = dyn("#14171f", "#ffffff");
    const sub = w.addText("Tap to sign in at noahric.dev/lucid");
    sub.font = Font.systemFont(12);
    sub.textColor = dyn("#565e6d", "#cfd5df");
    return w;
  }

  const isSmall = config.widgetFamily === "small";
  const estKm = v.range && v.range.estimatedRangeKm !== null ? v.range.estimatedRangeKm : v.range && v.range.epaRangeKm;
  const estVal = estKm !== null && estKm !== undefined
    ? Math.round(CONFIG.unit === "mi" ? estKm * KM_TO_MI : estKm)
    : "--";
  const soc = v.battery && v.battery.chargePercent !== null ? Math.floor(v.battery.chargePercent) : "--";
  const limitPct =
    v.charging && v.charging.limitPercent !== null && v.charging.limitPercent !== undefined
      ? v.charging.limitPercent
      : null;
  const charging = isCharging(v);
  const cold = isColdBattery(v);
  const unavailKm = v.range && v.range.unavailableRangeKm !== null && v.range.unavailableRangeKm >= 1.0
    ? v.range.unavailableRangeKm
    : 0;
  const epaKm = v.range && v.range.epaRangeKm ? v.range.epaRangeKm : 0;
  const unavailPct =
    unavailKm > 0 && epaKm > 0 && typeof soc === "number"
      ? Math.min(soc, (unavailKm / (epaKm + unavailKm)) * soc)
      : 0;
  const locked = isLocked(v);
  const climateOn = isClimateActive(v);
  const climateDir = getClimateDirection(v);
  const targetShort = formatTargetTempShort(v);
  const keylessOn = isKeylessActive(v);

  // Request 1-minute refresh cadence while cabin climate is running (10 min otherwise)
  w.refreshAfterDate = new Date(Date.now() + 1000 * 60 * (climateOn ? 1 : 10));

  const heroImg = isSmall ? null : await loadHeroImage();

  // TOP ROW: Telemetry (left) + Gravity photo (right)
  const top = w.addStack();
  top.layoutHorizontally();
  top.topAlignContent();

  const left = top.addStack();
  left.layoutVertically();

  // Header line: Vehicle Name + inline Refresh pill (+ offline icon if cached)
  const headRow = left.addStack();
  headRow.layoutHorizontally();
  headRow.centerAlignContent();
  const titleTxt = headRow.addText(((v.config && v.config.nickname) || "Gravity").toUpperCase());
  titleTxt.font = Font.boldSystemFont(10.5);
  titleTxt.textColor = dyn("#967236", "#ebd3a8");
  titleTxt.lineLimit = 1;
  titleTxt.minimumScaleFactor = 0.75;
  headRow.addSpacer(6);

  const refreshBtn = headRow.addStack();
  refreshBtn.layoutHorizontally();
  refreshBtn.centerAlignContent();
  refreshBtn.cornerRadius = 7;
  refreshBtn.backgroundColor = dyn("#0f172a", "#ffffff", 0.06, 0.12);
  refreshBtn.borderWidth = 0.75;
  refreshBtn.borderColor = dyn("#0f172a", "#ffffff", 0.11, 0.18);
  refreshBtn.setPadding(2, 5, 2, 5);
  if (typeof refreshBtn.setAction === "function") {
    refreshBtn.setAction("Refresh", { id: "refresh" });
  } else {
    refreshBtn.url = URLScheme.forRunningScript() + "?action=refresh";
  }
  const refSym = SFSymbol.named("arrow.clockwise");
  if (refSym) {
    refSym.applyMediumWeight();
    const refImg = refreshBtn.addImage(refSym.image);
    refImg.imageSize = new Size(9.5, 9.5);
    refImg.tintColor = dyn("#565e6d", "#cfd5df");
  }
  if (updatedAt) {
    refreshBtn.addSpacer(3);
    const updDate = refreshBtn.addDate(new Date(updatedAt));
    updDate.applyTimeStyle();
    updDate.font = Font.mediumSystemFont(9);
    updDate.textColor = dyn("#565e6d", "#cfd5df");
    updDate.lineLimit = 1;
    updDate.minimumScaleFactor = 0.75;
  }

  if (stale) {
    headRow.addSpacer(5);
    const stSym = SFSymbol.named("icloud.slash");
    if (stSym) {
      const stImg = headRow.addImage(stSym.image);
      stImg.imageSize = new Size(10, 10);
      stImg.tintColor = dyn("#868e9c", "#9ca4b2");
    }
  }

  left.addSpacer(2);

  // Hero Estimated Range + Battery % (+ icy-blue snowflake when battery is cold)
  const rangeRow = left.addStack();
  rangeRow.layoutHorizontally();
  rangeRow.bottomAlignContent();
  const numTxt = rangeRow.addText(String(estVal));
  numTxt.font = Font.boldRoundedSystemFont(isSmall ? 26 : 30);
  numTxt.textColor = dyn("#11141a", "#ffffff");
  numTxt.lineLimit = 1;
  numTxt.minimumScaleFactor = 0.8;
  rangeRow.addSpacer(3);
  const unitTxt = rangeRow.addText(CONFIG.unit);
  unitTxt.font = Font.mediumSystemFont(13);
  unitTxt.textColor = dyn("#565e6d", "#cfd5df");
  unitTxt.lineLimit = 1;
  rangeRow.addSpacer(8);
  const socTxt = rangeRow.addText(soc + "%");
  socTxt.font = Font.semiboldRoundedSystemFont(15);
  socTxt.textColor = charging ? dyn("#15803d", "#6bd1a1") : dyn("#967236", "#f2dcb2");
  socTxt.lineLimit = 1;
  socTxt.minimumScaleFactor = 0.8;
  if (cold) {
    rangeRow.addSpacer(3);
    const snowSym = SFSymbol.named("snowflake");
    if (snowSym) {
      snowSym.applyMediumWeight();
      const snowWrap = rangeRow.addStack();
      snowWrap.setPadding(0, 0, 2, 0);
      const snowImg = snowWrap.addImage(snowSym.image);
      snowImg.imageSize = new Size(12.5, 12.5);
      snowImg.tintColor = dyn("#0284c7", "#7dd3fc");
    }
  }

  left.addSpacer(4);

  // Thin SoC progress bar (shows icy-blue cold cap if cold-limited; charge-limit tick only when real limit < 100%)
  const barW = isSmall ? 124 : 156;
  const barImg = left.addImage(drawSocBar(soc, limitPct, charging, barW, cold, unavailPct));
  barImg.imageSize = new Size(barW, 7);

  left.addSpacer(5);

  // Dynamic Status Line: Charging countdown, active Heating/Cooling progress, or Lock + "x in / y out"
  const statusRow = left.addStack();
  statusRow.layoutHorizontally();
  statusRow.centerAlignContent();

  if (charging) {
    const chgColor = dyn("#15803d", "#6bd1a1");
    const boltSym = SFSymbol.named("bolt.fill");
    if (boltSym) {
      boltSym.applyMediumWeight();
      const boltImg = statusRow.addImage(boltSym.image);
      boltImg.imageSize = new Size(10, 10);
      boltImg.tintColor = chgColor;
      statusRow.addSpacer(3);
    }
    const kw = v.charging && v.charging.rateKw ? v.charging.rateKw.toFixed(1) + " kW" : "Charging";
    const mph = v.charging && v.charging.rateMph
      ? Math.round(CONFIG.unit === "mi" ? v.charging.rateMph : v.charging.rateMph / KM_TO_MI) + " " + CONFIG.unit + "/h"
      : "";
    const mins = v.charging && v.charging.minutesRemaining;
    const prefix = [kw, mph].filter(Boolean).join(" · ");
    const chgLine = statusRow.addText(mins ? prefix + " · " : prefix);
    chgLine.font = Font.semiboldSystemFont(10.5);
    chgLine.textColor = chgColor;
    chgLine.lineLimit = 1;
    chgLine.minimumScaleFactor = 0.72;
    if (mins && mins > 0) {
      // Live ticking WidgetKit countdown right on the Home Screen
      const etaDate = statusRow.addDate(new Date(Date.now() + mins * 60000));
      etaDate.applyTimerStyle();
      etaDate.font = Font.semiboldSystemFont(10.5);
      etaDate.textColor = chgColor;
      etaDate.lineLimit = 1;
      etaDate.minimumScaleFactor = 0.72;
    }
  } else if (climateOn) {
    const isHeat = climateDir === "heating";
    const isCool = climateDir === "cooling";
    const climColor = isHeat
      ? dyn("#c2410c", "#fb923c")
      : isCool
        ? dyn("#0284c7", "#7dd3fc")
        : dyn("#967236", "#ebd3a8");
    const climSym = SFSymbol.named(isHeat ? "flame.fill" : isCool ? "snowflake" : "fan.fill");
    if (climSym) {
      climSym.applyMediumWeight();
      const climImg = statusRow.addImage(climSym.image);
      climImg.imageSize = new Size(10, 10);
      climImg.tintColor = climColor;
      statusRow.addSpacer(4);
    }
    const inShort = formatTempShort(v.cabin && v.cabin.interiorTemp);
    const outShort = v.cabin && !v.cabin.exteriorTempGlitch ? formatTempShort(v.cabin.exteriorTemp) : null;
    const parts = [];
    if (!locked) parts.push("Unlocked");
    if (isHeat || isCool) {
      const word = isHeat ? "Heating" : "Cooling";
      const prog = inShort ? inShort + "→" + targetShort : targetShort;
      parts.push(word + " " + prog);
      if (outShort) parts.push(outShort + " out");
    } else {
      parts.push("Climate On");
      const tempParts = [];
      if (inShort) tempParts.push(inShort + " in");
      if (outShort) tempParts.push(outShort + " out");
      if (tempParts.length) parts.push(tempParts.join(" / "));
    }
    const climLine = statusRow.addText(parts.join(" · "));
    climLine.font = Font.semiboldSystemFont(10.5);
    climLine.textColor = climColor;
    climLine.lineLimit = 1;
    climLine.minimumScaleFactor = 0.72;
  } else {
    const lockSym = SFSymbol.named(locked ? "lock.fill" : "lock.open.fill");
    if (lockSym) {
      lockSym.applyMediumWeight();
      const lockImg = statusRow.addImage(lockSym.image);
      lockImg.imageSize = new Size(10, 10);
      lockImg.tintColor = locked ? dyn("#687182", "#c2c9d4") : dyn("#c26d18", "#f6c58a");
      statusRow.addSpacer(4);
    }
    const inShort = formatTempShort(v.cabin && v.cabin.interiorTemp);
    const outShort = v.cabin && !v.cabin.exteriorTempGlitch ? formatTempShort(v.cabin.exteriorTemp) : null;
    const tempParts = [];
    if (inShort) tempParts.push(inShort + " in");
    if (outShort) tempParts.push(outShort + " out");
    const statusParts = [locked ? "Locked" : "Unlocked"];
    if (tempParts.length) statusParts.push(tempParts.join(" / "));
    const subLine = statusRow.addText(statusParts.join(" · "));
    subLine.font = Font.mediumSystemFont(10.5);
    subLine.textColor = locked ? dyn("#565e6d", "#cfd5df") : dyn("#c26d18", "#f6c58a");
    subLine.lineLimit = 1;
    subLine.minimumScaleFactor = 0.72;
  }

  top.addSpacer();

  // Right side: Gravity SUV transparent cutout (on Medium/Large)
  if (!isSmall && heroImg) {
    const right = top.addStack();
    right.layoutVertically();
    right.centerAlignContent();
    const car = right.addImage(heroImg);
    car.imageSize = new Size(134, 76);
    car.contentMode = "aspectFit";
  }

  // BOTTOM ROW: 3 Interactive Quick Actions (Unlock, Climate, Keyless)
  if (!isSmall) {
    w.addSpacer(10);
    const actions = w.addStack();
    actions.layoutHorizontally();
    actions.centerAlignContent();
    actions.spacing = 8;

    addActionButton(
      actions,
      locked ? "lock.fill" : "lock.open.fill",
      "lock.fill",
      locked ? "Unlock" : "Lock",
      !locked,
      "toggle_lock"
    );
    const climBtnSym = climateOn
      ? (climateDir === "heating" ? "flame.fill" : climateDir === "cooling" ? "snowflake" : "fan.fill")
      : "fan.fill";
    const climBtnLabel = climateOn
      ? (climateDir === "heating" ? "Heat " + targetShort : climateDir === "cooling" ? "Cool " + targetShort : "On · " + targetShort)
      : "Climate";
    const climBtnTone = climateOn
      ? (climateDir === "heating" ? "heat" : climateDir === "cooling" ? "cool" : "gold")
      : null;
    addActionButton(
      actions,
      climBtnSym,
      "fan.fill",
      climBtnLabel,
      climateOn,
      "toggle_climate",
      climBtnTone
    );
    addActionButton(
      actions,
      "key.fill",
      "car.fill",
      "Keyless",
      keylessOn,
      "toggle_keyless"
    );
  }

  return w;
}

// Entrypoint
const widgetActionId = args.widgetAction && args.widgetAction.id;
const queryAction = args.queryParameters && args.queryParameters.action;
const action = widgetActionId || queryAction;
let cache = loadCache();
let stale = false;
let justActed = false;
const wakeForClimate = Boolean(cache.vehicle && isClimateActive(cache.vehicle));

if (action === "refresh") {
  try {
    cache = await fetchLiveVehicle(cache, wakeForClimate);
    cache.lastActionAt = 0;
    saveCache(cache);
  } catch (err) {
    stale = true;
  }
} else if (action) {
  try {
    cache = await runAction(action);
    justActed = true;
  } catch (err) {
    try {
      const n = new Notification();
      n.title = "Gravity Command Failed";
      n.body = String(err.message || err);
      await n.schedule();
    } catch (e) {}
  }
} else {
  justActed = Boolean(cache.vehicle && cache.lastActionAt && (Date.now() - cache.lastActionAt < 15000));
  if (!justActed) {
    try {
      cache = await fetchLiveVehicle(cache, wakeForClimate);
    } catch (err) {
      stale = true;
    }
  }
}

const widget = await buildWidget(cache.vehicle, stale, cache.updatedAt);
if (justActed) {
  widget.refreshAfterDate = new Date(Date.now() + 1000 * 20);
}
if (config.runsInWidget || widgetActionId) {
  Script.setWidget(widget);
} else {
  await widget.presentMedium();
}
Script.complete();
`;
    };

    const copyWidgetBtn = $('copy-scriptable-btn');
    if (copyWidgetBtn) {
      copyWidgetBtn.addEventListener('click', async () => {
        const code = buildScriptableWidget();
        try {
          await navigator.clipboard.writeText(code);
          showToast(
            state.demo
              ? 'Copied preview widget script (sign in live first to embed your token)'
              : 'Copied Gravity Widget.js — paste into Scriptable!',
            'success'
          );
        } catch {
          showToast('Copy failed — use Download Gravity Widget.js instead', 'error');
        }
      });
    }

    const dlWidgetBtn = $('download-scriptable-btn');
    if (dlWidgetBtn) {
      dlWidgetBtn.addEventListener('click', () => {
        const code = buildScriptableWidget();
        const blob = new Blob([code], { type: 'application/javascript;charset=utf-8' });
        const a = document.createElement('a');
        a.href = URL.createObjectURL(blob);
        a.download = 'Gravity Widget.js';
        a.click();
        URL.revokeObjectURL(a.href);
        showToast('Downloaded Gravity Widget.js', 'success');
      });
    }

    // Preferences & Logout
    $('pref-auto-refresh').addEventListener('change', (e) => {
      state.prefs.autoRefresh = e.target.checked;
      savePrefs();
      syncAutoRefresh();
    });
    $('pref-auto-wake').addEventListener('change', (e) => {
      state.prefs.autoWake = e.target.checked;
      savePrefs();
    });
    if ($('pref-wake-on-open')) {
      $('pref-wake-on-open').addEventListener('change', (e) => {
        state.prefs.wakeOnOpen = e.target.checked;
        savePrefs();
        if (!e.target.checked) clearWakeSettleTimers();
      });
    }
    if ($('pref-theme')) {
      $('pref-theme').addEventListener('change', (e) => {
        state.prefs.theme = e.target.value || 'system';
        savePrefs();
        applyTheme();
      });
    }
    if ($('pref-paint-color')) {
      $('pref-paint-color').addEventListener('change', (e) => {
        state.prefs.paintColor = e.target.value || 'auto';
        savePrefs();
        renderAll();
      });
    }
    if ($('pref-appearance')) {
      $('pref-appearance').addEventListener('change', (e) => {
        state.prefs.appearance = e.target.value || 'auto';
        savePrefs();
        renderAll();
      });
    }
    $('save-api-url-btn').addEventListener('click', () => {
      state.prefs.customApiUrl = $('pref-api-url').value.trim();
      savePrefs();
      showToast('Saved custom API endpoint', 'success');
    });
    $('logout-btn').addEventListener('click', () => {
      signOut();
      showToast('Signed out', 'info');
    });

    // PWA / tab resume: refresh immediately and wake once if asleep
    document.addEventListener('visibilitychange', () => {
      if (document.visibilityState === 'hidden') {
        clearWakeSettleTimers();
      } else if (document.visibilityState === 'visible') {
        handleAppResume();
      }
    });
    window.addEventListener('pageshow', (e) => {
      if (e && e.persisted) {
        handleAppResume();
      }
    });
  }

  async function tryRestoreSession() {
    let saved = null;
    try {
      saved = JSON.parse(localStorage.getItem(STORAGE_KEYS.session) || 'null');
    } catch {
      saved = null;
    }

    if (!saved || !saved.refreshToken) {
      document.documentElement.classList.remove('has-session');
      return;
    }

    state.region = saved.region || 'us';
    state.session = {
      idToken: saved.idToken || '',
      refreshToken: saved.refreshToken,
      expiryTimeSec: saved.expiryTimeSec || 0,
    };
    state.userProfile = saved.userProfile || null;
    state.selectedVehicleIndex = Number(saved.selectedVehicleIndex) || 0;

    // Paint cached vehicle state immediately so pull-to-refresh never flashes the login screen
    if (Array.isArray(saved.cachedVehicles) && saved.cachedVehicles.length) {
      state.vehicles = saved.cachedVehicles.map(sanitizeCachedVehicle);
      enterMainView();
    } else {
      $('auth-view').hidden = true;
      $('main-view').hidden = false;
    }

    const btn = $('refresh-btn');
    if (btn) btn.classList.add('is-refreshing');
    state.openRefreshInFlight = true;
    state.lastOpenRefreshAt = Date.now();

    try {
      const data = await apiPost('/api/refresh', {
        idToken: state.session.idToken,
        refreshToken: state.session.refreshToken,
        expiryTimeSec: state.session.expiryTimeSec,
        region: state.region,
      });
      if (data.session) {
        state.session = data.session;
      }
      if (Array.isArray(data.vehicles) && data.vehicles.length) {
        const sawSentinel = data.vehicles.some((v) => v.bmsSentinel);
        state.vehicles = mergeVehiclesList(state.vehicles, data.vehicles);
        state.rawRedacted = data.rawRedacted;
        persistSessionIfAllowed();
        enterMainView();
        if (sawSentinel) {
          showToast('BMS waking up — kept last valid battery reading', 'info');
        }
        await maybeWakeIfAsleepAfterRefresh();
      }
    } catch (err) {
      if (err && err.status === 401) {
        signOut();
        showToast('Session expired — please sign in again', 'error');
      } else if (state.vehicles.length) {
        showToast('Showing cached data — live refresh failed', 'info');
      } else {
        signOut();
      }
    } finally {
      state.openRefreshInFlight = false;
      if (btn) btn.classList.remove('is-refreshing');
    }
  }

  function init() {
    loadPrefs();
    bindEvents();
    tryRestoreSession();
  }

  document.addEventListener('DOMContentLoaded', init);
})();
