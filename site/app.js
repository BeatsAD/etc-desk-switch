(function () {
  "use strict";

  const REPO = "BeatsAD/etc-desk-switch";
  const GH = "https://github.com/" + REPO;
  const MAC_ZIP = "ETC-Desk-Switch-v1.0.0-macOS.zip";
  const THEME_KEY = "etc_site_theme";
  const MIRROR_KEY = "etc_site_mirror";
  const CUSTOM_KEY = "etc_site_custom_mirror";

  const MIRRORS = {
    ghproxy: {
      name: "gh-proxy",
      clone: function () { return "https://gh-proxy.com/" + GH + ".git"; },
      zip: function () { return "https://gh-proxy.com/" + GH + "/releases/download/v1.0.0/" + MAC_ZIP; },
    },
    ghfast: {
      name: "ghfast",
      clone: function () { return "https://ghfast.top/" + GH + ".git"; },
      zip: function () { return "https://ghfast.top/" + GH + "/releases/download/v1.0.0/" + MAC_ZIP; },
    },
    jsdelivr: {
      name: "jsDelivr",
      clone: function () { return GH + ".git"; },
      zip: function () { return GH + "/releases/download/v1.0.0/" + MAC_ZIP; },
    },
    github: {
      name: "GitHub 直连",
      clone: function () { return GH + ".git"; },
      zip: function () { return GH + "/releases/download/v1.0.0/" + MAC_ZIP; },
    },
    custom: {
      name: "自定义镜像",
      clone: function (prefix) { return prefix + GH + ".git"; },
      zip: function (prefix) { return prefix + GH + "/releases/download/v1.0.0/" + MAC_ZIP; },
    },
  };

  function safeGet(key, fallback) {
    try {
      var v = localStorage.getItem(key);
      return v !== null ? v : fallback;
    } catch (e) {
      return fallback;
    }
  }

  function safeSet(key, val) {
    try { localStorage.setItem(key, val); } catch (e) {}
  }

  var state = {
    mirror: safeGet(MIRROR_KEY, "ghproxy"),
    customPrefix: safeGet(CUSTOM_KEY, "https://gh-proxy.com/"),
    theme: safeGet(THEME_KEY, ""),
    heroTab: "visual",
    os: "mac",
    step: 1,
    stageMode: "smart",
    clicks: [],
    timer: null,
  };

  if (!MIRRORS[state.mirror]) state.mirror = "ghproxy";

  function activePrefix() {
    var raw = (state.customPrefix || "").trim();
    if (!raw) return "";
    return raw.endsWith("/") ? raw : raw + "/";
  }

  function currentMirror() {
    var m = MIRRORS[state.mirror] || MIRRORS.ghproxy;
    var p = activePrefix();
    return {
      name: m.name,
      clone: m.clone(p),
      zip: m.zip(p),
    };
  }

  var toastTimer = null;
  function showToast(msg) {
    var el = document.getElementById("toast");
    el.textContent = msg;
    el.classList.remove("hidden");
    clearTimeout(toastTimer);
    toastTimer = setTimeout(function () { el.classList.add("hidden"); }, 1700);
  }

  function copyText(text) {
    if (navigator.clipboard && navigator.clipboard.writeText) {
      navigator.clipboard.writeText(text).then(
        function () { showToast("已复制到剪贴板"); },
        function () { fallbackCopy(text); }
      );
    } else {
      fallbackCopy(text);
    }
  }

  function fallbackCopy(text) {
    var ta = document.createElement("textarea");
    ta.value = text;
    document.body.appendChild(ta);
    ta.select();
    try {
      document.execCommand("copy");
      showToast("已复制到剪贴板");
    } catch (e) {
      showToast("请手动复制");
    }
    document.body.removeChild(ta);
  }

  function escapeHtml(s) {
    return String(s)
      .replace(/&/g, "&amp;")
      .replace(/</g, "&lt;")
      .replace(/>/g, "&gt;")
      .replace(/"/g, "&quot;");
  }

  // Theme
  function effectiveTheme() {
    if (state.theme === "light" || state.theme === "dark") return state.theme;
    return window.matchMedia && window.matchMedia("(prefers-color-scheme: light)").matches ? "light" : "dark";
  }

  function applyTheme() {
    var t = effectiveTheme();
    document.documentElement.setAttribute("data-theme", t);
    var icon = document.getElementById("themeIcon");
    if (icon) {
      icon.innerHTML = t === "dark"
        ? '<circle cx="12" cy="12" r="4"></circle><path d="M12 2v2M12 20v2M4.93 4.93l1.41 1.41M17.66 17.66l1.41 1.41M2 12h2M20 12h2M6.34 17.66l-1.41 1.41M19.07 4.93l-1.41 1.41"></path>'
        : '<path d="M21 12.79A9 9 0 1 1 11.21 3 7 7 0 0 0 21 12.79z"></path>';
    }
  }

  // Lightbox
  function openLightbox(src, caption) {
    document.getElementById("lightboxImg").src = src;
    document.getElementById("lightboxImg").alt = caption || "";
    document.getElementById("lightboxCaption").textContent = caption || "";
    document.getElementById("lightbox").classList.remove("hidden");
  }

  function closeLightbox() {
    document.getElementById("lightbox").classList.add("hidden");
  }

  function bindZoomable(root) {
    (root || document).querySelectorAll(".zoomable").forEach(function (img) {
      if (img.dataset.zoomBound) return;
      img.dataset.zoomBound = "1";
      img.addEventListener("click", function () {
        openLightbox(img.getAttribute("src"), img.dataset.zoomCaption || img.alt);
      });
    });
  }

  // Renderers
  function renderHeroTab() {
    var isVisual = state.heroTab === "visual";
    document.getElementById("heroVisualPane").classList.toggle("hidden", !isVisual);
    document.getElementById("heroInteractivePane").classList.toggle("hidden", isVisual);
    document.querySelectorAll(".hero-tab").forEach(function (btn) {
      btn.classList.toggle("active", btn.dataset.heroTab === state.heroTab);
    });
  }

  function renderMirrors() {
    var m = currentMirror();
    document.getElementById("mirrorSelect").value = state.mirror;
    document.getElementById("customMirrorBar").classList.toggle("hidden", state.mirror !== "custom");
    document.getElementById("bentoCloneCmd").textContent = "git clone " + m.clone;
    var dl = document.getElementById("heroDownloadLink");
    dl.href = m.zip;
    dl.target = "_blank";
    dl.rel = "noopener noreferrer";

    document.querySelectorAll(".mirror-pill").forEach(function (btn) {
      btn.classList.toggle("active", btn.dataset.mirrorPill === state.mirror);
    });
  }

  function renderStepShowcase() {
    var m = currentMirror();
    var box = document.getElementById("stepShowcase");

    document.querySelectorAll(".os-btn").forEach(function (btn) {
      btn.classList.toggle("active", btn.dataset.os === state.os);
    });
    document.querySelectorAll(".step-tab").forEach(function (btn) {
      btn.classList.toggle("active", Number(btn.dataset.step) === state.step);
    });

    var leftHtml = "";
    var rightTitle = "";
    var rightDesc = "";
    var codeText = "";

    if (state.step === 1) {
      rightTitle = "认准关键点，先唤醒再静音。";
      rightDesc = "压紧背面中央防拆开关，1 秒内双击侧键即可触发广播；若嫌“滴”声太响，用泡棉胶封死蜂鸣器小孔即可。";
      codeText = "# 无需接线与刷机\n# 安全提醒：金属工具务必避开内置电池焊点";
      leftHtml =
        '<div>' +
          '<div class="step-img-frame">' +
            '<img src="./assets/hardware-teardown.jpg" alt="OBU6518 主板正反面实拍标注图" data-zoom-caption="主板正反面实拍标注：蜂鸣器、侧键、防拆开关与内置电池" class="zoomable" />' +
          '</div>' +
          '<p class="step-caption">实拍主板正反面标注 · 点击图片可放大查看</p>' +
        '</div>';
    } else if (state.step === 2) {
      if (state.os === "mac") {
        rightTitle = "镜像拉取，一键编译。";
        rightDesc = "已自动套用「" + m.name + "」镜像源，零第三方依赖直接构建原生菜单栏应用。";
        codeText = "git clone " + m.clone + "\ncd etc-desk-switch/app/ETCDeskSwitch\nmake build && make run";
        leftHtml =
          '<div class="step-dl-card">' +
            '<span class="bento-tag tag-primary" style="font-family:ui-monospace,monospace">macOS 13+ · v1.0.0</span>' +
            '<div class="step-dl-title">也可直接下载安装包</div>' +
            '<p class="bento-p" style="margin-top:0">包含《ETC 桌面开关》与独立只读探测工具《ETCInspector》。</p>' +
            '<a href="' + escapeHtml(m.zip) + '" target="_blank" rel="noopener noreferrer" class="btn-pill-sm" style="margin-top:4px;padding:8px 18px">通过 ' + escapeHtml(m.name) + ' 下载 ›</a>' +
          '</div>';
      } else {
        rightTitle = "Windows 参考原型。";
        rightDesc = "当前使用「" + m.name + "」镜像源拉取仓库，3 条命令即可跑起轻量监听脚本。";
        codeText = "git clone " + m.clone + "\ncd etc-desk-switch\\platforms\\windows\npip install -r requirements.txt";
        leftHtml =
          '<div class="step-dl-card">' +
            '<span class="bento-tag tag-accent" style="font-family:ui-monospace,monospace">Windows 10/11 · 参考版</span>' +
            '<div class="step-dl-title">Python 轻量实现</div>' +
            '<p class="bento-p" style="margin-top:0">底层调用 WinRT Active 扫描、LockWorkStation 锁屏与 WASAPI 静音。</p>' +
          '</div>';
      }
    } else {
      if (state.os === "mac") {
        rightTitle = "绑定设备，随手就用。";
        rightDesc = "在菜单栏设置页扫描绑定 GV_BT_WX，推荐保持 -85 dBm 门槛与 40 秒冷却防抖。";
        codeText = 'xattr -cr "ETC 桌面开关.app"\n./build/ETC\\ 桌面开关.app/Contents/MacOS/ETCDeskSwitch doctor --json';
      } else {
        rightTitle = "扫描 MAC，立刻绑定。";
        rightDesc = "先用 --scan 获取真实 BLE MAC，再绑定触发锁屏、静音与 Markdown 打卡。";
        codeText = "python etc_desk_switch_win.py --scan\npython etc_desk_switch_win.py --bind AA:BB:CC:DD:EE:FF --lock --mute";
      }
      leftHtml =
        '<div>' +
          '<div class="step-img-frame crop-top">' +
            '<img src="./assets/ui-settings-reminder.png" alt="打卡规则与漏卡提醒设置截图" data-zoom-caption="打卡规则与漏卡提醒设置" class="zoomable" />' +
          '</div>' +
          '<div class="step-param-grid">' +
            '<div class="param-box"><div class="param-val" style="color:var(--primary)">-85 dBm</div><div class="param-label">推荐 RSSI</div></div>' +
            '<div class="param-box"><div class="param-val" style="color:var(--success)">40 s</div><div class="param-label">防抖冷却</div></div>' +
          '</div>' +
        '</div>';
    }

    var shellName = state.os === "mac" ? "Terminal" : "PowerShell";
    box.innerHTML =
      '<div class="step-grid">' +
        '<div>' + leftHtml + '</div>' +
        '<div class="step-right">' +
          '<div>' +
            '<h3 class="step-right-title">' + escapeHtml(rightTitle) + '</h3>' +
            '<p class="step-right-desc" style="margin-top:8px">' + escapeHtml(rightDesc) + '</p>' +
          '</div>' +
          '<div class="code-block">' +
            '<div class="code-block-head">' +
              '<span style="font-family:ui-monospace,monospace">' + shellName + '</span>' +
              '<button id="stepCopyBtn" type="button" class="btn-copy-link">复制命令</button>' +
            '</div>' +
            '<pre><code>' + escapeHtml(codeText) + '</code></pre>' +
          '</div>' +
        '</div>' +
      '</div>';

    bindZoomable(box);
    var copyBtn = document.getElementById("stepCopyBtn");
    if (copyBtn) copyBtn.addEventListener("click", function () { copyText(codeText); });
  }

  function renderStageModes() {
    document.querySelectorAll(".stage-mode-btn").forEach(function (btn) {
      btn.classList.toggle("active", btn.dataset.stageMode === state.stageMode);
    });
  }

  function handleStageClick() {
    var pressed = document.getElementById("stageTamper").checked;
    var led = document.getElementById("stageLed");
    var pulse = document.getElementById("stagePulse");
    var beam = document.getElementById("stageBeam");
    var arrow = document.getElementById("stageArrow");
    var beamLabel = document.getElementById("stageBeamLabel");
    var rssi = document.getElementById("stageRssi");
    var title = document.getElementById("stageResultTitle");
    var sub = document.getElementById("stageResultSub");

    if (!pressed) {
      led.style.background = "var(--warning)";
      title.textContent = "未触发。";
      sub.textContent = "请先勾选「背面防拆键已压紧」";
      setTimeout(function () { led.style.background = "var(--placeholder)"; }, 600);
      return;
    }

    var now = Date.now();
    state.clicks = state.clicks.filter(function (t) { return now - t < 1200; });
    state.clicks.push(now);

    if (state.clicks.length < 2) {
      led.style.background = "var(--primary)";
      title.textContent = "再按一次。";
      sub.textContent = "单按只查电量，1.2 秒内双击才发广播";
      clearTimeout(state.timer);
      state.timer = setTimeout(function () {
        led.style.background = "var(--placeholder)";
        title.textContent = "随时待命。";
        sub.textContent = "双击左侧 ETC 按钮查看响应";
      }, 1250);
      return;
    }

    state.clicks = [];
    clearTimeout(state.timer);
    led.style.background = "var(--primary)";
    led.style.boxShadow = "0 0 10px var(--primary)";
    pulse.classList.remove("hidden");
    beam.setAttribute("stroke", "var(--success)");
    beam.classList.add("dash-flow");
    arrow.setAttribute("stroke", "var(--success)");
    beamLabel.textContent = "FEE7";
    rssi.textContent = "-68 dBm";
    rssi.style.color = "var(--success)";

    if (state.stageMode === "checkin") {
      title.textContent = "已打卡。";
      sub.textContent = "已追加到今日 Markdown 笔记";
    } else {
      title.textContent = "已锁屏 · 1 ms。";
      sub.textContent = "CoreAudio 已就绪，40s 冷却防误触";
    }

    state.timer = setTimeout(function () {
      led.style.background = "var(--placeholder)";
      led.style.boxShadow = "none";
      pulse.classList.add("hidden");
      beam.setAttribute("stroke", "var(--border)");
      beam.classList.remove("dash-flow");
      arrow.setAttribute("stroke", "var(--border)");
      beamLabel.textContent = "BLE";
      rssi.textContent = "监听中";
      rssi.style.color = "";
      title.textContent = "随时待命。";
      sub.textContent = "双击左侧 ETC 按钮查看响应";
    }, 2800);
  }

  // Bind events
  document.getElementById("themeToggle").addEventListener("click", function () {
    state.theme = effectiveTheme() === "dark" ? "light" : "dark";
    safeSet(THEME_KEY, state.theme);
    applyTheme();
  });

  document.querySelectorAll(".hero-tab").forEach(function (btn) {
    btn.addEventListener("click", function () {
      state.heroTab = btn.dataset.heroTab;
      renderHeroTab();
    });
  });

  document.getElementById("mirrorSelect").addEventListener("change", function (e) {
    state.mirror = e.target.value;
    safeSet(MIRROR_KEY, state.mirror);
    if (state.mirror === "custom") {
      document.getElementById("customMirrorInput").value = state.customPrefix;
    }
    renderMirrors();
    renderStepShowcase();
    showToast("已切换至 " + MIRRORS[state.mirror].name);
  });

  document.getElementById("applyCustomMirrorBtn").addEventListener("click", function () {
    state.customPrefix = document.getElementById("customMirrorInput").value.trim();
    safeSet(CUSTOM_KEY, state.customPrefix);
    renderMirrors();
    renderStepShowcase();
    showToast("已应用自定义镜像前缀");
  });

  document.querySelectorAll(".mirror-pill").forEach(function (btn) {
    btn.addEventListener("click", function () {
      state.mirror = btn.dataset.mirrorPill;
      safeSet(MIRROR_KEY, state.mirror);
      renderMirrors();
      renderStepShowcase();
      showToast("已切换至 " + MIRRORS[state.mirror].name);
    });
  });

  document.getElementById("bentoCopyBtn").addEventListener("click", function () {
    copyText("git clone " + currentMirror().clone);
  });

  document.querySelectorAll(".os-btn").forEach(function (btn) {
    btn.addEventListener("click", function () {
      state.os = btn.dataset.os;
      renderStepShowcase();
    });
  });

  document.querySelectorAll(".step-tab").forEach(function (btn) {
    btn.addEventListener("click", function () {
      state.step = Number(btn.dataset.step);
      renderStepShowcase();
    });
  });

  document.querySelectorAll(".stage-mode-btn").forEach(function (btn) {
    btn.addEventListener("click", function () {
      state.stageMode = btn.dataset.stageMode;
      renderStageModes();
    });
  });

  document.getElementById("stageEtcBtn").addEventListener("click", handleStageClick);
  document.getElementById("lightboxClose").addEventListener("click", closeLightbox);
  document.getElementById("lightbox").addEventListener("click", function (e) {
    if (e.target.id === "lightbox") closeLightbox();
  });
  document.addEventListener("keydown", function (e) {
    if (e.key === "Escape") closeLightbox();
  });

  // Init
  applyTheme();
  bindZoomable(document);
  renderHeroTab();
  renderMirrors();
  renderStageModes();
  renderStepShowcase();
})();
