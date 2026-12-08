// core/ui/app.js - installer UI behavior (setup, live progress, results).
// Talks to the local CGI endpoints; no external dependencies.
// Screens are shown/hidden by id: screen-setup, screen-progress, screen-done, screen-error.

(function () {
  "use strict";

  // getToken — read the one-time server token from the URL.
  // Args: none
  // Returns: string token ("" when absent)
  function getToken() {
    const p = new URLSearchParams(window.location.search);
    return p.get("token") || "";
  }

  const TOKEN = getToken();

  // state — UI state shared by all handlers.
  // Fields: config, version, cjk, mode, dismissedAwaiting, pollTimer, finished
  const state = {
    config: null,
    version: null,
    cjk: "none",
    mode: "install",
    dismissedAwaiting: false,
    lastPhase: "",
    pollTimer: null,
    finished: false,
  };

  const SCREENS = ["setup", "progress", "done", "error"];

  // qs — querySelector shorthand.
  // Args: selector string
  // Returns: Element|null
  function qs(sel) { return document.querySelector(sel); }

  // escapeHtml — escape text for safe insertion into HTML.
  // Args: any
  // Returns: escaped string
  function escapeHtml(s) {
    // Entities are assembled at runtime so this file never contains raw markup.
    const entities = {
      "&": "&" + "amp;",
      "<": "&" + "lt;",
      ">": "&" + "gt;",
      '"': "&" + "quot;",
      "'": "&" + "#39;"
    };
    return String(s == null ? "" : s).replace(/[&<>"']/g, function (c) {
      return entities[c];
    });
  }

  // apiUrl — build a CGI URL with the token and extra params.
  // Args: path string, params object|null
  // Returns: string URL
  function apiUrl(path, params) {
    const u = new URL(path, window.location.origin);
    u.searchParams.set("token", TOKEN);
    if (params) {
      Object.keys(params).forEach(function (k) {
        if (params[k] !== "" && params[k] != null) u.searchParams.set(k, params[k]);
      });
    }
    return u.toString();
  }

  // apiGet — fetch JSON from a CGI endpoint.
  // Args: path string, params object|null
  // Returns: Promise<object>
  async function apiGet(path, params) {
    const r = await fetch(apiUrl(path, params), { cache: "no-store" });
    if (!r.ok) {
      let message = "Request failed: " + r.status;
      try {
        const data = await r.json();
        if (data && data.error) message = data.error;
      } catch (_e) { /* not JSON */ }
      throw new Error(message);
    }
    return r.json();
  }

  // showScreen — display one screen and hide the rest.
  // Args: name = setup|progress|done|error
  // Returns: void
  function showScreen(name) {
    SCREENS.forEach(function (screen) {
      const el = qs("#screen-" + screen);
      if (el) el.hidden = screen !== name;
    });
    try { window.scrollTo({ top: 0, behavior: "smooth" }); } catch (_e) { window.scrollTo(0, 0); }
  }

  // localeGuess — guess a sensible CJK option from the browser language.
  // Args: none
  // Returns: "wqy" (Fast) | "sourcehan" (Full) | "none"
  function localeGuess() {
    const language = (navigator.language || "en").toLowerCase();
    if (language.indexOf("zh") === 0) return "wqy";
    if (language.indexOf("ja") === 0 || language.indexOf("ko") === 0) return "sourcehan";
    return "none";
  }

  // renderVersions — render the version radio cards.
  // Args: versions array from /cgi-bin/config
  // Returns: void
  function renderVersions(versions) {
    const list = qs("#version-list");
    if (!list) return;
    list.innerHTML = "";
    (versions || []).forEach(function (version) {
      const label = document.createElement("label");
      label.className = "option";
      label.innerHTML =
        '<input type="radio" name="version" value="' + escapeHtml(version.id) + '">' +
        '<span class="dot" aria-hidden="true"></span>' +
        '<span class="option-body"><strong>' + escapeHtml(version.label) + "</strong>" +
        "<small>" + escapeHtml(version.note || "") + "</small></span>";
      const input = label.querySelector("input");
      input.checked = version.id === state.version;
      input.addEventListener("change", function () { state.version = version.id; });
      list.appendChild(label);
    });
  }

  // updateCjkNote — show the note belonging to the selected CJK option.
  // Args: none
  // Returns: void
  function updateCjkNote() {
    const opts = (state.config && state.config.cjk) || [];
    const found = opts.find(function (o) { return o.id === state.cjk; });
    const note = qs("#cjk-note");
    if (note) note.textContent = found ? (found.note || "") : "";
  }

  // renderCjk — render the four-state CJK segmented control.
  // Args: options array from /cgi-bin/config
  // Returns: void
  function renderCjk(options) {
    const list = qs("#cjk-list");
    if (!list) return;
    list.innerHTML = "";
    (options || []).forEach(function (option) {
      const label = document.createElement("label");
      label.className = "segment";
      label.innerHTML =
        '<input type="radio" name="cjk" value="' + escapeHtml(option.id) + '"> ' +
        escapeHtml(option.label);
      const input = label.querySelector("input");
      input.checked = option.id === state.cjk;
      input.addEventListener("change", function () {
        state.cjk = option.id;
        updateCjkNote();
      });
      list.appendChild(label);
    });
    updateCjkNote();
  }

  // applyMode — reflect the chosen banner mode on the form and start button.
  // Args: none
  // Reads: state.mode
  // Returns: void
  function applyMode() {
    const needsVersion = state.mode === "install";
    const versionCard = qs("#version-card");
    const cjkCard = qs("#cjk-card");
    if (versionCard) versionCard.hidden = !needsVersion;
    if (cjkCard) cjkCard.hidden = !needsVersion;
    const button = qs("#start");
    if (button) {
      button.textContent = state.mode === "update" ? "Update launchers and settings"
        : state.mode === "update-wine" ? "Update the Wine runtime"
          : "Install Clip Studio Paint";
    }
    document.querySelectorAll(".banner-actions .chip").forEach(function (chip) {
      chip.classList.toggle("active", chip.dataset.mode === state.mode);
    });
  }

  // wireBanner — attach handlers for the "installation already exists" chips.
  // Args: none
  // Returns: void
  function wireBanner() {
    document.querySelectorAll(".banner-actions .chip").forEach(function (chip) {
      chip.addEventListener("click", function () {
        const banner = qs("#existing-banner");
        if (chip.dataset.mode === "cancel") {
          if (banner) banner.hidden = true;
          state.mode = "install";
          applyMode();
          return;
        }
        state.mode = chip.dataset.mode;
        if (banner) banner.hidden = false;
        applyMode();
      });
    });
  }

  // loadConfig — fetch config, seed defaults, render the setup screen.
  // Args: none
  // Returns: Promise<void>
  async function loadConfig() {
    try {
      state.config = await apiGet("/cgi-bin/config");
    } catch (_e) {
      state.config = (window.CSP_DEFAULTS && Array.isArray(window.CSP_DEFAULTS.versions))
        ? window.CSP_DEFAULTS
        : { versions: [], cjk: [], defaults: {} };
    }
    if (!state.config || !Array.isArray(state.config.versions) || state.config.versions.length === 0) {
      state.config = (window.CSP_DEFAULTS && Array.isArray(window.CSP_DEFAULTS.versions))
        ? window.CSP_DEFAULTS
        : state.config || { versions: [], cjk: [], defaults: {} };
    }

    const defaults = state.config.defaults || {};
    const ids = (state.config.versions || []).map(function (v) { return v.id; });
    // A remembered version may have dropped off the list (retired build);
    // fall back to the first listed version rather than showing none checked.
    state.version = (defaults.version && ids.indexOf(defaults.version) !== -1)
      ? defaults.version
      : (ids[0] || null);
    const cjkIds = (state.config.cjk || []).map(function (o) { return o.id; });
    state.cjk = (defaults.cjk && cjkIds.indexOf(defaults.cjk) !== -1 && defaults.cjk !== "none")
      ? defaults.cjk
      : localeGuess();

    renderVersions(state.config.versions || []);
    renderCjk(state.config.cjk || []);

    if (state.config.existing) {
      const banner = qs("#existing-banner");
      const text = qs("#existing-text");
      if (banner) banner.hidden = false;
      if (text) {
        text.textContent = state.config.installedVersion
          ? "Version " + state.config.installedVersion + " is already installed. What would you like to do?"
          : "An earlier installation was found. What would you like to do?";
      }
    }

    // Without a system Wine the bundled runtime is the only working choice.
    const systemRow = qs("#system-wine");
    if (systemRow && !state.config.systemWine) {
      const wrapper = systemRow.closest(".check");
      if (wrapper) wrapper.hidden = true;
    }

    applyMode();
    const start = qs("#start");
    if (start) start.disabled = false;
  }

  // startInstall — ask the backend to begin (or update) the installation.
  // Args: none
  // Returns: Promise<void>
  async function startInstall() {
    const button = qs("#start");
    const customEl = qs("#custom-installer");
    const custom = customEl ? customEl.value.trim() : "";
    const params = {
      mode: state.mode,
      version: state.version || "",
      cjk: state.cjk || "none",
      systemWine: qs("#system-wine") && qs("#system-wine").checked ? 1 : 0,
    };
    if (custom && state.mode === "install") params.custom = custom;

    if (button) button.disabled = true;
    setAwaiting(false, "");
    const logPane = qs("#log-pane");
    if (logPane) logPane.textContent = "";
    const fill = qs("#bar-fill");
    if (fill) fill.style.width = "0%";
    const pctLabel = qs("#percent-label");
    if (pctLabel) pctLabel.textContent = "0%";
    const stepLabel = qs("#step-label");
    if (stepLabel) stepLabel.textContent = "Starting";
    const phase = qs("#phase");
    if (phase) phase.textContent = "Getting ready…";

    showScreen("progress");
    try {
      await apiGet("/cgi-bin/start", params);
      startPolling();
    } catch (e) {
      showError("Failed to start: " + e.message);
    } finally {
      if (button) button.disabled = false;
    }
  }

  // setAwaiting — show/hide the "installer needs you" panel.
  // Args: visible boolean, message string
  // Returns: void
  function setAwaiting(visible, message) {
    const panel = qs("#awaiting");
    if (panel) panel.hidden = !visible;
    const text = qs("#awaiting-text");
    if (text && visible && message) text.textContent = message;
  }

  // updateProgress — apply one /cgi-bin/status payload to the progress screen.
  // Args: status object
  // Returns: void
  function updateProgress(status) {
    const pct = Math.max(0, Math.min(100, Number(status.percent || 0)));
    const fill = qs("#bar-fill");
    if (fill) fill.style.width = pct + "%";
    const bar = qs("#bar");
    if (bar) bar.setAttribute("aria-valuenow", String(pct));
    const pctLabel = qs("#percent-label");
    if (pctLabel) pctLabel.textContent = pct + "%";
    const stepLabel = qs("#step-label");
    if (stepLabel) {
      stepLabel.textContent = status.total ? "Step " + status.step + " of " + status.total : "Starting";
    }
    // `phase` is a machine token ("step", "ok", "info"); the human-readable
    // text lives in `message`, so prefer it for the line under the bar.
    const phase = qs("#phase");
    if (phase) phase.textContent = status.message || status.phase || "";

    // The interactive CSP window is a phase, not a state: show the hint panel
    // while it runs, and stop nagging once the user dismisses it.
    const interactive = status.state === "awaiting_user" || status.phase === "install";
    if (!interactive) {
      state.dismissedAwaiting = false;
      state.lastPhase = status.phase || "";
      setAwaiting(false, "");
    } else if (!state.dismissedAwaiting) {
      setAwaiting(true, status.message || "Finish the installer window, then click Continue.");
    }
  }

  // refreshLog — poll the log tail into the progress pane.
  // Args: none
  // Returns: Promise<void>
  async function refreshLog() {
    try {
      const data = await apiGet("/cgi-bin/log", { tail: "200" });
      const pane = qs("#log-pane");
      if (!pane) return;
      const atBottom = pane.scrollTop + pane.clientHeight >= pane.scrollHeight - 24;
      pane.textContent = data.log || "";
      if (atBottom) pane.scrollTop = pane.scrollHeight;
    } catch (_e) {
      // Log polling is best-effort; never break the progress loop.
    }
  }

  // pollStatus — fetch status and log once, then route terminal states.
  // Args: none
  // Returns: Promise<void>
  async function pollStatus() {
    let status;
    try {
      status = await apiGet("/cgi-bin/status");
    } catch (_e) {
      return; // server may be restarting
    }
    updateProgress(status);
    await refreshLog();
    if (state.finished) return;
    if (status.state === "done") {
      state.finished = true;
      stopPolling();
      await showDone(status);
    } else if (status.state === "error") {
      state.finished = true;
      stopPolling();
      showError(status.message || status.error || "The installation failed. Open the log for details.");
    } else if (status.state === "cancelled") {
      state.finished = true;
      stopPolling();
      showCancelled();
    }
  }

  // startPolling — begin the 600ms status loop.
  // Args: none
  // Returns: void
  function startPolling() {
    stopPolling();
    state.finished = false;
    pollStatus();
    state.pollTimer = window.setInterval(pollStatus, 600);
  }

  // stopPolling — stop the status loop.
  // Args: none
  // Returns: void
  function stopPolling() {
    if (state.pollTimer) {
      window.clearInterval(state.pollTimer);
      state.pollTimer = null;
    }
  }

  // addResultRow — append one dt/dd pair to the result list.
  // Args: term string, value string
  // Returns: void
  function addResultRow(term, value) {
    if (!value || value === "unknown") return;
    const list = qs("#result-list");
    if (!list) return;
    const dt = document.createElement("dt");
    dt.textContent = term;
    const dd = document.createElement("dd");
    dd.textContent = value;
    list.append(dt, dd);
  }

  // showDone — fill and display the completion screen.
  // Args: status object from /cgi-bin/status
  // Returns: Promise<void>
  async function showDone(status) {
    let result = {};
    try {
      result = await apiGet("/cgi-bin/result");
    } catch (_e) { /* fall back to the status message */ }
    const summary = qs("#done-summary");
    if (summary) summary.textContent = result.summary || (status && status.message) || "Everything finished.";
    const list = qs("#result-list");
    if (list) list.innerHTML = "";
    addResultRow("Version", result.version);
    addResultRow("Wine", result.wine);
    addResultRow("CJK fonts", result.cjk);
    addResultRow("Install folder", result.appHome);
    showScreen("done");
  }

  // showError — display the error screen with a message.
  // Args: message string
  // Returns: void
  function showError(message) {
    const title = qs("#error-title");
    if (title) title.textContent = "Something went wrong";
    const text = qs("#error-text");
    if (text) text.textContent = message;
    showScreen("error");
  }

  // showCancelled — display the error screen for a user-cancelled run.
  // Args: none
  // Returns: void
  function showCancelled() {
    const title = qs("#error-title");
    if (title) title.textContent = "Installation cancelled";
    const text = qs("#error-text");
    if (text) text.textContent = "Nothing else was changed. An unfinished Wine prefix was removed if this run created it.";
    showScreen("error");
  }

  // fetchFullLog — download the whole installation log as text.
  // Args: none
  // Returns: Promise<string>
  async function fetchFullLog() {
    const r = await fetch(apiUrl("/cgi-bin/log", { tail: "100000" }));
    if (!r.ok) return "";
    const data = await r.json();
    return data.log || "";
  }

  // copyText — copy text with the clipboard API and a textarea fallback.
  // Args: text string
  // Returns: Promise<boolean>
  async function copyText(text) {
    try {
      await navigator.clipboard.writeText(text);
      return true;
    } catch (_e) { /* fall through */ }
    const area = document.createElement("textarea");
    area.value = text;
    document.body.appendChild(area);
    area.select();
    let ok = false;
    try { ok = document.execCommand("copy"); } catch (_e) { ok = false; }
    area.remove();
    return ok;
  }

  // openLog — show the full log in the dialog.
  // Args: none
  // Returns: Promise<void>
  async function openLog() {
    const dialog = qs("#log-dialog");
    const body = qs("#log-full");
    if (body) body.textContent = await fetchFullLog();
    if (dialog && dialog.showModal) dialog.showModal();
  }

  // wireEvents — attach every UI event handler.
  // Args: none
  // Returns: void
  function wireEvents() {
    const startBtn = qs("#start");
    if (startBtn) startBtn.addEventListener("click", startInstall);

    const cancelBtn = qs("#cancel");
    if (cancelBtn) {
      cancelBtn.addEventListener("click", async function () {
        cancelBtn.disabled = true;
        cancelBtn.textContent = "Cancelling…";
        try {
          await apiGet("/cgi-bin/cancel");
        } catch (_e) {
          cancelBtn.disabled = false;
          cancelBtn.textContent = "Cancel installation";
        }
      });
    }

    const continueBtn = qs("#continue");
    if (continueBtn) {
      continueBtn.addEventListener("click", function () {
        state.dismissedAwaiting = true;
        setAwaiting(false, "");
        apiGet("/cgi-bin/continue").catch(function () { /* optional */ });
      });
    }

    const copyLog = qs("#copy-log");
    if (copyLog) {
      copyLog.addEventListener("click", function () {
        const pane = qs("#log-pane");
        copyText(pane ? pane.textContent : "");
      });
    }

    const viewLog = qs("#view-log");
    if (viewLog) viewLog.addEventListener("click", openLog);

    const errorLog = qs("#error-log");
    if (errorLog) errorLog.addEventListener("click", openLog);

    const errorCopy = qs("#error-copy");
    if (errorCopy) {
      errorCopy.addEventListener("click", function () {
        fetchFullLog().then(copyText);
      });
    }

    const logClose = qs("#log-close");
    if (logClose) {
      logClose.addEventListener("click", function () {
        const dialog = qs("#log-dialog");
        if (dialog && dialog.close) dialog.close();
      });
    }

    const logCopy = qs("#log-copy");
    if (logCopy) {
      logCopy.addEventListener("click", function () {
        const body = qs("#log-full");
        copyText(body ? body.textContent : "");
      });
    }

    const openFolder = qs("#open-folder");
    if (openFolder) {
      openFolder.addEventListener("click", function () {
        apiGet("/cgi-bin/open-folder").catch(function () { /* ignore */ });
      });
    }

    const logFolder = qs("#log-folder");
    if (logFolder) {
      logFolder.addEventListener("click", function () {
        apiGet("/cgi-bin/open-folder").catch(function () { /* ignore */ });
      });
    }

    const errorBack = qs("#error-back");
    if (errorBack) {
      errorBack.addEventListener("click", function () {
        state.finished = false;
        showScreen("setup");
        startPolling();
      });
    }

    const finish = qs("#finish");
    if (finish) {
      finish.addEventListener("click", async function () {
        const launch = qs("#launch-after");
        if (launch && launch.checked) {
          try { await apiGet("/cgi-bin/launch-dashboard"); } catch (_e) { /* may not exist yet */ }
        }
        try { window.close(); } catch (_e) { /* ignore */ }
      });
    }
  }

  // showFatalError — surface an initialization failure on the setup screen.
  // Args: err Error
  // Returns: void
  function showFatalError(err) {
    try { console.error(err); } catch (_e) { /* ignore */ }
    const start = qs("#start");
    if (start) start.disabled = false;
    const phase = qs("#phase");
    if (phase) phase.textContent = "UI error: " + (err && err.message ? err.message : String(err));
  }

  // init — bootstrap the interface.
  // Args: none
  // Returns: Promise<void>
  async function init() {
    wireBanner();
    wireEvents();

    // Render the generated defaults first so the screen is never empty.
    state.config = (window.CSP_DEFAULTS && Array.isArray(window.CSP_DEFAULTS.versions))
      ? window.CSP_DEFAULTS
      : { versions: [], cjk: [], defaults: {} };
    state.version = (state.config.defaults && state.config.defaults.version) ||
      (state.config.versions[0] && state.config.versions[0].id) || null;
    state.cjk = (state.config.defaults && state.config.defaults.cjk) || localeGuess();
    renderVersions(state.config.versions);
    renderCjk(state.config.cjk);

    await loadConfig();
    startPolling();
  }

  init().catch(showFatalError);
})();
