// Copy buttons for install commands
document.querySelectorAll('.copy-btn').forEach((btn) => {
  btn.addEventListener('click', async () => {
    const text = btn.getAttribute('data-copy');
    if (!text) return;
    try {
      await navigator.clipboard.writeText(text);
      const prev = btn.textContent;
      btn.textContent = 'Copied';
      setTimeout(() => {
        btn.textContent = prev;
      }, 1400);
    } catch (_) {}
  });
});

// Interactive LLMMonitor macOS preview
(() => {
  const popover = document.getElementById('demo-popover');
  if (!popover) return;

  const mbBtn = document.getElementById('demo-menubar-btn');
  const mbLabel = document.getElementById('demo-mb-label');
  const popBody = document.getElementById('demo-pop-body');
  const tabBarWrap = document.getElementById('demo-tab-bar-wrap');
  const signalsStrip = document.getElementById('demo-signals-strip');
  const signalsToggle = document.getElementById('demo-signals-toggle');

  const refreshBtn = document.getElementById('demo-refresh-btn');
  const hudBtn = document.getElementById('demo-hud-btn');
  const settingsBtn = document.getElementById('demo-settings-btn');
  const moreBtn = document.getElementById('demo-more-btn');
  const moreMenu = document.getElementById('demo-more-menu');
  const menuPopout = document.getElementById('demo-menu-popout');

  const copyRouteBtn = document.getElementById('demo-copy-route-btn');
  const copyRouteLbl = document.getElementById('demo-copy-route-lbl');

  const alertToast = document.getElementById('demo-alert-toast');
  const alertCloseBtn = document.getElementById('demo-alert-close');
  const previewAlertBtn = document.getElementById('demo-preview-alert-btn');
  const settingsPreviewAlertBtn = document.getElementById('settings-preview-alert-btn');

  const hudEl = document.getElementById('demo-hud');
  const hudModeBtn = document.getElementById('demo-hud-mode');
  const hudRefreshBtn = document.getElementById('hud-refresh-btn');
  const hudCloseBtn = document.getElementById('hud-close-btn');

  const tabBtns = document.querySelectorAll('#demo-tabs .tab-btn');
  const panels = document.querySelectorAll('.demo-panel');

  const settingsHudCompact = document.getElementById('settings-hud-compact');
  const settingsHudVisible = document.getElementById('settings-hud-visible');
  const settingsBackBtn = document.getElementById('settings-back-btn');
  const settingsSaveBtn = document.getElementById('settings-save-btn');
  const settingsSaveStatus = document.getElementById('settings-save-status');
  const settingsPollVal = document.getElementById('settings-poll-val');
  const settingsPollSlider = document.getElementById('settings-poll-slider');
  const settingsPollPresets = document.querySelectorAll('#settings-poll-presets .preset-btn');

  const syncTimeEl = document.getElementById('demo-sync-time');
  const hudUpdatedEl = document.getElementById('hud-updated-time');
  const settingsSyncEl = document.getElementById('demo-settings-sync');

  const state = {
    activeTab: 'overview',
    inSettings: false,
    isPopOut: false,
    isHudVisible: true,
    isHudCompact: false,
    collapsedHosts: new Set(['gpu-node-02']),
    requests24h: 1284,
    local: {
      gpuPct: 38,
      rendererPct: 34,
      tilerPct: 12,
      gpuInUseGiB: 4.2,
      gpuAllocGiB: 6.8,
      ramUsedGiB: 28.4,
      ramTotalGiB: 64.0,
      history: [22, 26, 31, 45, 58, 64, 52, 41, 35, 39, 44, 38]
    },
    hosts: [
      {
        id: 'gpu-node-01',
        name: 'gpu-node-01',
        devices: [
          { index: 0, name: 'RTX A6000', util: 68, vramUsed: 35.5, vramTotal: 48.0, temp: 58, power: 165, powerCap: 300, clock: 1860, services: ['vllm'] },
          { index: 1, name: 'RTX 3090', util: 42, vramUsed: 14.8, vramTotal: 24.0, temp: 52, power: 48, powerCap: 350, clock: 1710, services: ['tabby'] },
          { index: 2, name: 'RTX 3090', util: 51, vramUsed: 15.8, vramTotal: 24.0, temp: 54, power: 52, powerCap: 350, clock: 1755, services: ['vllm', 'ollama'] },
          { index: 3, name: 'RTX 3090', util: 19, vramUsed: 7.4, vramTotal: 24.0, temp: 44, power: 25, powerCap: 350, clock: 1410, services: ['ollama'] }
        ]
      },
      {
        id: 'gpu-node-02',
        name: 'gpu-node-02',
        devices: [
          { index: 0, name: 'RTX 3090', util: 56, vramUsed: 16.2, vramTotal: 24.0, temp: 55, power: 24, powerCap: 350, clock: 1695, services: ['vllm'] },
          { index: 1, name: 'RTX 3090', util: 49, vramUsed: 14.8, vramTotal: 24.0, temp: 53, power: 22, powerCap: 350, clock: 1650, services: ['vllm'] },
          { index: 2, name: 'RTX 3090', util: 38, vramUsed: 12.4, vramTotal: 24.0, temp: 49, power: 20, powerCap: 350, clock: 1545, services: ['vllm'] },
          { index: 3, name: 'RTX 3090', util: 31, vramUsed: 10.6, vramTotal: 24.0, temp: 47, power: 19, powerCap: 350, clock: 1485, services: ['ollama'] },
          { index: 4, name: 'RTX 3090', util: 22, vramUsed: 8.2, vramTotal: 24.0, temp: 45, power: 18, powerCap: 350, clock: 1395, services: ['ollama'] },
          { index: 5, name: 'RTX 3090', util: 15, vramUsed: 6.3, vramTotal: 24.0, temp: 42, power: 17, powerCap: 350, clock: 1320, services: ['litellm'] }
        ]
      }
    ]
  };

  function clamp(val, min, max) {
    return Math.min(Math.max(val, min), max);
  }

  function utilColorHex(fraction) {
    if (fraction >= 0.85) return '#fa6b57';
    if (fraction >= 0.65) return '#f57a29';
    return '#24b8f0';
  }

  function gradUrlForFraction(fraction) {
    if (fraction >= 0.85) return 'url(#lm-grad-hot)';
    if (fraction >= 0.65) return 'url(#lm-grad-warm)';
    return 'url(#lm-grad-cool)';
  }

  function sparkGradForFraction(fraction) {
    if (fraction >= 0.85) return 'url(#lm-spark-hot)';
    if (fraction >= 0.65) return 'url(#lm-spark-warm)';
    return 'url(#lm-spark-cool)';
  }

  function barClassForFraction(fraction) {
    if (fraction >= 0.85) return 'bar-fill hot';
    if (fraction >= 0.65) return 'bar-fill warm';
    return 'bar-fill';
  }

  function updateRadialGauge(circleId, radius, fraction) {
    const circle = document.getElementById(circleId);
    if (!circle) return;
    const clamped = clamp(fraction, 0, 1);
    const circ = 2 * Math.PI * radius;
    circle.setAttribute('stroke-dasharray', circ.toFixed(2));
    circle.setAttribute('stroke-dashoffset', (circ * (1 - clamped)).toFixed(2));
    circle.setAttribute('stroke', gradUrlForFraction(clamped));
  }

  function updateSparkline(areaId, lineId, samples, width, height, currentFraction) {
    const areaEl = document.getElementById(areaId);
    const lineEl = document.getElementById(lineId);
    if (!areaEl || !lineEl || !samples.length) return;

    const count = samples.length;
    const stepX = width / Math.max(count - 1, 1);
    const usableH = Math.max(height - 4, 1);
    const pts = samples.map((val, idx) => {
      const frac = clamp(val / 100, 0, 1);
      const x = +(idx * stepX).toFixed(1);
      const y = +(height - 2 - frac * usableH).toFixed(1);
      return [x, y];
    });

    const lineD = pts.map((p, i) => (i === 0 ? 'M' : 'L') + p[0] + ',' + p[1]).join(' ');
    const areaD = 'M' + pts[0][0] + ',' + height + ' '
      + pts.map((p) => 'L' + p[0] + ',' + p[1]).join(' ')
      + ' L' + pts[pts.length - 1][0] + ',' + height + ' Z';

    lineEl.setAttribute('d', lineD);
    lineEl.setAttribute('stroke', utilColorHex(currentFraction));
    areaEl.setAttribute('d', areaD);
    areaEl.setAttribute('fill', sparkGradForFraction(currentFraction));
  }

  function computeFleetSummary() {
    let totalGPUs = 0;
    let totalVramUsed = 0;
    let totalVramTotal = 0;
    let totalPower = 0;
    let maxTemp = 0;
    const allDevices = [];

    for (const host of state.hosts) {
      for (const gpu of host.devices) {
        totalGPUs += 1;
        totalVramUsed += gpu.vramUsed;
        totalVramTotal += gpu.vramTotal;
        totalPower += gpu.power;
        if (gpu.temp > maxTemp) maxTemp = gpu.temp;
        allDevices.push({ host: host.name, ...gpu });
      }
    }

    return {
      totalGPUs,
      totalVramUsed,
      totalVramTotal,
      vramFrac: totalVramTotal > 0 ? totalVramUsed / totalVramTotal : 0,
      totalPower,
      maxTemp,
      allDevices
    };
  }

  function renderPerGPUStrip(allDevices) {
    const container = document.getElementById('ov-per-gpu-strip');
    if (!container) return;
    container.textContent = '';

    for (const gpu of allDevices) {
      const vramFrac = gpu.vramTotal > 0 ? clamp(gpu.vramUsed / gpu.vramTotal, 0, 1) : 0;
      const utilFrac = clamp(gpu.util / 100, 0, 1);
      const loadFrac = Math.max(vramFrac, utilFrac);
      const fillPct = Math.round(Math.max(0.18, loadFrac) * 100);
      const color = gpu.temp >= 78 ? '#f57a29' : utilColorHex(loadFrac);

      const slot = document.createElement('div');
      slot.className = 'per-gpu-bar-slot';
      slot.title = `${gpu.host} GPU ${gpu.index} (${gpu.name}) · Util ${gpu.util}% · VRAM ${gpu.vramUsed.toFixed(1)}/${gpu.vramTotal.toFixed(1)} GiB · ${gpu.temp}°C`;

      const fill = document.createElement('div');
      fill.className = 'per-gpu-bar-fill';
      fill.style.height = fillPct + '%';
      fill.style.background = color;

      slot.appendChild(fill);
      container.appendChild(slot);
    }
  }

  function renderFleetHosts() {
    const container = document.getElementById('fleet-hosts-container');
    if (!container) return;
    container.textContent = '';

    state.hosts.forEach((host, hostIdx) => {
      const vramUsed = host.devices.reduce((s, d) => s + d.vramUsed, 0);
      const vramTotal = host.devices.reduce((s, d) => s + d.vramTotal, 0);
      const power = host.devices.reduce((s, d) => s + d.power, 0);
      const maxTemp = host.devices.reduce((m, d) => Math.max(m, d.temp), 0);
      const frac = vramTotal > 0 ? vramUsed / vramTotal : 0;
      const isCollapsed = state.collapsedHosts.has(host.id);

      const block = document.createElement('div');
      block.className = 'host-block' + (isCollapsed ? ' collapsed' : '');

      const toggleBtn = document.createElement('button');
      toggleBtn.type = 'button';
      toggleBtn.className = 'host-toggle';
      toggleBtn.setAttribute('aria-expanded', String(!isCollapsed));
      toggleBtn.addEventListener('click', () => {
        if (state.collapsedHosts.has(host.id)) {
          state.collapsedHosts.delete(host.id);
        } else {
          state.collapsedHosts.add(host.id);
        }
        renderFleetHosts();
      });

      const chev = document.createElement('span');
      chev.className = 'host-chev';
      chev.textContent = '▾';

      const nameEl = document.createElement('span');
      nameEl.className = 'host-name';
      nameEl.textContent = host.name;

      const countPill = document.createElement('span');
      countPill.className = 'host-gpu-pill';
      countPill.textContent = `${host.devices.length} GPUs`;

      const metrics = document.createElement('span');
      metrics.className = 'host-metrics';

      const vramSpan = document.createElement('span');
      vramSpan.textContent = `${vramUsed.toFixed(1)} GiB / ${vramTotal.toFixed(1)} GiB`;

      const wattsSpan = document.createElement('span');
      wattsSpan.textContent = `${Math.round(power)}W`;

      const tempPill = document.createElement('span');
      tempPill.className = 'temp-pill' + (maxTemp >= 65 ? ' warm' : '');
      tempPill.textContent = `${Math.round(maxTemp)}°C`;

      metrics.append(vramSpan, wattsSpan, tempPill);
      toggleBtn.append(chev, nameEl, countPill, metrics);
      block.appendChild(toggleBtn);

      const track = document.createElement('div');
      track.className = 'bar-track';
      const fill = document.createElement('div');
      fill.className = barClassForFraction(frac);
      fill.style.width = Math.round(frac * 100) + '%';
      track.appendChild(fill);
      block.appendChild(track);

      const grid = document.createElement('div');
      grid.className = 'gpu-grid';

      for (const gpu of host.devices) {
        const gVramFrac = gpu.vramTotal > 0 ? gpu.vramUsed / gpu.vramTotal : 0;
        const gUtilFrac = gpu.util / 100;

        const tile = document.createElement('div');
        tile.className = 'gpu-tile';

        const head = document.createElement('div');
        head.className = 'gpu-tile-head';
        const idxBadge = document.createElement('span');
        idxBadge.className = 'gpu-idx';
        idxBadge.textContent = `GPU ${gpu.index}`;
        const modelSpan = document.createElement('span');
        modelSpan.className = 'gpu-model-name';
        modelSpan.textContent = gpu.name;
        const utilPill = document.createElement('span');
        utilPill.className = 'gpu-util-pill' + (gUtilFrac >= 0.65 ? ' warm' : '');
        utilPill.textContent = `${gpu.util}%`;
        head.append(idxBadge, modelSpan, utilPill);

        const gTrack = document.createElement('div');
        gTrack.className = 'bar-track';
        const gFill = document.createElement('div');
        gFill.className = barClassForFraction(gVramFrac);
        gFill.style.width = Math.round(gVramFrac * 100) + '%';
        gTrack.appendChild(gFill);

        const vramRow = document.createElement('div');
        vramRow.className = 'gpu-vram-row';
        const vLeft = document.createElement('span');
        vLeft.textContent = `${gpu.vramUsed.toFixed(1)} GiB / ${gpu.vramTotal.toFixed(1)} GiB`;
        const vRight = document.createElement('span');
        vRight.textContent = `${Math.round(gVramFrac * 100)}%`;
        vramRow.append(vLeft, vRight);

        const teleRow = document.createElement('div');
        teleRow.className = 'gpu-tele-row';
        const gTemp = document.createElement('span');
        gTemp.className = 'temp-pill' + (gpu.temp >= 65 ? ' warm' : '');
        gTemp.textContent = `${gpu.temp}°C`;
        const gPow = document.createElement('span');
        gPow.textContent = `${gpu.power}/${gpu.powerCap}W`;
        const gClk = document.createElement('span');
        gClk.className = 'gpu-clock';
        gClk.textContent = `${gpu.clock} MHz`;
        teleRow.append(gTemp, gPow, gClk);

        tile.append(head, gTrack, vramRow, teleRow);

        if (gpu.services.length > 0) {
          const tags = document.createElement('div');
          tags.className = 'svc-tags';
          for (const svc of gpu.services) {
            const tag = document.createElement('span');
            tag.className = 'svc-tag ' + svc;
            tag.textContent = svc;
            tags.appendChild(tag);
          }
          tile.appendChild(tags);
        }

        grid.appendChild(tile);
      }

      block.appendChild(grid);
      container.appendChild(block);

      if (hostIdx < state.hosts.length - 1) {
        const div = document.createElement('div');
        div.className = 'soft-divider';
        container.appendChild(div);
      }
    });
  }

  function renderHudHostPips() {
    const container = document.getElementById('hud-hosts-pips');
    if (!container) return;
    container.textContent = '';

    for (const host of state.hosts) {
      const vramUsed = host.devices.reduce((s, d) => s + d.vramUsed, 0);
      const vramTotal = host.devices.reduce((s, d) => s + d.vramTotal, 0);
      const frac = vramTotal > 0 ? vramUsed / vramTotal : 0;

      const row = document.createElement('div');
      row.className = 'hud-host-row';

      const name = document.createElement('span');
      name.className = 'hud-host-name';
      name.textContent = host.name;

      const pips = document.createElement('div');
      pips.className = 'hud-pip-strip';

      for (const gpu of host.devices) {
        const gVram = gpu.vramTotal > 0 ? clamp(gpu.vramUsed / gpu.vramTotal, 0, 1) : 0;
        const gUtil = clamp(gpu.util / 100, 0, 1);
        const load = Math.max(gVram, gUtil);

        const pip = document.createElement('div');
        pip.className = 'hud-pip';
        pip.title = `${host.name} GPU ${gpu.index} · ${gpu.name} · VRAM ${Math.round(gVram * 100)}%`;

        const fill = document.createElement('div');
        fill.className = 'hud-pip-fill';
        fill.style.height = Math.max(3, Math.round(14 * load)) + 'px';
        fill.style.background = utilColorHex(load);

        pip.appendChild(fill);
        pips.appendChild(pip);
      }

      const pct = document.createElement('span');
      pct.className = 'hud-host-pct';
      pct.textContent = `${Math.round(frac * 100)}%`;

      row.append(name, pips, pct);
      container.appendChild(row);
    }
  }

  function renderAll() {
    const loc = state.local;
    const fleet = computeFleetSummary();
    const gpuFrac = loc.gpuPct / 100;
    const ramFrac = loc.ramUsedGiB / loc.ramTotalGiB;
    const vramPct = Math.round(fleet.vramFrac * 100);
    const peakGpu = Math.max(...loc.history);

    // Menu bar
    if (mbLabel) mbLabel.textContent = `${loc.gpuPct}%·${fleet.totalGPUs}G`;

    // Overview: This Mac
    updateRadialGauge('ov-mac-ring', 29, gpuFrac);
    updateSparkline('ov-mac-spark-area', 'ov-mac-spark-line', loc.history, 120, 34, gpuFrac);
    const ovMacPct = document.getElementById('ov-mac-pct');
    if (ovMacPct) ovMacPct.textContent = `${loc.gpuPct}%`;
    const ovMacRam = document.getElementById('ov-mac-ram');
    if (ovMacRam) ovMacRam.textContent = `${loc.ramUsedGiB.toFixed(1)} GiB / ${loc.ramTotalGiB.toFixed(1)} GiB`;
    const ovMacRamBar = document.getElementById('ov-mac-ram-bar');
    if (ovMacRamBar) {
      ovMacRamBar.style.width = Math.round(ramFrac * 100) + '%';
      ovMacRamBar.className = barClassForFraction(ramFrac);
    }

    // Overview: GPU Fleet
    updateRadialGauge('ov-fleet-ring', 29, fleet.vramFrac);
    const ovFleetPct = document.getElementById('ov-fleet-pct');
    if (ovFleetPct) ovFleetPct.textContent = `${vramPct}%`;
    const ovFleetVram = document.getElementById('ov-fleet-vram');
    if (ovFleetVram) ovFleetVram.textContent = `${fleet.totalVramUsed.toFixed(1)} GiB / ${fleet.totalVramTotal.toFixed(1)} GiB`;
    const ovFleetWatts = document.getElementById('ov-fleet-watts');
    if (ovFleetWatts) {
      const svg = ovFleetWatts.querySelector('svg');
      ovFleetWatts.textContent = '';
      if (svg) ovFleetWatts.appendChild(svg);
      ovFleetWatts.appendChild(document.createTextNode(` ${Math.round(fleet.totalPower)}W`));
    }
    const ovFleetTemp = document.getElementById('ov-fleet-temp');
    if (ovFleetTemp) {
      const svg = ovFleetTemp.querySelector('svg');
      ovFleetTemp.textContent = '';
      if (svg) ovFleetTemp.appendChild(svg);
      ovFleetTemp.appendChild(document.createTextNode(` ${Math.round(fleet.maxTemp)}°C`));
      ovFleetTemp.className = 'micro-pill ' + (fleet.maxTemp >= 65 ? 'amber' : 'teal');
    }
    renderPerGPUStrip(fleet.allDevices);

    // Local Tab
    updateRadialGauge('loc-gpu-ring', 32.5, gpuFrac);
    updateSparkline('loc-gpu-spark-area', 'loc-gpu-spark-line', loc.history, 180, 44, gpuFrac);
    const setText = (id, text) => {
      const el = document.getElementById(id);
      if (el) el.textContent = text;
    };
    setText('loc-gpu-pct', `${loc.gpuPct}%`);
    setText('loc-gpu-peak', `Peak ${peakGpu}%`);
    setText('loc-renderer', `${loc.rendererPct}%`);
    setText('loc-tiler', `${loc.tilerPct}%`);
    setText('loc-inuse', `${loc.gpuInUseGiB.toFixed(1)} GiB`);
    setText('loc-alloc', `${loc.gpuAllocGiB.toFixed(1)} GiB`);
    setText('loc-ram-val', `${loc.ramUsedGiB.toFixed(1)} GiB / ${loc.ramTotalGiB.toFixed(1)} GiB`);
    setText('loc-ram-pct', `${Math.round(ramFrac * 100)}% used`);
    const locRamBar = document.getElementById('loc-ram-bar');
    if (locRamBar) {
      locRamBar.style.width = Math.round(ramFrac * 100) + '%';
      locRamBar.className = barClassForFraction(ramFrac);
    }

    // GPUs & Fleet Tab
    updateRadialGauge('flt-vram-ring', 32.5, fleet.vramFrac);
    setText('flt-vram-pct', `${vramPct}%`);
    setText('flt-vram-readout', `${fleet.totalVramUsed.toFixed(1)} GiB / ${fleet.totalVramTotal.toFixed(1)} GiB`);
    const fltVramBar = document.getElementById('flt-vram-bar');
    if (fltVramBar) {
      fltVramBar.style.width = `${vramPct}%`;
      fltVramBar.className = barClassForFraction(fleet.vramFrac);
    }
    setText('flt-power-readout', `${Math.round(fleet.totalPower)} / 1200W`);
    const fltTempEl = document.getElementById('flt-temp-readout');
    if (fltTempEl) {
      fltTempEl.textContent = `Max ${Math.round(fleet.maxTemp)}°C`;
      fltTempEl.className = 'micro-pill ' + (fleet.maxTemp >= 65 ? 'amber' : 'teal');
    }
    setText('flt-kpi-24h', state.requests24h.toLocaleString('en-US'));
    renderFleetHosts();

    // Floating HUD (Expanded + Compact)
    const accentCls = 'hud-val-accent' + (gpuFrac >= 0.65 ? ' warm' : '');
    const hudExpGpu = document.getElementById('hud-exp-gpu');
    if (hudExpGpu) {
      hudExpGpu.textContent = `GPU ${loc.gpuPct}%`;
      hudExpGpu.className = accentCls;
    }
    const hudCmpGpu = document.getElementById('hud-cmp-gpu');
    if (hudCmpGpu) {
      hudCmpGpu.textContent = `GPU ${loc.gpuPct}%`;
      hudCmpGpu.className = accentCls;
    }
    setText('hud-exp-ram', `· ${loc.ramUsedGiB.toFixed(1)}/${loc.ramTotalGiB.toFixed(1)} GiB`);
    setText('hud-cmp-ram', `· ${loc.ramUsedGiB.toFixed(1)}/${loc.ramTotalGiB.toFixed(1)} GiB`);
    updateSparkline('hud-mac-spark-area', 'hud-mac-spark-line', loc.history, 240, 22, gpuFrac);

    setText('hud-exp-fleet-meta', `${fleet.totalGPUs}G · ${Math.round(fleet.totalPower)}W · ${Math.round(fleet.maxTemp)}°C`);
    const hudCmpVram = document.getElementById('hud-cmp-fleet-vram');
    if (hudCmpVram) {
      hudCmpVram.textContent = `${fleet.totalGPUs}G ${vramPct}%`;
      hudCmpVram.className = 'hud-val-accent' + (fleet.vramFrac >= 0.65 ? ' warm' : '');
    }
    setText('hud-cmp-fleet-meta', `· ${Math.round(fleet.totalPower)}W · ${Math.round(fleet.maxTemp)}°C · 4M`);
    renderHudHostPips();
  }

  function showPanel(name) {
    const isSettings = name === 'settings';
    state.inSettings = isSettings;
    if (!isSettings) {
      state.activeTab = name;
    }

    panels.forEach((p) => p.classList.toggle('active', p.getAttribute('data-panel') === name));
    tabBtns.forEach((b) => b.classList.toggle('active', !isSettings && b.getAttribute('data-tab') === name));

    if (settingsBtn) settingsBtn.classList.toggle('on', isSettings);
    if (tabBarWrap) tabBarWrap.classList.toggle('hidden', isSettings);
    if (signalsStrip) signalsStrip.classList.toggle('hidden', isSettings);
    if (popBody) popBody.classList.toggle('settings-mode', isSettings);
    popover.classList.toggle('settings-open', isSettings);
  }

  function setPopOut(next) {
    state.isPopOut = next;
    popover.classList.toggle('popout-window', next);
    if (menuPopout) {
      const labelSpan = menuPopout.querySelector('span');
      if (labelSpan) labelSpan.textContent = next ? 'Dock to Popover' : 'Open Dashboard Window';
    }
  }

  function setHudVisible(visible) {
    state.isHudVisible = visible;
    if (hudEl) hudEl.classList.toggle('hidden', !visible);
    if (hudBtn) {
      hudBtn.classList.toggle('on', visible);
      hudBtn.title = visible ? 'Hide Floating HUD' : 'Show Floating HUD';
    }
    if (settingsHudVisible) settingsHudVisible.checked = visible;
  }

  function setHudCompact(compact) {
    state.isHudCompact = compact;
    if (hudEl) hudEl.classList.toggle('compact', compact);
    if (hudModeBtn) hudModeBtn.title = compact ? 'Expand HUD' : 'Compact HUD';
    const hudModeIcon = document.getElementById('hud-mode-icon');
    if (hudModeIcon) {
      const path = hudModeIcon.querySelector('path');
      if (path) {
        path.setAttribute(
          'd',
          compact
            ? 'M4 12h16M12 8V4m0 0L9 7m3-3l3 3M12 16v4m0 0l-3-3m3 3l3-3'
            : 'M4 12h16M12 4v4m0 0l-3-3m3 3l3-3M12 20v-4m0 0l-3 3m3-3l3 3'
        );
      }
    }
    if (settingsHudCompact) settingsHudCompact.checked = compact;
  }

  function closeMoreMenu() {
    if (moreMenu) moreMenu.classList.remove('open');
    if (moreBtn) moreBtn.setAttribute('aria-expanded', 'false');
  }

  function triggerLiveRefresh() {
    if (refreshBtn) {
      refreshBtn.classList.remove('spinning');
      void refreshBtn.offsetWidth;
      refreshBtn.classList.add('spinning');
    }

    // Update Apple Silicon local metrics realistically
    const nextGpu = Math.round(clamp(state.local.gpuPct + (Math.random() * 30 - 14), 14, 84));
    state.local.gpuPct = nextGpu;
    state.local.rendererPct = Math.round(clamp(nextGpu * (0.82 + Math.random() * 0.14), 6, 95));
    state.local.tilerPct = Math.round(clamp(nextGpu * (0.24 + Math.random() * 0.16), 4, 48));
    state.local.gpuInUseGiB = +(clamp(2.8 + (nextGpu / 100) * 5.2, 2.2, 9.6)).toFixed(1);
    state.local.gpuAllocGiB = +(state.local.gpuInUseGiB + 1.8 + Math.random() * 1.4).toFixed(1);
    state.local.ramUsedGiB = +(clamp(state.local.ramUsedGiB + (Math.random() * 2.6 - 1.2), 21.0, 48.0)).toFixed(1);
    state.local.history = [...state.local.history.slice(1), nextGpu];

    // Update all 10 fleet GPUs dynamically
    for (const host of state.hosts) {
      for (const gpu of host.devices) {
        const deltaUtil = Math.round(Math.random() * 22 - 11);
        gpu.util = clamp(gpu.util + deltaUtil, 8, 94);
        const deltaVram = (Math.random() * 2.4 - 1.1);
        gpu.vramUsed = +(clamp(gpu.vramUsed + deltaVram, 3.2, gpu.vramTotal - 1.5)).toFixed(1);
        gpu.temp = clamp(Math.round(39 + gpu.util * 0.34 + (Math.random() * 4 - 2)), 38, 76);
        const baseW = gpu.index === 0 && host.id === 'gpu-node-01' ? 115 : 22;
        gpu.power = clamp(Math.round(baseW + gpu.util * (host.id === 'gpu-node-01' ? 0.8 : 0.25)), 16, gpu.powerCap - 20);
        gpu.clock = Math.round(1260 + gpu.util * 9.5);
      }
    }

    state.requests24h += Math.floor(2 + Math.random() * 8);
    if (syncTimeEl) syncTimeEl.textContent = 'Updated just now';
    if (hudUpdatedEl) hudUpdatedEl.textContent = 'Just now';
    if (settingsSyncEl) settingsSyncEl.textContent = 'Synced just now';

    renderAll();
  }

  // Tab navigation & card jump triggers
  tabBtns.forEach((btn) => {
    btn.addEventListener('click', () => showPanel(btn.getAttribute('data-tab')));
  });

  document.querySelectorAll('[data-jump-tab]').forEach((el) => {
    const go = () => showPanel(el.getAttribute('data-jump-tab'));
    el.addEventListener('click', go);
    if (el.getAttribute('role') === 'button') {
      el.addEventListener('keydown', (e) => {
        if (e.key === 'Enter' || e.key === ' ') {
          e.preventDefault();
          go();
        }
      });
    }
  });

  // Menu bar toggle
  if (mbBtn) {
    mbBtn.addEventListener('click', () => {
      const isHidden = popover.classList.toggle('hidden');
      mbBtn.classList.toggle('active', !isHidden);
      mbBtn.setAttribute('aria-expanded', String(!isHidden));
      closeMoreMenu();
    });
  }

  // Header cluster actions
  if (refreshBtn) refreshBtn.addEventListener('click', triggerLiveRefresh);
  if (hudRefreshBtn) hudRefreshBtn.addEventListener('click', triggerLiveRefresh);

  if (hudBtn) {
    hudBtn.addEventListener('click', () => setHudVisible(!state.isHudVisible));
  }

  if (hudCloseBtn) {
    hudCloseBtn.addEventListener('click', () => setHudVisible(false));
  }

  if (hudModeBtn) {
    hudModeBtn.addEventListener('click', () => setHudCompact(!state.isHudCompact));
  }

  if (settingsBtn) {
    settingsBtn.addEventListener('click', () => {
      showPanel(state.inSettings ? state.activeTab : 'settings');
    });
  }

  if (settingsBackBtn) {
    settingsBackBtn.addEventListener('click', () => showPanel(state.activeTab));
  }

  // More (...) dropdown menu (secondary window actions)
  if (moreBtn && moreMenu) {
    moreBtn.addEventListener('click', (e) => {
      e.stopPropagation();
      const open = moreMenu.classList.toggle('open');
      moreBtn.setAttribute('aria-expanded', String(open));
    });

    moreMenu.querySelectorAll('[data-menu-action]').forEach((item) => {
      item.addEventListener('click', () => {
        const action = item.getAttribute('data-menu-action');
        closeMoreMenu();
        if (action === 'popout') setPopOut(!state.isPopOut);
      });
    });

    document.addEventListener('click', (e) => {
      if (!moreMenu.contains(e.target) && e.target !== moreBtn) {
        closeMoreMenu();
      }
    });

    document.addEventListener('keydown', (e) => {
      if (e.key === 'Escape') {
        closeMoreMenu();
        hideResetAlert();
      }
    });
  }

  // Merged Signals header pill & inline drawer
  if (signalsStrip && signalsToggle) {
    signalsToggle.addEventListener('click', () => {
      const open = signalsStrip.classList.toggle('open');
      signalsToggle.classList.toggle('open', open);
      signalsToggle.setAttribute('aria-expanded', String(open));
    });
  }

  // Best Route Now 1-click Copy button
  let copyRouteTimer = null;
  if (copyRouteBtn) {
    copyRouteBtn.addEventListener('click', async () => {
      const route = copyRouteBtn.getAttribute('data-route') || '';
      if (route && navigator.clipboard && navigator.clipboard.writeText) {
        try {
          await navigator.clipboard.writeText(route);
        } catch (_) {}
      }
      copyRouteBtn.classList.add('copied');
      if (copyRouteLbl) copyRouteLbl.textContent = 'Copied';
      if (copyRouteTimer) clearTimeout(copyRouteTimer);
      copyRouteTimer = setTimeout(() => {
        copyRouteBtn.classList.remove('copied');
        if (copyRouteLbl) copyRouteLbl.textContent = 'Copy';
      }, 1500);
    });
  }

  // macOS Proactive Reset Alert toast preview
  let alertToastTimer = null;
  function hideResetAlert() {
    if (!alertToast) return;
    alertToast.classList.remove('visible');
    alertToast.setAttribute('aria-hidden', 'true');
    if (alertToastTimer) {
      clearTimeout(alertToastTimer);
      alertToastTimer = null;
    }
  }

  function showResetAlert() {
    if (!alertToast) return;
    alertToast.classList.add('visible');
    alertToast.setAttribute('aria-hidden', 'false');
    if (alertToastTimer) clearTimeout(alertToastTimer);
    alertToastTimer = setTimeout(hideResetAlert, 4600);
  }

  if (previewAlertBtn) previewAlertBtn.addEventListener('click', showResetAlert);
  if (settingsPreviewAlertBtn) settingsPreviewAlertBtn.addEventListener('click', showResetAlert);
  if (alertCloseBtn) alertCloseBtn.addEventListener('click', hideResetAlert);

  // Settings 3-pane sidebar navigation
  const paneMeta = {
    general: { title: 'General & HUD', sub: 'Polling presets, Low Power Mode, proactive alerts, and Floating HUD' },
    fleet: { title: 'Remote Fleet', sub: 'Primary Fleet URL, 7 Quick-Connect presets, and live connection probes' },
    sources: { title: 'Sources & Privacy', sub: 'Detected local runtimes, read-only harnesses, and fail-closed allowlist guardrails' }
  };

  const settingsNavBtns = document.querySelectorAll('.settings-nav-btn');
  const settingsPanes = document.querySelectorAll('.settings-pane');
  const paneTitleEl = document.getElementById('settings-pane-title');
  const paneSubEl = document.getElementById('settings-pane-sub');

  settingsNavBtns.forEach((btn) => {
    btn.addEventListener('click', () => {
      const key = btn.getAttribute('data-spane');
      settingsNavBtns.forEach((b) => b.classList.toggle('active', b === btn));
      settingsPanes.forEach((p) => p.classList.toggle('active', p.getAttribute('data-spane-body') === key));
      if (paneMeta[key]) {
        if (paneTitleEl) paneTitleEl.textContent = paneMeta[key].title;
        if (paneSubEl) paneSubEl.textContent = paneMeta[key].sub;
      }
    });
  });

  // Settings General toggles synced with Floating HUD
  if (settingsHudCompact) {
    settingsHudCompact.addEventListener('change', () => setHudCompact(settingsHudCompact.checked));
  }
  if (settingsHudVisible) {
    settingsHudVisible.addEventListener('change', () => setHudVisible(settingsHudVisible.checked));
  }

  // Settings Poll Interval presets + slider
  function syncPollInterval(sec) {
    const val = clamp(parseInt(sec, 10) || 10, 5, 120);
    if (settingsPollVal) settingsPollVal.textContent = `${val}s`;
    if (settingsPollSlider) settingsPollSlider.value = String(val);
    settingsPollPresets.forEach((b) => {
      b.classList.toggle('active', parseInt(b.getAttribute('data-poll'), 10) === val);
    });
  }

  settingsPollPresets.forEach((btn) => {
    btn.addEventListener('click', () => syncPollInterval(btn.getAttribute('data-poll')));
  });
  if (settingsPollSlider) {
    settingsPollSlider.addEventListener('input', () => syncPollInterval(settingsPollSlider.value));
  }

  // Settings Save & Refresh
  if (settingsSaveBtn && settingsSaveStatus) {
    settingsSaveBtn.addEventListener('click', () => {
      settingsSaveStatus.textContent = '✓ Saved & refreshing';
      settingsSaveStatus.classList.add('ok');
      triggerLiveRefresh();
      setTimeout(() => {
        settingsSaveStatus.textContent = 'Saved to config.json';
        settingsSaveStatus.classList.remove('ok');
      }, 1800);
    });
  }

  // Settings Fleet Quick-Connect presets & allowlist-aware live connection tester
  const testUrlInput = document.getElementById('demo-test-url');
  const testOut = document.getElementById('demo-test-out');
  const testBtn = document.getElementById('demo-test-btn');
  const presetHelper = document.getElementById('demo-preset-helper');
  const presetBtns = document.querySelectorAll('#demo-presets .preset-btn');
  let selectedProbeMsg = 'Connected · 10 GPUs detected · 12 ms';

  presetBtns.forEach((btn) => {
    btn.addEventListener('click', () => {
      presetBtns.forEach((b) => b.classList.toggle('active', b === btn));
      if (testUrlInput) testUrlInput.value = btn.getAttribute('data-url') || '';
      if (presetHelper) presetHelper.textContent = btn.getAttribute('data-helper') || '';
      selectedProbeMsg = btn.getAttribute('data-msg') || 'Connected · HTTP 200 · 11 ms';
      if (testOut) {
        testOut.className = 'test-out';
        testOut.textContent = 'Ready to test ' + (testUrlInput ? testUrlInput.value : '');
      }
    });
  });

  function runSimulatedProbe(raw, outEl, successMsg) {
    if (!outEl) return;
    const trimmed = (raw || '').trim();
    if (!trimmed.startsWith('http://') && !trimmed.startsWith('https://')) {
      outEl.className = 'test-out err';
      outEl.textContent = 'Blocked: enter a valid http:// or https:// URL.';
      return;
    }
    if (trimmed.includes('169.254.169.254') || trimmed.includes('metadata.google.internal') || trimmed.includes('@')) {
      outEl.className = 'test-out err';
      outEl.textContent = 'Blocked by AllowlistPolicy: SSRF / metadata or userinfo URL rejected.';
      return;
    }
    outEl.className = 'test-out';
    outEl.textContent = 'Testing ' + trimmed + '...';
    setTimeout(() => {
      outEl.className = 'test-out ok';
      outEl.textContent = '✓ ' + successMsg;
    }, 260);
  }

  if (testBtn && testOut) {
    testBtn.addEventListener('click', () => {
      runSimulatedProbe(testUrlInput ? testUrlInput.value : '', testOut, selectedProbeMsg);
    });
  }

  const primaryUrl = document.getElementById('demo-primary-url');
  const primaryTest = document.getElementById('demo-primary-test');
  const primaryOut = document.getElementById('demo-primary-out');
  if (primaryTest && primaryOut) {
    primaryTest.addEventListener('click', () => {
      runSimulatedProbe(primaryUrl ? primaryUrl.value : '', primaryOut, 'Connected · 2 hosts · 10 GPUs · 14 ms');
    });
  }

  // Electricity rate calculator (¢/kWh -> live $/hr, $/d, $/mo)
  const elecRateInput = document.getElementById('settings-elec-rate');
  const elecPreview = document.getElementById('settings-elec-preview');
  const ovFleetCost = document.getElementById('ov-fleet-cost');

  function updateElectricityCostDisplay() {
    const rawRate = elecRateInput ? parseFloat(elecRateInput.value) : 16.84;
    const rateCents = Number.isFinite(rawRate) && rawRate >= 0 ? Math.min(rawRate, 500) : 16.84;
    const wattsText = document.getElementById('ov-fleet-watts')?.textContent || '410W';
    const wattsMatch = wattsText.match(/(\d+)/);
    const watts = wattsMatch ? parseInt(wattsMatch[1], 10) : 410;
    const usdPerHour = (watts / 1000) * (rateCents / 100);
    const usdPerDay = usdPerHour * 24;
    const usdPerMonth = usdPerDay * 30;
    const hrStr = '$' + usdPerHour.toFixed(2) + '/hr';
    const dayStr = '$' + usdPerDay.toFixed(2) + '/d';
    const moStr = '~$' + Math.round(usdPerMonth) + '/mo';
    if (ovFleetCost) {
      ovFleetCost.textContent = hrStr;
      ovFleetCost.title = `${dayStr} · ${moStr} @ ${rateCents.toFixed(2)}¢/kWh`;
    }
    if (elecPreview) {
      elecPreview.textContent = `At ${watts}W: ${hrStr} · ${dayStr} · ${moStr}`;
    }
  }

  if (elecRateInput) {
    elecRateInput.addEventListener('input', updateElectricityCostDisplay);
  }
  const origRefreshBtn = document.getElementById('demo-refresh-btn');
  if (origRefreshBtn) {
    origRefreshBtn.addEventListener('click', () => setTimeout(updateElectricityCostDisplay, 20));
  }

  // Initial render
  renderAll();
  updateElectricityCostDisplay();
})();
