/* Embedded self-hosted Surfer FST waveform controller for Micral N. */
"use strict";
(() => {
  const panel = document.getElementById("waveform_panel");
  const toggleIcon = panel.querySelector(".waveform-toggle-icon");
  const frame = document.getElementById("surfer_frame");
  const captureBtn = document.getElementById("waveform_capture");
  const refreshBtn = document.getElementById("waveform_refresh");
  const downloadLink = document.getElementById("waveform_download");
  const status = document.getElementById("waveform_status");
  const summaryStatus = document.getElementById("waveform_summary_status");
  const presetSelect = document.getElementById("waveform_signals");
  const cyclesInput = document.getElementById("capture_cycles");

  const STORAGE_KEY = "micral_waveform_open";
  const PREFIX = "TOP.micral_n.";
  const WAVE_SIGNALS = {
    cpu: [
      "clk", "rst_n", "cpu_enable", "cpu_ready", "retired", "halted",
      "pc", "accumulator", "flags",
      "bus_mem_read", "bus_write", "bus_io_read", "bus_io_write",
      "bus_addr", "bus_data", "cpu.state"
    ],
    panel: [
      "clk", "rst_n", "cpu_enable", "cpu_ready", "substitute", "switch_data",
      "panel_input", "pc", "bus_addr", "bus_data",
      "last_output_port", "last_output_data", "host_mem_write", "host_mem_addr"
    ],
    io: [
      "clk", "rst_n", "cpu_ready", "io_port", "io_read", "io_write",
      "io_data_i", "io_data_o", "tty_rx_push", "tty_rx_data", "tty_rx_full",
      "tty_tx_strobe", "tty_tx_data", "rx_empty", "rx_pop",
      "pile_push", "pile_pop", "pile_sp"
    ],
  };

  let captureVersion = 0;
  let surferAvailable = null;

  function syncCollapsedUi() {
    toggleIcon.textContent = panel.open ? "−" : "+";
    try {
      localStorage.setItem(STORAGE_KEY, panel.open ? "1" : "0");
    } catch (_) {
      /* ignore storage restrictions */
    }
  }

  try {
    const saved = localStorage.getItem(STORAGE_KEY);
    if (saved === "0") panel.open = false;
  } catch (_) {
    /* ignore */
  }
  syncCollapsedUi();
  panel.addEventListener("toggle", syncCollapsedUi);

  function loadWaveform() {
    if (!captureVersion) return;
    if (surferAvailable === false) {
      status.textContent = "Surfer assets not bundled here; use Download FST to inspect locally.";
      return;
    }
    const url = new URL("/surfer/", location.origin);
    url.searchParams.set("load_url", `${location.origin}/waveform.fst?capture=${captureVersion}`);
    url.searchParams.set("view", presetSelect.value);
    url.hash = "dev";
    frame.src = url.href;
  }

  frame.addEventListener("load", () => {
    if (!frame.src.includes("load_url=")) return;
    const source = frame.src;
    let attempts = 0;
    const timer = setInterval(() => {
      if (frame.src !== source) {
        clearInterval(timer);
        return;
      }
      if (typeof frame.contentWindow?.inject_message === "function") {
        clearInterval(timer);
        const signals = WAVE_SIGNALS[presetSelect.value] || WAVE_SIGNALS.cpu;
        const commands = signals.map(name => `variable_add ${PREFIX}${name}`).join("\n");
        const message = JSON.stringify({
          LoadCommandFromData: Array.from(new TextEncoder().encode(commands + "\ntoggle_side_panel\n")),
        });
        frame.contentWindow.postMessage({ command: "InjectMessage", message }, location.origin);
      } else if (++attempts >= 150) {
        clearInterval(timer);
        status.textContent = "Surfer did not respond; click Reload or Download FST.";
      }
    }, 100);
  });

  window.addEventListener("micral:health", evt => {
    const info = evt.detail || {};
    surferAvailable = !!info.surfer;
    if (!surferAvailable) {
      status.textContent = "Surfer assets unavailable outside Docker; FST capture and download still work.";
    }
  });

  window.addEventListener("micral:state", evt => {
    const s = evt.detail || {};
    if (s.captureVersion && s.captureVersion !== captureVersion) {
      captureVersion = s.captureVersion;
      const msg = `Capture #${captureVersion} · ${s.captureCycles} cycles (from ${s.captureStartCycle})`;
      summaryStatus.textContent = msg;
      refreshBtn.hidden = false;
      downloadLink.hidden = false;
      downloadLink.href = `/waveform.fst?capture=${captureVersion}`;
    }
  });

  captureBtn.addEventListener("click", async () => {
    const cycles = Math.max(1, Math.min(65536, parseInt(cyclesInput.value, 10) || 512));
    cyclesInput.value = String(cycles);
    captureBtn.disabled = true;
    status.textContent = `Capturing ${cycles} RTL cycles…`;
    summaryStatus.textContent = "Capturing…";
    try {
      const response = await fetch("/api/control", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ action: "CAPTURE", cycles }),
      });
      const s = await response.json();
      if (!response.ok) throw Error(s.error || response.status);
      captureVersion = s.captureVersion || captureVersion + 1;
      const msg = `Captured ${s.captureCycles} cycles from cycle ${s.captureStartCycle}`;
      status.textContent = msg;
      summaryStatus.textContent = `Capture #${captureVersion} · ${s.captureCycles} cycles`;
      refreshBtn.hidden = false;
      downloadLink.hidden = false;
      downloadLink.href = `/waveform.fst?capture=${captureVersion}`;
      if (!panel.open) panel.open = true;
      loadWaveform();
    } catch (err) {
      status.textContent = `Capture failed: ${err.message}`;
      summaryStatus.textContent = "Capture failed";
    } finally {
      captureBtn.disabled = false;
    }
  });

  refreshBtn.addEventListener("click", loadWaveform);
  presetSelect.addEventListener("change", loadWaveform);
})();
