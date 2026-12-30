(() => {
  'use strict';

  const STORAGE_URL_KEY = 'lucid_trends_hub_url_v1';
  const STORAGE_CACHE_PREFIX = 'lucid_trends_cache_v1_';

  const COLORS = {
    charging: '#63c497',
    driving: '#ebd3a8',
    climate: '#fb923c',
    idle: '#707785',
    cool: '#7dd3fc',
  };

  let currentRange = '7d';
  let currentUnit = 'mi';
  let currentDemo = false;
  let lastData = null;

  const $ = (id) => document.getElementById(id);

  function getTrendsBaseUrl() {
    const saved = (localStorage.getItem(STORAGE_URL_KEY) || '').trim();
    if (saved) return saved.replace(/\/$/, '');
    // When opened directly on the local watcher port (:8795), use same-origin
    if (window.location.port === '8795') return '';
    return String(window.LUCID_APP_CONFIG?.defaultTrendsBaseUrl || '').replace(/\/$/, '');
  }

  function fmtTemp(f) {
    if (typeof f !== 'number' || !Number.isFinite(f)) return '--';
    if (currentUnit === 'km') return `${(((f - 32) * 5) / 9).toFixed(1)}°C`;
    return `${Math.round(f)}°F`;
  }

  function dispTemp(f) {
    return currentUnit === 'km' ? ((f - 32) * 5) / 9 : f;
  }

  function fmtDist(mi) {
    if (typeof mi !== 'number' || !Number.isFinite(mi)) return '--';
    if (currentUnit === 'km') return `${(mi * 1.60934).toFixed(1)} km`;
    return `${mi.toFixed(1)} mi`;
  }

  function fmtEff(miPerKwh) {
    if (typeof miPerKwh !== 'number' || !Number.isFinite(miPerKwh)) return '--';
    if (currentUnit === 'km') return `${(miPerKwh * 1.60934).toFixed(2)} km/kWh`;
    return `${miPerKwh.toFixed(2)} mi/kWh`;
  }

  function fmtDateShort(iso) {
    const d = new Date(iso);
    if (Number.isNaN(d.getTime())) return iso || '--';
    return d.toLocaleString(undefined, { month: 'short', day: 'numeric', hour: 'numeric', minute: '2-digit' });
  }

  function fmtAxisTime(ms, range) {
    const d = new Date(ms);
    if (range === '24h') {
      return d.toLocaleTimeString(undefined, { hour: 'numeric', minute: '2-digit' });
    }
    return d.toLocaleDateString(undefined, { month: 'short', day: 'numeric' });
  }

  function escHtml(str) {
    return String(str ?? '')
      .replace(/&/g, '&amp;')
      .replace(/</g, '&lt;')
      .replace(/>/g, '&gt;');
  }

  function buildDemoTrends(range) {
    const now = Date.now();
    const timeline = [];
    for (let i = 0; i < 24; i++) {
      const ts = new Date(now + (i - 23) * 3600_000).toISOString();
      let activity = 'idle';
      let soc = i < 17 ? 64.4 : 50.5;
      let inTempF = i < 17 ? 63 : 58;
      let rateKw = 0;
      if (i < 6) {
        activity = 'charging';
        soc = 52 + i * 4.8;
        inTempF = 54;
        rateKw = 9.4;
      } else if (i === 7) {
        activity = 'climate';
        soc = 80;
        inTempF = 74.5;
      } else if (i >= 8 && i <= 10) {
        activity = 'driving';
        soc = 80 - (i - 7) * 5.2;
        inTempF = 72;
      } else if (i >= 17 && i <= 19) {
        activity = 'driving';
        soc = 64 - (i - 16) * 4.5;
        inTempF = 71.5;
      }
      timeline.push({
        ts,
        soc: Number(soc.toFixed(1)),
        kwhr: Number((soc * 1.18).toFixed(2)),
        inTempF,
        extTempF: Number((47 + Math.sin(i / 4) * 6).toFixed(1)),
        setTempF: 72,
        rateKw,
        activity,
      });
    }
    return {
      range,
      totalStoredSamples: 420,
      latestStoredTs: new Date(now).toISOString(),
      summary: {
        sampleCount: timeline.length,
        milesDriven: 78.4,
        drivingKwh: 31.2,
        efficiencyMiPerKwh: 2.51,
        chargingAddedKwh: 33.4,
        chargingSessionsCount: 1,
        climateKwh: 1.4,
        climateMinutes: 32,
        idleDrainKwh: 0.6,
        idleDrainPctPerDay: 0.65,
        avgExtTempF: 49.2,
      },
      energyBreakdown: [
        { category: 'driving', label: 'Driving', kwh: 31.2, pct: 94.0 },
        { category: 'climate', label: 'Preconditioning', kwh: 1.4, pct: 4.2 },
        { category: 'idle', label: 'Idle / Sleep', kwh: 0.6, pct: 1.8 },
        { category: 'charging', label: 'Charging Added', kwh: 33.4, pct: 100 },
      ],
      timeline,
      efficiencyBySoc: [
        { ts: new Date(now - 15 * 3600_000).toISOString(), soc: 78, miPerKwh: 2.35, miles: 6.2, kwhUsed: 2.64 },
        { ts: new Date(now - 14.5 * 3600_000).toISOString(), soc: 72, miPerKwh: 2.48, miles: 12.4, kwhUsed: 5.0 },
        { ts: new Date(now - 14 * 3600_000).toISOString(), soc: 66, miPerKwh: 2.44, miles: 14.0, kwhUsed: 5.74 },
        { ts: new Date(now - 5.8 * 3600_000).toISOString(), soc: 61, miPerKwh: 2.65, miles: 11.2, kwhUsed: 4.23 },
        { ts: new Date(now - 5.4 * 3600_000).toISOString(), soc: 56, miPerKwh: 2.58, miles: 14.6, kwhUsed: 5.66 },
        { ts: new Date(now - 5.0 * 3600_000).toISOString(), soc: 51, miPerKwh: 2.62, miles: 15.4, kwhUsed: 5.88 },
      ],
      drives: [
        { startTs: new Date(now - 6 * 3600_000).toISOString(), durationMin: 48, miles: 41.2, kwhUsed: 15.8, miPerKwh: 2.61, avgExtTempF: 52.1 },
        { startTs: new Date(now - 15 * 3600_000).toISOString(), durationMin: 42, miles: 37.2, kwhUsed: 15.4, miPerKwh: 2.42, avgExtTempF: 45.8 },
      ],
      charges: [
        { startTs: new Date(now - 22 * 3600_000).toISOString(), durationMin: 215, energyType: 'AC', startSoc: 52, endSoc: 80, addedKwh: 33.4, peakKw: 9.6 },
      ],
      climateRuns: [
        { startTs: new Date(now - 16 * 3600_000).toISOString(), durationMin: 33, startInTempF: 54.0, peakInTempF: 74.8, targetTempF: 72.0, kwhUsed: 1.4, endReason: 'TEMP_REACHED' },
      ],
    };
  }

  function renderSocChart(timeline) {
    const host = $('trends-soc-chart');
    if (!host) return;
    const pts = (timeline || []).filter((p) => typeof p.soc === 'number');
    if (pts.length < 2) {
      host.innerHTML = '<div class="trends-empty">Collecting passive samples every 5 min (45s when active). Check back shortly!</div>';
      return;
    }

    const W = 720;
    const H = 210;
    const pad = { top: 14, right: 16, bottom: 28, left: 42 };
    const plotW = W - pad.left - pad.right;
    const plotH = H - pad.top - pad.bottom;

    const times = pts.map((p) => Date.parse(p.ts));
    const minT = Math.min(...times);
    const maxT = Math.max(...times);
    const spanT = Math.max(1, maxT - minT);

    const socs = pts.map((p) => p.soc);
    const minY = Math.max(0, Math.floor(Math.min(...socs) - 6));
    const maxY = Math.min(100, Math.ceil(Math.max(...socs) + 4));
    const spanY = Math.max(10, maxY - minY);

    const xOf = (t) => pad.left + ((t - minT) / spanT) * plotW;
    const yOf = (y) => pad.top + (1 - (y - minY) / spanY) * plotH;

    const coords = pts.map((p, idx) => ({ x: xOf(times[idx]), y: yOf(p.soc), p }));
    const linePath = coords.map((c, i) => `${i === 0 ? 'M' : 'L'}${c.x.toFixed(1)},${c.y.toFixed(1)}`).join(' ');
    const areaPath = `${linePath} L${coords[coords.length - 1].x.toFixed(1)},${(pad.top + plotH).toFixed(1)} L${coords[0].x.toFixed(1)},${(pad.top + plotH).toFixed(1)} Z`;

    const yTicks = [minY, Math.round(minY + spanY * 0.5), maxY];
    const gridSvg = yTicks
      .map((yv) => {
        const y = yOf(yv).toFixed(1);
        return `<line x1="${pad.left}" y1="${y}" x2="${W - pad.right}" y2="${y}" stroke="rgba(255,255,255,0.08)" stroke-width="1" />
                <text x="${pad.left - 8}" y="${Number(y) + 4}" text-anchor="end" fill="#8b92a1" font-size="11">${yv}%</text>`;
      })
      .join('');

    const xLabels = [0, 0.33, 0.66, 1]
      .map((frac) => {
        const t = minT + spanT * frac;
        const x = xOf(t).toFixed(1);
        return `<text x="${x}" y="${H - 6}" text-anchor="middle" fill="#8b92a1" font-size="11">${escHtml(fmtAxisTime(t, currentRange))}</text>`;
      })
      .join('');

    const dots = coords
      .filter((c) => c.p.activity !== 'idle' || coords.length <= 24)
      .map((c) => {
        const fill = COLORS[c.p.activity] || COLORS.idle;
        const tip = `${Math.floor(c.p.soc)}% · ${c.p.activity} · ${fmtDateShort(c.p.ts)}`;
        return `<circle cx="${c.x.toFixed(1)}" cy="${c.y.toFixed(1)}" r="${c.p.activity === 'idle' ? 2.5 : 3.5}" fill="${fill}"><title>${escHtml(tip)}</title></circle>`;
      })
      .join('');

    host.innerHTML = `
      <svg class="trends-svg" viewBox="0 0 ${W} ${H}" role="img" aria-label="Battery state of charge over time">
        <defs>
          <linearGradient id="socAreaGrad" x1="0" y1="0" x2="0" y2="1">
            <stop offset="0%" stop-color="#ebd3a8" stop-opacity="0.28" />
            <stop offset="100%" stop-color="#ebd3a8" stop-opacity="0.02" />
          </linearGradient>
        </defs>
        ${gridSvg}
        ${xLabels}
        <path d="${areaPath}" fill="url(#socAreaGrad)" />
        <path d="${linePath}" fill="none" stroke="#ebd3a8" stroke-width="2.2" stroke-linejoin="round" stroke-linecap="round" />
        ${dots}
      </svg>
    `;
  }

  function renderTempChart(timeline) {
    const host = $('trends-temp-chart');
    if (!host) return;
    const pts = (timeline || []).filter((p) => typeof p.inTempF === 'number' || typeof p.extTempF === 'number');
    if (pts.length < 2) {
      host.innerHTML = '<div class="trends-empty">Waiting for multiple temperature readings…</div>';
      return;
    }

    const W = 460;
    const H = 190;
    const pad = { top: 14, right: 14, bottom: 26, left: 40 };
    const plotW = W - pad.left - pad.right;
    const plotH = H - pad.top - pad.bottom;

    const times = pts.map((p) => Date.parse(p.ts));
    const minT = Math.min(...times);
    const maxT = Math.max(...times);
    const spanT = Math.max(1, maxT - minT);

    const allVals = [];
    for (const p of pts) {
      if (typeof p.inTempF === 'number') allVals.push(dispTemp(p.inTempF));
      if (typeof p.extTempF === 'number') allVals.push(dispTemp(p.extTempF));
    }
    const minY = Math.floor(Math.min(...allVals) - 4);
    const maxY = Math.ceil(Math.max(...allVals) + 4);
    const spanY = Math.max(8, maxY - minY);

    const xOf = (t) => pad.left + ((t - minT) / spanT) * plotW;
    const yOf = (y) => pad.top + (1 - (y - minY) / spanY) * plotH;

    const buildPath = (field) => {
      let d = '';
      pts.forEach((p, idx) => {
        if (typeof p[field] !== 'number') return;
        const x = xOf(times[idx]).toFixed(1);
        const y = yOf(dispTemp(p[field])).toFixed(1);
        d += `${d ? ' L' : 'M'}${x},${y}`;
      });
      return d;
    };

    const inPath = buildPath('inTempF');
    const extPath = buildPath('extTempF');

    const yTicks = [minY, Math.round(minY + spanY * 0.5), maxY];
    const gridSvg = yTicks
      .map((yv) => {
        const y = yOf(yv).toFixed(1);
        return `<line x1="${pad.left}" y1="${y}" x2="${W - pad.right}" y2="${y}" stroke="rgba(255,255,255,0.08)" stroke-width="1" />
                <text x="${pad.left - 7}" y="${Number(y) + 4}" text-anchor="end" fill="#8b92a1" font-size="11">${yv}°</text>`;
      })
      .join('');

    const xLabels = [0, 0.5, 1]
      .map((frac) => {
        const t = minT + spanT * frac;
        const x = xOf(t).toFixed(1);
        return `<text x="${x}" y="${H - 6}" text-anchor="middle" fill="#8b92a1" font-size="11">${escHtml(fmtAxisTime(t, currentRange))}</text>`;
      })
      .join('');

    host.innerHTML = `
      <svg class="trends-svg" viewBox="0 0 ${W} ${H}" role="img" aria-label="Cabin and exterior temperature">
        ${gridSvg}
        ${xLabels}
        ${extPath ? `<path d="${extPath}" fill="none" stroke="#7dd3fc" stroke-width="1.8" stroke-dasharray="4 3" />` : ''}
        ${inPath ? `<path d="${inPath}" fill="none" stroke="#fb923c" stroke-width="2.2" />` : ''}
      </svg>
    `;
  }

  function renderEfficiencyBySocChart(points, avgMiPerKwh) {
    const host = $('trends-eff-soc-chart');
    if (!host) return;
    const avgNote = $('trends-eff-avg-note');
    if (avgNote) {
      avgNote.textContent = typeof avgMiPerKwh === 'number' ? `Avg ${fmtEff(avgMiPerKwh)}` : '--';
    }
    const pts = (points || [])
      .filter((p) => typeof p.soc === 'number' && typeof p.miPerKwh === 'number')
      .slice()
      .sort((a, b) => a.soc - b.soc);

    if (pts.length === 0) {
      host.innerHTML = '<div class="trends-empty">Take a drive (&gt; 1 mi) to plot efficiency across Battery %.</div>';
      return;
    }

    const conv = (v) => (currentUnit === 'km' ? v * 1.60934 : v);
    const W = 720;
    const H = 195;
    const pad = { top: 14, right: 18, bottom: 28, left: 46 };
    const plotW = W - pad.left - pad.right;
    const plotH = H - pad.top - pad.bottom;

    const minX = Math.max(0, Math.floor(Math.min(...pts.map((p) => p.soc)) - 5));
    const maxX = Math.min(100, Math.ceil(Math.max(...pts.map((p) => p.soc)) + 5));
    const spanX = Math.max(10, maxX - minX);

    const ys = pts.map((p) => conv(p.miPerKwh));
    const minY = Math.max(0, Math.floor((Math.min(...ys) - 0.5) * 2) / 2);
    const maxY = Math.ceil((Math.max(...ys) + 0.5) * 2) / 2;
    const spanY = Math.max(1, maxY - minY);

    const xOf = (soc) => pad.left + ((soc - minX) / spanX) * plotW;
    const yOf = (y) => pad.top + (1 - (y - minY) / spanY) * plotH;

    const coords = pts.map((p) => ({ x: xOf(p.soc), y: yOf(conv(p.miPerKwh)), p }));
    const linePath = coords.map((c, i) => `${i === 0 ? 'M' : 'L'}${c.x.toFixed(1)},${c.y.toFixed(1)}`).join(' ');

    const yTicks = [minY, Number((minY + spanY * 0.5).toFixed(1)), maxY];
    const gridSvg = yTicks
      .map((yv) => {
        const y = yOf(yv).toFixed(1);
        return `<line x1="${pad.left}" y1="${y}" x2="${W - pad.right}" y2="${y}" stroke="rgba(255,255,255,0.08)" stroke-width="1" />
                <text x="${pad.left - 8}" y="${Number(y) + 4}" text-anchor="end" fill="#8b92a1" font-size="11">${yv.toFixed(1)}</text>`;
      })
      .join('');

    const xTicks = [minX, Math.round(minX + spanX * 0.5), maxX];
    const xSvg = xTicks
      .map((xv) => `<text x="${xOf(xv).toFixed(1)}" y="${H - 6}" text-anchor="middle" fill="#8b92a1" font-size="11">${xv}%</text>`)
      .join('');

    let avgLine = '';
    if (typeof avgMiPerKwh === 'number') {
      const ay = yOf(conv(avgMiPerKwh)).toFixed(1);
      avgLine = `<line x1="${pad.left}" y1="${ay}" x2="${W - pad.right}" y2="${ay}" stroke="#ebd3a8" stroke-opacity="0.55" stroke-dasharray="4 4" stroke-width="1.2" />`;
    }

    const dots = coords
      .map((c) => {
        const tip = `${Math.round(c.p.soc)}% SoC · ${fmtEff(c.p.miPerKwh)} (${fmtDist(c.p.miles)})`;
        return `<circle cx="${c.x.toFixed(1)}" cy="${c.y.toFixed(1)}" r="4" fill="#63c497"><title>${escHtml(tip)}</title></circle>`;
      })
      .join('');

    host.innerHTML = `
      <svg class="trends-svg" viewBox="0 0 ${W} ${H}" role="img" aria-label="Battery percent versus driving efficiency">
        ${gridSvg}
        ${xSvg}
        ${avgLine}
        ${coords.length > 1 ? `<path d="${linePath}" fill="none" stroke="#63c497" stroke-width="2.2" stroke-linejoin="round" stroke-linecap="round" />` : ''}
        ${dots}
      </svg>
    `;
  }

  function renderTrends(data) {
    lastData = data;
    const s = data.summary || {};

    if ($('trends-meta-note')) {
      const latestStr = data.latestStoredTs ? ` · Updated ${fmtDateShort(data.latestStoredTs)}` : '';
      $('trends-meta-note').textContent = `${s.sampleCount || 0} samples in window (${data.totalStoredSamples || 0} stored)${latestStr}`;
    }

    if ($('trends-kpi-eff')) $('trends-kpi-eff').textContent = fmtEff(s.efficiencyMiPerKwh);
    if ($('trends-kpi-eff-sub')) {
      $('trends-kpi-eff-sub').textContent = s.drivingKwh > 0 ? `${s.drivingKwh.toFixed(1)} kWh driven` : 'Needs a drive';
    }
    if ($('trends-kpi-dist')) $('trends-kpi-dist').textContent = fmtDist(s.milesDriven || 0);
    if ($('trends-kpi-dist-sub')) {
      $('trends-kpi-dist-sub').textContent =
        typeof s.avgExtTempF === 'number' ? `Avg ambient ${fmtTemp(s.avgExtTempF)}` : `${s.sampleCount || 0} samples`;
    }
    if ($('trends-kpi-chg')) $('trends-kpi-chg').textContent = `+${(s.chargingAddedKwh || 0).toFixed(1)} kWh`;
    if ($('trends-kpi-chg-sub')) {
      const n = s.chargingSessionsCount || 0;
      $('trends-kpi-chg-sub').textContent = n === 1 ? '1 charge session' : `${n} charge sessions`;
    }
    if ($('trends-kpi-idle')) {
      $('trends-kpi-idle').textContent =
        typeof s.idleDrainPctPerDay === 'number' ? `${s.idleDrainPctPerDay.toFixed(1)}%/day` : '--';
    }
    if ($('trends-kpi-idle-sub')) {
      $('trends-kpi-idle-sub').textContent =
        s.idleDrainKwh > 0 ? `${s.idleDrainKwh.toFixed(1)} kWh parked` : 'Measuring sleep…';
    }

    renderSocChart(data.timeline);
    renderEfficiencyBySocChart(data.efficiencyBySoc, s.efficiencyMiPerKwh);
    renderTempChart(data.timeline);

    // Energy breakdown bars
    const barsEl = $('trends-energy-bars');
    const breakdown = data.energyBreakdown || [];
    const totalUsed = breakdown
      .filter((b) => b.category !== 'charging')
      .reduce((acc, b) => acc + (b.kwh || 0), 0);
    if ($('trends-energy-total')) $('trends-energy-total').textContent = `${totalUsed.toFixed(1)} kWh used`;
    if (barsEl) {
      const maxKwh = Math.max(1, ...breakdown.map((b) => b.kwh || 0));
      barsEl.innerHTML = breakdown
        .map((b) => {
          const w = b.kwh > 0 ? Math.max(3, Math.min(100, (b.kwh / maxKwh) * 100)) : 0;
          const color = COLORS[b.category] || COLORS.idle;
          const right = b.category === 'charging' ? `+${b.kwh.toFixed(2)} kWh` : `${b.kwh.toFixed(2)} kWh (${Math.round(b.pct)}%)`;
          return `
            <div class="trends-bar-row">
              <div class="trends-bar-head">
                <span><i class="dot dot-${escHtml(b.category)}"></i>${escHtml(b.label)}</span>
                <strong>${escHtml(right)}</strong>
              </div>
              <div class="trends-bar-track">
                <div class="trends-bar-fill" style="width:${w.toFixed(1)}%;background:${color};"></div>
              </div>
            </div>
          `;
        })
        .join('');
    }

    // Drives list
    const drivesEl = $('trends-drives-list');
    if (drivesEl) {
      const drives = (data.drives || []).slice(0, 8);
      if (drives.length === 0) {
        drivesEl.innerHTML = '<div class="trends-empty">No drives logged in this window yet.</div>';
      } else {
        drivesEl.innerHTML = drives
          .map(
            (d) => `
            <div class="trends-session-item">
              <div>
                <div class="trends-session-title">${escHtml(fmtDist(d.miles))} · ${d.durationMin}m</div>
                <div class="trends-session-sub">${escHtml(fmtDateShort(d.startTs))}${typeof d.avgExtTempF === 'number' ? ` · ${escHtml(fmtTemp(d.avgExtTempF))}` : ''}</div>
              </div>
              <div class="trends-session-right">
                <div class="trends-session-title" style="color:#ebd3a8;">${escHtml(fmtEff(d.miPerKwh))}</div>
                <div class="trends-session-sub">${(d.kwhUsed || 0).toFixed(1)} kWh</div>
              </div>
            </div>`
          )
          .join('');
      }
    }

    // Charges & Climate list
    const sessEl = $('trends-sessions-list');
    if (sessEl) {
      const merged = [
        ...(data.charges || []).slice(0, 5).map((c) => ({ kind: 'charge', ts: Date.parse(c.startTs), c })),
        ...(data.climateRuns || []).slice(0, 5).map((r) => ({ kind: 'climate', ts: Date.parse(r.startTs), r })),
      ]
        .sort((a, b) => b.ts - a.ts)
        .slice(0, 8);

      if (merged.length === 0) {
        sessEl.innerHTML = '<div class="trends-empty">No charging or preconditioning sessions logged yet.</div>';
      } else {
        sessEl.innerHTML = merged
          .map((item) => {
            if (item.kind === 'charge') {
              const c = item.c;
              const socTxt = c.startSoc != null && c.endSoc != null ? `${c.startSoc}% → ${c.endSoc}%` : 'Charge';
              return `
                <div class="trends-session-item">
                  <div>
                    <div class="trends-session-title">⚡ ${escHtml(c.energyType)} · ${escHtml(socTxt)}</div>
                    <div class="trends-session-sub">${escHtml(fmtDateShort(c.startTs))} · ${c.durationMin}m</div>
                  </div>
                  <div class="trends-session-right">
                    <div class="trends-session-title trends-val-sage">+${(c.addedKwh || 0).toFixed(1)} kWh</div>
                    <div class="trends-session-sub">${typeof c.peakKw === 'number' ? `Peak ${c.peakKw.toFixed(1)} kW` : ''}</div>
                  </div>
                </div>`;
            }
            const r = item.r;
            const pathTxt =
              typeof r.startInTempF === 'number' && typeof r.peakInTempF === 'number'
                ? `${fmtTemp(r.startInTempF)} → ${fmtTemp(r.peakInTempF)}`
                : 'Precondition';
            return `
              <div class="trends-session-item">
                <div>
                  <div class="trends-session-title">🌡️ ${escHtml(pathTxt)} · ${r.durationMin}m</div>
                  <div class="trends-session-sub">${escHtml(fmtDateShort(r.startTs))}${r.endReason ? ` · ${escHtml(r.endReason.replace(/_/g, ' '))}` : ''}</div>
                </div>
                <div class="trends-session-right">
                  <div class="trends-session-title" style="color:#fb923c;">Target ${escHtml(fmtTemp(r.targetTempF))}</div>
                  <div class="trends-session-sub">${r.kwhUsed > 0 ? `${r.kwhUsed.toFixed(1)} kWh` : ''}</div>
                </div>
              </div>`;
          })
          .join('');
      }
    }
  }

  function showBanner(msg) {
    const el = $('trends-status-banner');
    if (!el) return;
    if (!msg) {
      el.hidden = true;
      el.textContent = '';
    } else {
      el.hidden = false;
      el.textContent = msg;
    }
  }

  async function loadLucidTrends({ isDemo, unit, range } = {}) {
    if (typeof isDemo === 'boolean') currentDemo = isDemo;
    if (unit) currentUnit = unit;
    if (range) currentRange = range;

    const input = $('trends-hub-url-input');
    if (input && !input.value) {
      input.value = getTrendsBaseUrl() || (window.location.port === '8795' ? window.location.origin : '');
    }

    if (currentDemo) {
      showBanner('Previewing sample Gravity trends — sign in live on Tailscale to view your watcher history.');
      renderTrends(buildDemoTrends(currentRange));
      return;
    }

    // Show cached immediately if available
    try {
      const cached = localStorage.getItem(STORAGE_CACHE_PREFIX + currentRange);
      if (cached) renderTrends(JSON.parse(cached));
    } catch {
      // ignore
    }

    const base = getTrendsBaseUrl();
    if (!base && window.location.port !== '8795') {
      showBanner('Enter your private Trends Hub URL below (e.g. https://your-hub.ts.net:8795) and tap Save while on Tailscale.');
      return;
    }
    const url = `${base}/v1/trends?range=${encodeURIComponent(currentRange)}`;
    showBanner('');

    try {
      const res = await fetch(url, { cache: 'no-store' });
      if (!res.ok) throw new Error(`HTTP ${res.status}`);
      const json = await res.json();
      try {
        localStorage.setItem(STORAGE_CACHE_PREFIX + currentRange, JSON.stringify(json));
      } catch {
        // ignore quota errors
      }
      renderTrends(json);
    } catch (err) {
      showBanner(
        `Could not reach Trends Hub (${base || window.location.origin}). Make sure Tailscale is connected on this device (${err.message}).`
      );
    }
  }

  window.loadLucidTrends = loadLucidTrends;
  window.rerenderLucidTrends = ({ unit } = {}) => {
    if (unit) currentUnit = unit;
    if (lastData) renderTrends(lastData);
  };

  document.addEventListener('DOMContentLoaded', () => {
    document.querySelectorAll('[data-trends-range]').forEach((btn) => {
      btn.addEventListener('click', () => {
        currentRange = btn.dataset.trendsRange;
        document.querySelectorAll('[data-trends-range]').forEach((b) => {
          b.classList.toggle('active', b.dataset.trendsRange === currentRange);
        });
        loadLucidTrends();
      });
    });

    const refreshBtn = $('trends-refresh-btn');
    if (refreshBtn) {
      refreshBtn.addEventListener('click', () => loadLucidTrends());
    }

    const saveBtn = $('trends-hub-save-btn');
    if (saveBtn) {
      saveBtn.addEventListener('click', () => {
        const val = ($('trends-hub-url-input')?.value || '').trim().replace(/\/$/, '');
        if (val) localStorage.setItem(STORAGE_URL_KEY, val);
        else localStorage.removeItem(STORAGE_URL_KEY);
        loadLucidTrends();
      });
    }
  });
})();
