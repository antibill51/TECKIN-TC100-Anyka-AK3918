  // --- Camera controls panel and Settings feature switches ---
  // Camera controls (camcontrols.cgi panel/set/mode): the day/night mode and
  // the IR, black & white and LED switches, shown with their real state —
  // under the live picture (#cam_panel; Settings → Day/night only links to it,
  // R20-D1; a [data-cam-panel] still works). Polled every 30 s while one is on screen and the page
  // is visible (auto mode switches the IR by itself).
  var camPanelTimer = null;
  var camPanelBusy = false;
  var camPanelController = null;
  function camPanels() {
    return Array.prototype.slice.call(document.querySelectorAll("#cam_panel, [data-cam-panel]"));
  }
  function renderCamPanel(st) {
    if (!st || !st.ok) return;
    camPanels().forEach(function (panel) {
      Array.prototype.slice.call(panel.querySelectorAll("[data-cam-mode]")).forEach(function (b) {
        var on = b.getAttribute("data-cam-mode") === st.mode;
        b.classList.toggle("is-selected", on);
        b.setAttribute("aria-pressed", on ? "true" : "false");
      });
      Array.prototype.slice.call(panel.querySelectorAll("[data-cam-control]")).forEach(function (b) {
        var on = st[b.getAttribute("data-cam-control")] === 1;
        b.classList.toggle("is-on", on);
        b.setAttribute("aria-pressed", on ? "true" : "false");
      });
      var status = panel.querySelector(".cam-status");
      if (status) status.textContent = st.mode === "custom" ? "Manual settings" : "";
      panel.classList.remove("is-unavailable");
    });
  }
  function camPanelFailed() {
    camPanels().forEach(function (panel) {
      panel.classList.add("is-unavailable");
      var status = panel.querySelector(".cam-status");
      if (status) status.textContent = "Camera controls unavailable";
    });
  }
  function refreshCamPanel() {
    // A panel inside the hidden Live view is not worth a request every 30 s.
    var shown = camPanels().filter(function (p) { return p.offsetParent !== null; });
    if (!shown.length || camPanelBusy) return Promise.resolve();
    if (camPanelController) camPanelController.abort();
    var controller = new AbortController();
    camPanelController = controller;
    return fetch("cgi-bin/camcontrols.cgi?cmd=panel", { cache: "no-store", signal: controller.signal })
      .then(function (r) { if (!r.ok) throw new Error("HTTP " + r.status); return r.json(); })
      .then(renderCamPanel)
      .catch(function (err) {
        if (err && err.name === "AbortError") return;
        camPanelFailed();
      })
      .finally(function () {
        if (camPanelController === controller) camPanelController = null;
      });
  }
  function camPanelCommand(body) {
    if (camPanelBusy) return;
    camPanelBusy = true;
    camPanels().forEach(function (p) { p.classList.add("is-busy"); });
    csrfFetch("cgi-bin/camcontrols.cgi", {
      method: "POST",
      headers: { "Content-Type": "application/x-www-form-urlencoded" },
      body: body
    })
      .then(function (r) { return r.json(); })
      .then(function (st) {
        if (!st || !st.ok) throw new Error((st && st.error) || "failed");
        renderCamPanel(st);
        if (byId("liveview")) refreshLiveImage();
      })
      .catch(function () { showResult("Camera control failed", "is-danger"); })
      .finally(function () {
        camPanelBusy = false;
        camPanels().forEach(function (p) { p.classList.remove("is-busy"); });
      });
  }
  function initCamPanel() {
    var panels = camPanels().filter(function (p) { return !p.dataset.camBound; });
    if (!panels.length) return;
    panels.forEach(function (panel) {
      panel.dataset.camBound = "1";
      panel.addEventListener("click", function (event) {
        var mode = event.target.closest("[data-cam-mode]");
        var ctl = event.target.closest("[data-cam-control]");
        if (mode) {
          camPanelCommand("cmd=mode&value=" + encodeURIComponent(mode.getAttribute("data-cam-mode")));
        } else if (ctl) {
          var on = ctl.getAttribute("aria-pressed") === "true" ? 0 : 1;
          camPanelCommand("cmd=set&control=" + encodeURIComponent(ctl.getAttribute("data-cam-control")) + "&on=" + on);
        }
      });
    });
    refreshCamPanel();
    if (camPanelTimer) return;
    camPanelTimer = setInterval(function () {
      if (!camPanels().length) { clearInterval(camPanelTimer); camPanelTimer = null; return; }
      if (document.visibilityState === "visible") refreshCamPanel();
    }, 30000);
  }

  // --- Settings -> Day/night: the automatic switching settings and a live reading (state.cgi?cmd=daynight) so that
  // the exposure index thresholds can be set from what the camera sees. Refreshed every 5 s while the tab is shown.
  var dayNightTimer = null;
  var dayNightController = null;
  function dayNightShow(d, fill) {
    var set = function (id, v) { var el = byId(id); if (el) el.textContent = v; };
    var num = function (v) { return v === null || v === undefined ? "–" : String(v); };
    set("dn_live_mode", d.night ? "Night" : "Day");
    set("dn_live_luma", num(d.luma));
    set("dn_live_idx", d.ae_available ? num(d.index) : "–");
    set("dn_live_dark", d.ae_available ? (d.dark_flag ? "1" : "0") : "–");
    set("dn_live_raw", d.ae_available ? [d.exp_time, d.a_gain, d.d_gain, d.isp_d_gain].join(" / ") : "–");
    set("dn_live_lum", d.ae_available ? num(d.vendor_lum) : "–");
    if (!fill) return;
    var put = function (id, v) { var el = byId(id); if (el && v !== undefined && v !== null) el.value = String(v); };
    put("dn_source", d.source);
    dayNightMethodFields();
    put("daynightlum", d.luma_night); put("nightdaylum", d.luma_day);
    put("ae_night_above", d.ae_night_above); put("ae_day_below", d.ae_day_below);
    put("dn_night_hold", d.night_hold); put("dn_day_hold", d.day_hold);
    put("dn_vendor_night", d.vendor_night); put("dn_vendor_day", d.vendor_day);
    put("dn_min_switch", d.min_switch); put("dn_awb_day_cnt", d.awb_day_cnt);
    if (d.ir_max_on !== undefined && d.ir_max_on !== null) put("dn_ir_max_h", Math.round(d.ir_max_on / 3600));
    put("dn_ir_led_mode", d.ir_led_mode || "auto");
    var chk = function (id, v) { var el = byId(id); if (el) el.checked = v === 1; };
    chk("dn_nightstyle", d.night_style); chk("dn_night720", d.night_720p); chk("dn_lowlight", d.lowlight_fps);
    put("dn_lowlight_fps", d.lowlight_fps_value);
  }
  // R20-U8: only the thresholds of the selected light measurement are shown; the others stay in the form (hidden, still
  // submitted with their saved values). luma: luminance, ae: exposure index, isp (dark flag): hold times only,
  // vendor: the stock method's two values. The hold times belong to every method.
  function dayNightMethodFields() {
    var sel = byId("dn_source");
    var form = byId("formDayNight");
    if (!sel || !form) return;
    Array.prototype.slice.call(form.querySelectorAll("[data-dn-method]")).forEach(function (el) {
      el.classList.toggle("is-hidden", el.getAttribute("data-dn-method") !== sel.value);
    });
  }
  function initDayNight() {
    var form = byId("formDayNight");
    if (!form) return;
    var srcSel = byId("dn_source");
    if (srcSel && !srcSel.dataset.dnBound) { srcSel.dataset.dnBound = "1"; srcSel.addEventListener("change", dayNightMethodFields); }
    dayNightMethodFields();
    var load = function (fill) {
      if (dayNightController) dayNightController.abort();
      var controller = new AbortController();
      dayNightController = controller;
      fetch("cgi-bin/state.cgi?cmd=daynight&format=json&_=" + Date.now(), { cache: "no-store", signal: controller.signal })
        .then(function (r) { if (!r.ok) throw new Error("daynight"); return r.json(); })
        .then(function (d) {
          dayNightShow(d, fill);
          var sb = form.querySelector('button[type="submit"]');
          if (sb) sb.disabled = false;
        })
        .catch(function (err) { if (err && err.name === "AbortError") return; /* the reading stays as it was */ })
        .finally(function () { if (dayNightController === controller) dayNightController = null; });
    };
    load(true);
    if (dayNightTimer) return;
    dayNightTimer = setInterval(function () {
      var f = byId("formDayNight");
      if (!f || !f.isConnected) {
        if (dayNightController) { dayNightController.abort(); dayNightController = null; }
        clearInterval(dayNightTimer);
        dayNightTimer = null;
        return;
      }
      if (document.visibilityState === "visible" && f.offsetParent !== null) load(false);
    }, 5000);
  }

  function initAwb() {
    var form = byId("formAwb");
    if (!form) return;
    var mwbEn = byId("awb_mwb_en");
    var mwbR = byId("awb_mwb_r");
    var mwbG = byId("awb_mwb_g");
    var mwbB = byId("awb_mwb_b");
    var mwbRVal = byId("awb_mwb_r_val");
    var mwbGVal = byId("awb_mwb_g_val");
    var mwbBVal = byId("awb_mwb_b_val");
    var curRgb = { r: 256, g: 256, b: 256 };
    var mwbTimer = null;

    var syncLabels = function () {
      if (mwbR && mwbRVal) mwbRVal.textContent = mwbR.value;
      if (mwbG && mwbGVal) mwbGVal.textContent = mwbG.value;
      if (mwbB && mwbBVal) mwbBVal.textContent = mwbB.value;
    };

    var applyMwb = function (en) {
      var r = mwbR ? parseInt(mwbR.value, 10) || 256 : 256;
      var g = mwbG ? parseInt(mwbG.value, 10) || 256 : 256;
      var b = mwbB ? parseInt(mwbB.value, 10) || 256 : 256;
      var body = "en=" + (en ? "1" : "0") + "&r=" + r + "&g=" + g + "&b=" + b;
      csrfFetch("cgi-bin/action.cgi?cmd=set_awb_mwb&format=json", {
        method: "POST",
        headers: { "Content-Type": "application/x-www-form-urlencoded", "Accept": "application/json" },
        body: body
      }).catch(function () {});
    };

    var scheduleMwb = function () {
      syncLabels();
      if (!mwbEn || !mwbEn.checked) return;
      if (mwbTimer) clearTimeout(mwbTimer);
      mwbTimer = setTimeout(function () { applyMwb(true); }, 150);
    };

    var load = function (fill, done) {
      fetch("cgi-bin/state.cgi?cmd=awb_info&format=json&_=" + Date.now(), { cache: "no-store" })
        .then(function (r) { if (!r.ok) throw new Error("awb_info"); return r.json(); })
        .then(function (d) {
          var g = byId("awb_live_gains");
          if (g) g.textContent = (d.rex !== null && d.bex !== null) ? (d.rex + " / " + d.bex) : "–";
          var cr = byId("awb_cur_rgb");
          if (d.cur_r && d.cur_g && d.cur_b) {
            curRgb = { r: d.cur_r, g: d.cur_g, b: d.cur_b };
            if (cr) cr.textContent = d.cur_r + " / " + d.cur_g + " / " + d.cur_b;
          } else if (cr) {
            cr.textContent = "–";
          }
          if (fill) {
            if (mwbEn) mwbEn.checked = !!d.mwb_on;
            if (mwbR && d.mwb_r) mwbR.value = String(d.mwb_r);
            if (mwbG && d.mwb_g) mwbG.value = String(d.mwb_g);
            if (mwbB && d.mwb_b) mwbB.value = String(d.mwb_b);
            syncLabels();
            var put = function (id, v) { var el = byId(id); if (el && v !== undefined && v !== null) el.value = String(v); };
            put("awb_mode", d.mode || "manual");
            put("isp_awb_stable", d.isp_awb_stable);
            put("awb_max", d.awb_max);
            var sb = form.querySelector('button[type="submit"]');
            if (sb) sb.disabled = false;
          }
          if (done) done();
        })
        .catch(function () { if (done) done(); });
    };
    load(true);
    var refBtn = byId("awb_refresh");
    if (refBtn && !refBtn.dataset.awbBound) {
      refBtn.dataset.awbBound = "1";
      refBtn.addEventListener("click", function () { load(false); });
    }
    if (mwbEn && !mwbEn.dataset.awbBound) {
      mwbEn.dataset.awbBound = "1";
      mwbEn.addEventListener("change", function () { applyMwb(mwbEn.checked); });
    }
    if (mwbR && !mwbR.dataset.awbBound) {
      mwbR.dataset.awbBound = "1";
      mwbR.addEventListener("input", scheduleMwb);
    }
    if (mwbG && !mwbG.dataset.awbBound) {
      mwbG.dataset.awbBound = "1";
      mwbG.addEventListener("input", scheduleMwb);
    }
    if (mwbB && !mwbB.dataset.awbBound) {
      mwbB.dataset.awbBound = "1";
      mwbB.addEventListener("input", scheduleMwb);
    }
    var grabBtn = byId("awb_mwb_grab");
    if (grabBtn && !grabBtn.dataset.awbBound) {
      grabBtn.dataset.awbBound = "1";
      grabBtn.addEventListener("click", function () {
        grabBtn.disabled = true;
        load(false, function () {
          var clampMwb = function (v) { return String(Math.min(1536, Math.max(64, Math.round(v || 256)))); };
          if (mwbR) mwbR.value = clampMwb(curRgb.r);
          if (mwbG) mwbG.value = clampMwb(curRgb.g);
          if (mwbB) mwbB.value = clampMwb(curRgb.b);
          syncLabels();
          if (mwbEn) { mwbEn.checked = true; applyMwb(true); }
          grabBtn.disabled = false;
        });
      });
    }
    var lockBtn = byId("awb_lock_btn");
    if (lockBtn && !lockBtn.dataset.awbBound) {
      lockBtn.dataset.awbBound = "1";
      lockBtn.addEventListener("click", function () {
        var el = byId("isp_awb_stable");
        if (el) { el.value = "1000"; el.dispatchEvent(new Event("change", { bubbles: true })); }
      });
    }
  }

  // On/off switches for features in Settings (.svc-toggle data-service=X):
  // on = started now and at every boot, off = stopped and not started at boot
  // (scripts.cgi start/stop + enable/disable). The state shown is the
  // service's real one.
  function initServiceToggles(root) {
    var toggles = Array.prototype.slice.call((root || document).querySelectorAll("input.svc-toggle[data-service]"));
    if (!toggles.length) return;
    function show(input, info) {
      var note = input.parentNode.querySelector(".svc-toggle-state");
      input.checked = !!(info && (info.running || info.autostart_enabled));
      input.disabled = false;
      if (note) {
        var txt = !info ? "" : info.running ? (info.autostart_enabled ? "" : "(running, not started at boot)")
                  : (info.autostart_enabled ? "(not running)" : "");
        note.textContent = txt;
      }
    }
    fetch("cgi-bin/scripts.cgi?cmd=allstates", { cache: "no-store" })
      .then(function (r) { return r.json(); })
      .then(function (json) {
        var by = {};
        (json.services || []).forEach(function (svc) { by[svc.script] = svc; });
        toggles.forEach(function (input) { show(input, by[input.getAttribute("data-service")]); });
      })
      .catch(function () { toggles.forEach(function (input) { input.disabled = false; }); });
    toggles.forEach(function (input) {
      if (input.dataset.bound) return;
      input.dataset.bound = "1";
      input.addEventListener("change", function () {
        var name = input.getAttribute("data-service");
        var on = input.checked;
        input.disabled = true;
        var q = function (cmd) {
          return csrfFetch("cgi-bin/scripts.cgi?cmd=" + cmd + "&script=" + encodeURIComponent(name), { method: "POST" });
        };
        (on ? q("enable").then(function () { return q("start"); }) : q("stop").then(function () { return q("disable"); }))
          .then(function () { return fetch("cgi-bin/scripts.cgi?cmd=state&script=" + encodeURIComponent(name), { cache: "no-store" }); })
          .then(function (r) { return r.json(); })
          .then(function (info) { show(input, info); showResult(on ? "Switched on" : "Switched off", "is-success"); })
          .catch(function () { input.checked = !on; input.disabled = false; showResult("Could not switch the service", "is-danger"); });
      });
    });
  }

