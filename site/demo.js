    document.querySelectorAll('.copy-btn').forEach((btn) => {
      btn.addEventListener('click', async () => {
        const text = btn.getAttribute('data-copy');
        try {
          await navigator.clipboard.writeText(text);
          const prev = btn.textContent;
          btn.textContent = 'Copied';
          setTimeout(() => { btn.textContent = prev; }, 1400);
        } catch (_) {}
      });
    });

    // Interactive LLMMonitor macOS preview
    const popover = document.getElementById('demo-popover');
    const mbBtn = document.getElementById('demo-menubar-btn');
    const hudBtn = document.getElementById('demo-hud-btn');
    const hudEl = document.getElementById('demo-hud');
    const hudModeBtn = document.getElementById('demo-hud-mode');
    const hudExtra = document.getElementById('demo-hud-extra');
    const settingsBtn = document.getElementById('demo-settings-btn');
    const refreshBtn = document.getElementById('demo-refresh-btn');
    const tabBtns = document.querySelectorAll('#demo-tabs .tab-btn');
    const panels = document.querySelectorAll('.demo-panel');

    function showPanel(name) {
      panels.forEach((p) => p.classList.toggle('active', p.getAttribute('data-panel') === name));
      tabBtns.forEach((b) => b.classList.toggle('active', b.getAttribute('data-tab') === name));
      if (settingsBtn) settingsBtn.classList.toggle('on', name === 'settings');
    }

    tabBtns.forEach((btn) => {
      btn.addEventListener('click', () => showPanel(btn.getAttribute('data-tab')));
    });

    if (settingsBtn) {
      settingsBtn.addEventListener('click', () => {
        const isSettings = settingsBtn.classList.contains('on');
        showPanel(isSettings ? 'overview' : 'settings');
      });
    }

    if (mbBtn && popover) {
      mbBtn.addEventListener('click', () => {
        const isHidden = popover.classList.toggle('hidden');
        mbBtn.classList.toggle('active', !isHidden);
      });
    }

    if (hudBtn && hudEl) {
      hudBtn.addEventListener('click', () => {
        const isHidden = hudEl.classList.toggle('hidden');
        hudBtn.classList.toggle('on', !isHidden);
      });
    }

    if (hudModeBtn && hudExtra) {
      hudModeBtn.addEventListener('click', () => {
        const compact = hudExtra.classList.toggle('hidden');
        hudModeBtn.textContent = compact ? 'Expand' : 'Compact';
      });
    }

    if (refreshBtn) {
      refreshBtn.addEventListener('click', () => {
        const gpu = Math.floor(24 + Math.random() * 44);
        const vram = Math.floor(46 + Math.random() * 24);
        const watts = Math.floor(340 + Math.random() * 140);
        const temp = Math.floor(49 + Math.random() * 11);
        document.getElementById('demo-mb-label').textContent = gpu + '%\u00b710G';
        document.getElementById('demo-local-meta').textContent = 'GPU ' + gpu + '% \u00b7 28 / 64 GB \u00b7 Normal';
        document.getElementById('demo-local-pct').textContent = gpu + '%';
        document.getElementById('demo-local-bar').style.width = gpu + '%';
        document.getElementById('demo-local-bar2').style.width = gpu + '%';
        document.getElementById('demo-fleet-meta').textContent = Math.round(vram * 2.64) + ' / 264 GB VRAM \u00b7 ' + watts + 'W \u00b7 ' + temp + '\u00b0C';
        document.getElementById('demo-fleet-bar').style.width = vram + '%';
        document.getElementById('demo-hud-local').textContent = 'GPU ' + gpu + '% \u00b7 28/64G';
        document.getElementById('demo-hud-fleet').textContent = '10G ' + vram + '% \u00b7 ' + watts + 'W \u00b7 ' + temp + '\u00b0C';
        document.getElementById('demo-sync-time').textContent = 'Updated just now \u00b7 v1.2.0';
      });
    }

    const testUrlInput = document.getElementById('demo-test-url');
    const testOut = document.getElementById('demo-test-out');
    const testBtn = document.getElementById('demo-test-btn');
    let selectedProbeMsg = 'Connected \u00b7 10 GPUs detected \u00b7 12 ms';

    document.querySelectorAll('#demo-presets .preset-btn').forEach((btn) => {
      btn.addEventListener('click', () => {
        if (testUrlInput) testUrlInput.value = btn.getAttribute('data-url') || '';
        selectedProbeMsg = btn.getAttribute('data-msg') || 'Connected \u00b7 HTTP 200 \u00b7 11 ms';
        if (testOut) testOut.textContent = 'Ready to test ' + (testUrlInput ? testUrlInput.value : '');
      });
    });

    if (testBtn && testOut) {
      testBtn.addEventListener('click', () => {
        const raw = (testUrlInput ? testUrlInput.value : '').trim();
        if (!raw.startsWith('http://') && !raw.startsWith('https://')) {
          testOut.style.color = '#dc2626';
          testOut.textContent = 'Enter a valid http:// or https:// URL.';
          return;
        }
        testOut.style.color = '#6e6e73';
        testOut.textContent = 'Testing ' + raw + '...';
        setTimeout(() => {
          testOut.style.color = '#248a54';
          testOut.textContent = selectedProbeMsg;
        }, 280);
      });
    }
