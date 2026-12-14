"use strict";

// Theme, login and artwork are shared with the lightweight entry pages.
const dashboard = byId("dashboard");
if (dashboard) {
  const SVG_NS = document.querySelector(".svg-defs").namespaceURI;
  const heroBanner = document.querySelector(".hero-banner");
  const sessionColumns = Array.from(document.querySelectorAll(".sessions-table th"), (cell) => cell.textContent);
  const RATE_RING_CIRCUMFERENCE = 2 * Math.PI * 18;
  const allDays = "all";
  const recentWeek = "week";
  const weekDayCount = 7;

  const number = new Intl.NumberFormat("zh-CN");
  const hourlyNumber = new Intl.NumberFormat("zh-CN", { maximumFractionDigits: 1 });
  const percentNumber = new Intl.NumberFormat("zh-CN", { maximumFractionDigits: 1 });
  const timeFmt = new Intl.DateTimeFormat("zh-CN", {
    timeZone: "Asia/Shanghai", hour: "2-digit", minute: "2-digit", second: "2-digit", hourCycle: "h23",
  });
  const dayTimeFmt = new Intl.DateTimeFormat("zh-CN", {
    timeZone: "Asia/Shanghai", month: "2-digit", day: "2-digit", hour: "2-digit", minute: "2-digit", hourCycle: "h23",
  });

  const levels = {
    info: "信息",
    success: "成功",
    error: "错误",
    warning: "警告",
    debug: "调试",
    focus: "任务",
    agent: "Agent",
    system: "系统",
  };
  const pondMode = "inland_lake";
  const modes = {
    [pondMode]: "鱼塘河钓",
    fixed: "定点钓鱼",
    coastal: "海岸巡逻",
    bazaar: "星空街市",
    bazaar_bridge: "星空街市",
    assist: "常驻辅助",
  };
  const sessionStates = {
    running: "进行中",
    completed: "已结束",
    stopped: "已停止",
    cancelled: "已取消",
    interrupted: "已中断",
    failed: "失败",
    aborted: "已中止",
  };
  const rarityWeight = { radiant: 4, gold: 3, purple: 2, blue: 1 };

  // field-guide.webp is a 12 × 12 sprite sheet, ordered by the item's game ID.
  const guideNames = [
    "时鱼汤", "钓竿", "碎钱", "缀绿钓竿", "蓝色星球仪", "三色锦鲤", "草鱼", "虹鳟", "斑腰单孔鲀", "金球鲀", "食蚊鱼", "一眉道人鱼",
    "红月雷龙", "红纹刺鳅", "玫瑰鿕", "太阳鱼", "青鱼", "青鳉", "阴影钝鲈", "白云金丝鱼", "哲罗鲑", "金鳟", "红鲑", "罗非鱼",
    "彩虹鲷", "黄金鳉", "青竹鱼", "小盾鳢", "香鱼", "水虎鱼", "红绿灯鱼", "地图鱼", "暗雷龙", "黑珍珠鱂", "帝王三间鱼", "草绳恐龙鱼",
    "蓝翼蓝珍珠", "暴君银板", "红钻吸鳅", "蛇仔鱼", "鹿斑浅黄锦鲤", "马口鱼", "彩石鳑鲏", "费氏舌鳎", "彩虹雷龙", "蓝刀鱼", "亚东鲑", "红纹鳜",
    "花鳅", "淡黑镊丽鱼", "七彩水晶旗", "电光毒药灯", "大马哈鱼", "池沼公鱼", "鳇鱼", "巨骨舌鱼", "樱鳟", "翡翠斑马鱼", "银鱼", "暗纹东方鲀",
    "鲫鱼", "鳄雀鳝", "彩虹鱥", "闪光银板", "糖果斑点鳅", "淡红墨头鱼", "薄荷炫彩灯鱼", "伯氏妊丽鱼", "雪丽旗鳉", "带纹狗鱼", "写鲤", "黑鱼",
    "银龙鱼", "多鳞沙粒魟", "白斑狗鱼", "黑斑狗鱼", "大头蚓鳗", "红衫鱼", "金翅雀鲷", "青衣鱼", "银鲳", "花尾燕魟", "蓝唐王鱼", "宅泥鱼",
    "黑带软棘鱼", "月亮鱼", "松毬鱼", "主刺盖鱼", "大黄鱼", "沙丁鱼", "花鮨", "烛光鱼", "黄身海猪鱼", "美丽月蝶鱼", "蓝带荷包鱼", "红薄荷神仙鱼",
    "鲑鱼", "小黄鱼", "青点鹦嘴鱼", "横带唇鱼", "甲尻鱼", "豹纹魟", "蓝刺尾鱼", "鳀鱼", "革鲹", "黄金蝶鱼", "红点石斑鱼", "四线拉隆鱼",
    "黄鳍金枪鱼", "虹彩鹦嘴鱼", "鞭尾魟", "箱鲀", "遮目鱼", "小丑鱼", "双带狐狸鱼", "蓝鳍金枪鱼", "香拟花鮨", "多宝鱼", "皇帝星斑", "弓纹刺盖鱼",
    "大牙斑鲆", "角鳎", "鳕鱼", "虎河鲀", "彩虹仙女龙鱼", "小鳞犬牙鱼", "海草龙鱼", "黄脚立", "赤魟", "云纹蛇鳝", "翻车鲀", "东星斑",
    "角扳机鲀", "老虎斑", "帝王鲑", "真多棘鳞鲀", "半光密光鳃鱼", "狮鲆", "豹鳎", "蓝斑条尾魟", "黑斑条尾魟", "孔雀鲆", "黑鲔", "金黄突额隆头鱼",
  ];
  const guideSlots = new Map(guideNames.map((name, index) => [name, index]));
  function gameIcon(name) {
    const canonical = report?.insights?.prices?.[name]?.name ?? name;
    const slot = guideSlots.get(canonical);
    if (slot == null) return null;
    const icon = element("span", undefined, "game-icon");
    icon.setAttribute("aria-hidden", "true");
    icon.style.backgroundPosition = `${(slot % 12) * 100 / 11}% ${Math.floor(slot / 12) * 100 / 11}%`;
    return icon;
  }

  const logList = byId("log-list");
  const logScroll = byId("log-scroll");
  const logLatest = byId("log-latest");
  const consoleDot = byId("console-dot");
  const rangeButtons = Array.from(document.querySelectorAll(".seg-btn[data-range]"));
  const fishQualityButtons = Array.from(document.querySelectorAll("#fish-quality-pills .pill-btn"));
  const legendFilterButtons = Array.from(document.querySelectorAll("#rarity-legend button.legend-item"));
  const quickLogChips = Array.from(document.querySelectorAll("#log-quick-chips .console-chip"));
  const mobileTabButtons = Array.from(document.querySelectorAll(".mobile-tab[data-view]"));

  const CATCH_LOG_PATTERN = /渔获|鱼获|钓获|上鱼|收竿|钓到|自动钓鱼(?:结束|已停止)|巡逻结算|鱼塘结算/;
  const LOG_NOISE_PATTERNS = [
    /^正在连接窗口\.\.\./,
    /^窗口连接成功:/,
    /^正在加载资源:/,
    /^资源加载成功:/,
    /^任务开始:\s*(?:停止任务|海岸巡逻自动钓鱼|辅助功能|自动做菜)$/,
    /^任务完成:\s*停止任务$/,
    /^已连接控制器/,
  ];
  const modeFilters = Array.from(document.querySelectorAll("[data-mode-filter]"));
  let pickedMode = "";
  let pickedDay = "";
  let pickedSessionId = null;
  let lastToday = "";
  let lastSelectedDay = "";
  let reportKey = "";
  let report = null;
  let liveRows = [];
  let filteredLogs = [];
  let logFingerprint = "";
  let logsTag = "";
  let paused = false;
  let compactLogs = true;
  const expandedLogKeys = new Set();
  let selectedLogLevel = "";
  let showAllSessions = false;
  let sessionsSort = "time";
  let fishQuality = "";
  let fishSort = "count";
  let quickLogFilter = "";
  let unseenLogs = 0;
  let stickToLatest = true;
  let lastConnection = null;
  let toastTimer = null;
  let timer = null;
  let pending = null;
  let alertsEnabled = loadAlertsEnabled();
  let alertBaseline = null;
  let audioCtx = null;
  let lastRenderedScopeId = null;
  let lastRenderedCatches = null;

  function loadAlertsEnabled() {
    try {
      return localStorage.getItem("xbgd_alerts") === "true";
    } catch {
      return false;
    }
  }

  function element(tag, textValue, className) {
    const node = document.createElement(tag);
    if (textValue !== undefined) node.textContent = textValue;
    if (className) node.className = className;
    return node;
  }

  function svgEl(tag, attrs = {}) {
    const node = document.createElementNS(SVG_NS, tag);
    for (const [k, v] of Object.entries(attrs)) {
      node.setAttribute(k, String(v));
    }
    return node;
  }

  function createModeIcon(mode) {
    const svg = svgEl("svg", {
      class: "mode-icon",
      viewBox: "0 0 24 24",
      fill: "none",
      stroke: "currentColor",
      "stroke-width": 2,
      "stroke-linecap": "round",
      "stroke-linejoin": "round",
      "aria-hidden": "true",
    });
    if (mode === pondMode) {
      svg.append(
        svgEl("path", { d: "M12 15c0-6 2-10 8-12 0 6-3 9-8 9M12 13C11 8 8 6 4 6c0 5 3 7 8 7" }),
        svgEl("path", { d: "M7 15c-3 0-5 1-5 2.5S6.5 21 12 21s10-1.5 10-3.5c0-1.5-2-2.5-5-2.5" }),
      );
    } else if (mode === "coastal") {
      svg.append(
        svgEl("path", { d: "M2 15c2-2 4-2 6 0s4 2 6 0 4-2 6 0 2 1 2 1" }),
        svgEl("path", { d: "M2 20c2-2 4-2 6 0s4 2 6 0 4-2 6 0" }),
        svgEl("circle", { cx: 12, cy: 7, r: 3 }),
      );
    } else if (mode === "bazaar" || mode === "bazaar_bridge") {
      svg.append(
        svgEl("path", { d: "M12 3l2.2 5.4L20 10l-5.8 1.6L12 17l-2.2-5.4L4 10l5.8-1.6Z" }),
      );
    } else if (mode === "assist") {
      svg.append(
        svgEl("path", { d: "M13 2L4 14h7l-1 8 9-12h-7l1-8Z" }),
      );
    } else {
      svg.append(
        svgEl("circle", { cx: 12, cy: 12, r: 8 }),
        svgEl("circle", { cx: 12, cy: 12, r: 3 }),
      );
    }
    return svg;
  }

  function timestamp(raw, formatter) {
    if (!raw) return "—";
    const date = new Date(raw);
    return Number.isNaN(date.valueOf()) ? "—" : formatter.format(date);
  }

  function formatCount(value) {
    return number.format(value ?? 0);
  }

  function formatPercent(part, total) {
    if (!total) return "0%";
    return `${percentNumber.format((part * 100) / total)}%`;
  }

  function isGroupedReport(day) {
    return day === allDays || day === recentWeek;
  }

  function shiftGameDay(day, offset) {
    const shifted = new Date(`${day}T00:00:00Z`);
    shifted.setUTCDate(shifted.getUTCDate() + offset);
    return shifted.toISOString().slice(0, 10);
  }

  function formatDuration(seconds) {
    if (!Number.isFinite(seconds)) return "—";
    const wholeMinutes = Math.floor(seconds / 60);
    const hours = Math.floor(wholeMinutes / 60);
    if (hours) return `${formatCount(hours)} 小时 ${wholeMinutes % 60} 分`;
    if (wholeMinutes) return `${wholeMinutes} 分 ${seconds % 60} 秒`;
    return `${seconds} 秒`;
  }

  function formatHourly(value) {
    return Number.isFinite(value) ? hourlyNumber.format(value) : "—";
  }

  function hourlyRate(row) {
    if (!row.duration_secs) return null;
    return (row.catches * 3600) / row.duration_secs;
  }

  function modeName(mode) {
    return modes[mode] ?? (mode || "—");
  }

  function pondStrategy(session) {
    if (session?.mode !== pondMode) return "";
    return [
      session.patrol_profile === "line_contour_2d" ? "白线巡塘" : "",
      { turnaround: "终点折返", stop: "终点停止" }[session.route_end_mode],
      { all: "全部鱼影", gold_priority: "金边优先", gold_only: "仅钓金边" }[session.target_quality],
    ].filter(Boolean).join(" · ");
  }

  function emptyTableRow(message, columnCount) {
    const row = element("tr");
    const cell = element("td", message, "empty");
    cell.colSpan = columnCount;
    row.append(cell);
    return row;
  }

  function text(id, message) {
    const node = byId(id);
    if (node && node.textContent !== message) node.textContent = message;
  }

  function setStatus(label, tone) {
    const status = byId("source-status");
    if (!status) return;
    if (status.textContent !== label) status.textContent = label;
    status.dataset.tone = tone;
  }

  function formatRelativeSync(syncedAt) {
    const diffSecs = Math.max(0, Math.floor((Date.now() - syncedAt) / 1000));
    if (diffSecs < 5) return "刚刚同步";
    if (diffSecs < 60) return `${diffSecs} 秒前`;
    const mins = Math.floor(diffSecs / 60);
    if (mins < 60) return `${mins} 分前`;
    const hours = Math.floor(mins / 60);
    return `${hours} 小时前`;
  }

  function updateConnectionTicker() {
    if (!lastConnection) return;
    if (!lastConnection.syncedAt) {
      setStatus("等待数据源", "idle");
      text("sync-time", "等待首次同步");
      return;
    }
    const stale = Date.now() - lastConnection.syncedAt > 35000;
    if (stale) setStatus("同步中断", "offline");
    else if (!lastConnection.appOnline) setStatus("MaaPetit 离线", "offline");
    else setStatus(lastConnection.running ? "任务运行中" : "MaaPetit 在线", "online");
    const syncNode = byId("sync-time");
    const rel = formatRelativeSync(lastConnection.syncedAt);
    if (syncNode) {
      if (syncNode.textContent !== rel) syncNode.textContent = rel;
      syncNode.title = `同步于 ${timestamp(lastConnection.syncedAt, dayTimeFmt)}`;
    }
  }

  function renderConnection(data) {
    lastConnection = { syncedAt: data.syncedAt, appOnline: data.appOnline, running: data.running };
    updateConnectionTicker();
  }

  function showToast(message) {
    const toast = byId("toast");
    if (!toast) return;
    clearTimeout(toastTimer);
    toast.textContent = message;
    toast.dataset.visible = "true";
    toastTimer = setTimeout(() => {
      toast.dataset.visible = "false";
    }, 2200);
  }

  const selectControllers = [];

  function closeAllSelects(except) {
    for (const ctrl of selectControllers) {
      if (ctrl !== except) ctrl.setOpen(false);
    }
  }

  function createSelectController({ wrapId, btnId, labelId, menuId, onSelect }) {
    const wrap = byId(wrapId);
    const btn = byId(btnId);
    const label = byId(labelId);
    const menu = byId(menuId);
    let currentOptions = [];
    let currentValue = "";

    function setOpen(next) {
      if (!wrap || !btn) return;
      if (next) closeAllSelects(controller);
      wrap.dataset.open = String(Boolean(next));
      btn.setAttribute("aria-expanded", String(Boolean(next)));
    }

    function renderMenu() {
      if (!menu) return;
      const fragment = document.createDocumentFragment();
      for (const opt of currentOptions) {
        const item = element("button", undefined, "select-option");
        item.type = "button";
        item.setAttribute("role", "option");
        const selected = opt.value === currentValue;
        item.setAttribute("aria-selected", String(selected));
        item.append(element("span", opt.label));
        if (opt.meta) {
          item.append(element("span", opt.meta, "select-option-meta"));
        } else if (selected) {
          item.append(element("span", "✓", "select-option-meta"));
        }
        item.addEventListener("click", () => {
          currentValue = opt.value;
          if (label) label.textContent = opt.triggerLabel || opt.label;
          renderMenu();
          setOpen(false);
          onSelect(opt.value);
        });
        fragment.append(item);
      }
      menu.replaceChildren(fragment);
    }

    function setValue(nextVal) {
      currentValue = nextVal;
      const hit = currentOptions.find((o) => o.value === nextVal);
      if (label && hit) label.textContent = hit.triggerLabel || hit.label;
      renderMenu();
    }

    function setOptions(options, nextValue) {
      currentOptions = options;
      currentValue = nextValue;
      const hit = currentOptions.find((o) => o.value === nextValue);
      if (label) label.textContent = hit ? (hit.triggerLabel || hit.label) : (options[0]?.label ?? "");
      if (btn) btn.disabled = false;
      renderMenu();
    }

    if (btn) {
      btn.addEventListener("click", (event) => {
        event.stopPropagation();
        if (btn.disabled) return;
        const isOpen = wrap?.dataset.open === "true";
        setOpen(!isOpen);
      });
    }

    const controller = { wrap, setOpen, setValue, setOptions, getValue: () => currentValue };
    selectControllers.push(controller);
    return controller;
  }

  const daySelect = createSelectController({
    wrapId: "day-select-wrap",
    btnId: "day-select-btn",
    labelId: "day-select-label",
    menuId: "day-select-menu",
    onSelect: (value) => selectDay(value),
  });

  const levelSelect = createSelectController({
    wrapId: "level-select-wrap",
    btnId: "level-select-btn",
    labelId: "level-select-label",
    menuId: "level-select-menu",
    onSelect: (value) => {
      selectedLogLevel = value;
      quickLogFilter = value === "" || value === "focus" || value === "success" ? value : "__custom__";
      syncQuickLogChips();
      renderLogs(true);
    },
  });

  levelSelect.setOptions([
    { value: "", label: "全部级别" },
    { value: "error", label: "错误" },
    { value: "warning", label: "警告" },
    { value: "focus", label: "任务进度" },
    { value: "success", label: "成功" },
    { value: "info", label: "信息" },
    { value: "agent", label: "Agent" },
    { value: "debug", label: "调试" },
    { value: "system", label: "系统" },
  ], "");

  document.addEventListener("click", (event) => {
    for (const ctrl of selectControllers) {
      if (ctrl.wrap && !ctrl.wrap.contains(event.target)) {
        ctrl.setOpen(false);
      }
    }
  });
  document.addEventListener("keydown", (event) => {
    if (event.key === "Escape") {
      closeAllSelects(null);
      return;
    }
    if (event.ctrlKey || event.metaKey || event.altKey) return;
    const target = event.target;
    if (
      target instanceof HTMLElement &&
      (target.tagName === "INPUT" || target.tagName === "TEXTAREA" || target.tagName === "SELECT" || target.isContentEditable)
    ) {
      return;
    }
    const key = event.key.toLowerCase();
    if (key === "r") {
      event.preventDefault();
      byId("refresh-now")?.click();
    } else if (key === "p") {
      event.preventDefault();
      byId("pause")?.click();
    } else if (key === "1") {
      event.preventDefault();
      selectDay("task");
    } else if (key === "2") {
      event.preventDefault();
      selectDay("");
    } else if (key === "3") {
      event.preventDefault();
      selectDay(recentWeek);
    } else if (key === "4") {
      event.preventDefault();
      selectDay(allDays);
    }
  });

  async function copyText(content) {
    if (navigator.clipboard && window.isSecureContext) {
      try {
        await navigator.clipboard.writeText(content);
        return true;
      } catch {
        // Fallback below if clipboard permission is blocked.
      }
    }
    const area = document.createElement("textarea");
    area.value = content;
    area.setAttribute("readonly", "");
    area.className = "visually-hidden";
    document.body.append(area);
    area.select();
    let ok = false;
    try {
      ok = document.execCommand("copy");
    } catch {
      ok = false;
    }
    area.remove();
    return ok;
  }

  function findSessionById(id) {
    if (!id || !report) return null;
    const inDaily = (report.daily?.sessions ?? []).find((item) => item.id === id);
    if (inDaily) return inDaily;
    if (report.latestSession && report.latestSession.id === id) return report.latestSession;
    return null;
  }

  function resolveActiveScope() {
    if (pickedSessionId && report) {
      const target = pickedSessionId === "latest"
        ? (report.latestSession || report.daily?.sessions?.[0])
        : findSessionById(pickedSessionId);
      if (target) {
        const modeKey = target.mode || "unknown";
        return {
          isTask: true,
          session: target,
          summary: target,
          fish: target.fish ?? [],
          modes: { [modeKey]: target },
          catchesPerHour: hourlyRate(target),
        };
      }
    }
    const daily = report?.daily;
    return {
      isTask: false,
      session: null,
      summary: daily?.summary ?? {},
      fish: daily?.fish ?? [],
      modes: daily?.modes ?? {},
      catchesPerHour: report?.catchesPerHour ?? null,
    };
  }

  function syncRangeButtons() {
    for (const btn of modeFilters) btn.setAttribute("aria-pressed", String(btn.dataset.modeFilter === pickedMode));
    const activeRange = pickedSessionId === "latest" ? "task" : (pickedSessionId ? "__session__" : pickedDay);
    for (const btn of rangeButtons) {
      btn.setAttribute("aria-pressed", String(btn.dataset.range === activeRange));
    }
    const exitBtn = byId("exit-task-view");
    if (exitBtn) {
      exitBtn.hidden = pickedSessionId === null;
      exitBtn.textContent = pickedDay === allDays
        ? "返回总数"
        : pickedDay === recentWeek
          ? "返回近 7 日"
          : (pickedDay ? "返回当日" : "返回今日");
    }
  }

  function triggerSwapReveal() {
    const reportEl = byId("report");
    if (!reportEl) return;
    reportEl.classList.remove("is-swapping");
    void reportEl.offsetWidth;
    reportEl.classList.add("is-swapping");
  }

  function selectDay(day) {
    focusedHour = null;
    calendarMonth = /^\d{4}-\d{2}-\d{2}$/.test(day) ? day.slice(0, 7) : "";
    if (day === "task") {
      pickedSessionId = "latest";
      syncRangeButtons();
      if (report) {
        triggerSwapReveal();
        renderReport(lastToday, lastSelectedDay);
      }
      return;
    }
    const wasTask = pickedSessionId !== null;
    pickedSessionId = null;
    if (pickedDay === day) {
      syncRangeButtons();
      if (wasTask && report) {
        triggerSwapReveal();
        renderReport(lastToday, lastSelectedDay);
      }
      return;
    }
    pickedDay = day;
    showAllSessions = false;
    reportKey = "";
    syncRangeButtons();
    triggerSwapReveal();
    refresh();
  }

  function selectSession(sessionId) {
    if (!sessionId || !report) return;
    const entering = pickedSessionId !== sessionId;
    pickedSessionId = entering ? sessionId : null;
    focusedHour = null;
    syncRangeButtons();
    triggerSwapReveal();
    renderReport(lastToday, lastSelectedDay);
    if (entering) {
      window.scrollTo({ top: 0, behavior: reducedMotion.matches ? "instant" : "smooth" });
      showToast("已切换为单次任务统计");
    } else {
      showToast("已返回汇总视图");
    }
  }

  function renderDays(today, current) {
    const countByDay = new Map(report.days.map((row) => [row.day, row.catches]));
    const dates = new Set(countByDay.keys());
    if (!isGroupedReport(current)) dates.add(current);
    const options = [
      { value: "", label: `今日 · ${today}`, triggerLabel: `今日 · ${today}`, meta: countByDay.has(today) ? `${formatCount(countByDay.get(today))} 尾` : "" },
      { value: recentWeek, label: "近 7 日", triggerLabel: "近 7 日" },
      { value: allDays, label: "总数（全量）", triggerLabel: "总数（全量）" },
    ];
    for (const date of [...dates].sort().reverse()) {
      if (date !== today) {
        options.push({
          value: date,
          label: date,
          triggerLabel: date,
          meta: countByDay.has(date) ? `${formatCount(countByDay.get(date))} 尾` : "",
        });
      }
    }
    daySelect.setOptions(options, pickedDay);
    syncRangeButtons();
  }

  const pageTitles = { overview: "渔获总览", analysis: "渔获分析", income: "收益中心" };
  let currentPage = "overview";
  let recentSample = null;
  let calendarMonth = "";
  let chartScale = "catches";
  let focusedHour = null;
  let heatSelection = null;
  let incomeSettings = loadIncomeSettings();

  function displayPage(page, jump = true) {
    if (!Object.hasOwn(pageTitles, page)) page = "overview";
    currentPage = page;
    dashboard.dataset.page = page;
    document.body.dataset.view = page;
    heroBanner.dataset.compact = String(page !== "overview");
    text("heading", pageTitles[page]);
    for (const name of Object.keys(pageTitles)) byId(name).hidden = name !== page;
    for (const link of document.querySelectorAll(".topbar-nav [data-page]")) {
      const selected = link.dataset.page === page;
      link.dataset.active = String(selected);
      if (selected) link.setAttribute("aria-current", "page");
      else link.removeAttribute("aria-current");
    }
    setMobileTab(page);
    if (report) renderCurrentPage(resolveActiveScope());
    if (jump && !reducedMotion.matches) {
      byId("heading").animate(
        [{ transform: "translateY(.26em)", opacity: .4 }, { transform: "translateY(0)", opacity: 1 }],
        { duration: 320, easing: "cubic-bezier(.22,1,.36,1)" },
      );
    }
    if (jump) window.scrollTo({ top: 0, behavior: "instant" });
  }

  function setMobileTab(view) {
    dashboard.dataset.mobileView = view === "live" ? "live" : "report";
    for (const button of mobileTabButtons) {
      button.setAttribute("aria-selected", String(button.dataset.view === view));
    }
  }

  function navigate(page) {
    if (location.hash !== "#" + page) history.pushState(null, "", "#" + page);
    displayPage(page);
  }

  function renderCurrentPage(scope) {
    if (currentPage === "analysis") renderAnalysis(scope);
    else if (currentPage === "income") renderIncome(scope);
    else renderCurrentTask(scope);
  }

  function figure(label, value, footnote) {
    const node = element("div", undefined, "view-figure");
    node.append(element("span", label, "detail-label"), element("strong", value));
    if (footnote) node.append(element("small", footnote));
    return node;
  }

  function currentTaskIsLive(session) {
    return session?.status === "running" && report?.latestIsCurrent !== false && lastConnection?.appOnline && lastConnection.running
      && Date.now() - lastConnection.syncedAt < 35000;
  }

  function updateCatchClock() {
    const session = report?.latestSession;
    if (!session || currentPage !== "overview") return;
    const active = currentTaskIsLive(session);
    const caught = session.lastCatch;
    const end = active ? Date.now() : Date.parse(session.endedAt);
    const since = Date.parse(caught?.time || session.startedAt);
    const gap = Math.max(0, Math.floor((end - since) / 1000));
    const state = session.status === "running" && !active ? "等待状态更新" : sessionStates[session.status];
    text("current-title", `${modeName(session.mode)} · ${state || "最近任务"}`);
    text("catch-clock-label", active ? (caught ? "距上次上鱼" : "本次已运行") : "记录更新至");
    text("catch-clock", active ? formatDuration(gap) : timestamp(session.endedAt, dayTimeFmt));
    const warning = byId("catch-countdown");
    warning.hidden = !active || !session.no_catch_stop_minutes || !Number.isFinite(gap);
    if (!warning.hidden) {
      const left = session.no_catch_stop_minutes * 60 - gap;
      warning.dataset.urgent = String(left <= 60);
      warning.textContent = left > 0 ? `距无鱼获时限约 ${formatDuration(left)}` : "已达到无鱼获时限，等待任务回报";
    }
  }

  function renderCurrentTask(scope) {
    const session = report.latestSession;
    const last = session?.lastCatch;
    const taskStats = byId("current-stats");
    const estimate = estimateIncome(scope);
    text("overview-earnings", estimate.priced ? `预计直卖 ${coins(estimate.direct)} 碎钱` : "查看收益估算");
    byId("current-detail").hidden = !session || pickedSessionId === "latest";
    byId("catch-countdown").hidden = true;
    taskStats.replaceChildren();
    text("last-fish", last?.name || (last ? "鱼名未识别" : "暂无记录"));
    const portrait = byId("current-portrait");
    const icon = gameIcon(last?.name);
    portrait.hidden = !icon;
    portrait.replaceChildren(...(icon ? [icon] : []));
    const rarity = last?.radiant ? "焕彩" : ({ gold: "金色", purple: "紫色" }[last?.rarity] || "");
    byId("last-fish").dataset.quality = last?.radiant ? "radiant" : (last?.rarity || "");
    const details = last ? [rarity, timestamp(last.time, dayTimeFmt), last.cast ? `第 ${last.cast} 竿` : ""] : [];
    byId("last-fish-meta").replaceChildren(...details.filter(Boolean).map((value) => element("span", value)));
    if (!session) {
      text("current-title", report.filterMode ? "鱼塘河钓" : "最近一次任务");
      text("current-meta", report.filterMode ? "暂无鱼塘任务，请使用新版采集端同步 MaaPetit 的鱼塘自动钓鱼账本。" : "暂无任务记录");
      text("catch-clock-label", "距上次上鱼");
      text("catch-clock", "—");
      return;
    }
    const strategy = pondStrategy(session) || { center_recheck: "落点复核微调", classic: "经典预判" }[session.cast_strategy];
    text("current-meta", [`${timestamp(session.startedAt, dayTimeFmt)} 开始`, strategy, session.stopReason].filter(Boolean).join(" · "));
    const fields = [
      ["本次上鱼", `${formatCount(session.catches)} 尾`],
      ["已记录时长", formatDuration(session.duration_secs)],
      ["补食", session.eats],
      ["掉头", session.turnarounds],
      ["绕码头", session.pier_bypasses],
    ];
    for (const [label, value] of fields) {
      if (value != null) taskStats.append(figure(label, typeof value === "number" ? `${value} 次` : value));
    }
    updateCatchClock();
  }

  function scopeHours(scope) {
    const dates = report.insights?.dates ?? {};
    const entries = scope.isTask ? [{ hours: scope.session.hours, sessions: 1, covered: scope.session.hours ? 1 : 0 }]
      : Object.entries(dates).filter(([date]) => {
        if (lastSelectedDay === recentWeek) return date >= shiftGameDay(lastToday, -6) && date <= lastToday;
        return lastSelectedDay === allDays || date === lastSelectedDay;
      }).map(([, row]) => row);
    const hours = Array.from({ length: 24 }, () => ({ catches: 0, duration_secs: 0, recorded: false }));
    let covered = 0;
    let sessions = 0;
    for (const entry of entries) {
      covered += entry.covered || 0;
      sessions += entry.sessions || 0;
      for (const [slot, pair] of Object.entries(entry.hours || {})) {
        const hour = hours[Number(slot)];
        if (!hour) continue;
        hour.recorded = true;
        hour.catches += pair[0];
        hour.duration_secs += pair[1];
      }
    }
    return { hours, covered, sessions };
  }

  function hourLabel(hour) {
    return String(hour).padStart(2, "0") + ":00";
  }

  function describeHour(hour, slot) {
    const label = `${hourLabel(hour)}–${hourLabel(hour + 1)}`;
    if (!slot.recorded) return label + " · 未记录";
    const rate = hourlyRate(slot);
    const textParts = [label, `${formatCount(slot.catches)} 尾`, formatDuration(slot.duration_secs)];
    if (rate != null) textParts.push(`${formatHourly(rate)} 尾/小时`);
    return textParts.join(" · ");
  }

  function renderHourlyChart(hours, best) {
    const plot = byId("hour-plot");
    if (!hours.some((hour) => hour.recorded)) {
      plot.replaceChildren(element("p", "这个时段没有分小时记录", "empty"));
      text("hour-detail", "");
      return;
    }
    const showRates = chartScale === "rate";
    const values = hours.map((item) => {
      if (!item.recorded) return null;
      return showRates ? hourlyRate(item) : item.catches;
    });
    const ceiling = Math.max(1, ...values.filter(Number.isFinite));
    const chart = svgEl("svg", { viewBox: "0 0 720 136", preserveAspectRatio: "none", "aria-hidden": "true" });
    const hitboxes = element("div", undefined, "hour-hitboxes");
    const marks = [];
    let previousPoint = null;
    const choose = (index) => {
      focusedHour = index;
      text("hour-detail", describeHour(index, hours[index]));
      for (const [i, { button, mark }] of marks.entries()) {
        button.setAttribute("aria-pressed", String(i === index));
        mark?.classList.toggle("hour-selected", i === index);
      }
    };
    for (const [hour, value] of values.entries()) {
      const x = hour * 30 + 15;
      const y = 127 - 115 * (value ?? 0) / ceiling;
      let mark;
      if (value != null && showRates) {
        if (previousPoint) {
          chart.prepend(svgEl("line", { x1: previousPoint.x, y1: previousPoint.y, x2: x, y2: y, stroke: "var(--hour-series)", "stroke-width": 3 }));
        }
        mark = svgEl("circle", { cx: x, cy: y, r: 5, fill: "var(--hour-series)" });
        previousPoint = { x, y };
      } else {
        previousPoint = null;
        mark = svgEl("rect", { x: x - 9, y: Math.min(124, y), width: 18, height: Math.max(3, 127 - y),
          rx: 3, fill: value == null ? "var(--border-subtle)" : "var(--hour-series)" });
      }
      chart.append(mark);
      const button = element("button");
      button.type = "button";
      button.setAttribute("aria-label", describeHour(hour, hours[hour]));
      button.addEventListener("click", () => choose(hour));
      button.addEventListener("focus", () => choose(hour));
      button.addEventListener("pointerenter", () => choose(hour));
      marks.push({ button, mark: value == null ? null : mark });
      hitboxes.append(button);
    }
    plot.replaceChildren(chart, hitboxes);
    choose(focusedHour ?? best ?? hours.findIndex((entry) => entry.recorded));
  }

  function renderRecent() {
    if (currentPage !== "analysis" || !report) return;
    const node = byId("recent-figure");
    if (!node) return;
    if (report.filterMode === pondMode) {
      const scope = resolveActiveScope();
      const { casts, catches } = scope.summary;
      const key = `pond|${casts}|${catches}`;
      if (node.dataset.signature !== key) {
        node.dataset.signature = key;
        node.replaceChildren(figure("鱼塘上鱼率", casts ? formatPercent(catches, casts) : "—",
          `上鱼 ${formatCount(catches)} 尾 · 抛竿 ${formatCount(casts)} 次`));
      }
      return;
    }
    const valid = recentSample && lastConnection?.appOnline && Date.now() - lastConnection.syncedAt < 35000;
    const seconds = valid ? recentSample.seconds : 0;
    const count = seconds > 0 ? `${formatCount(recentSample.catches)} 尾` : "—";
    const basis = seconds >= 1770 ? "近 30 分钟" : seconds >= 60 ? `近 ${Math.floor(seconds / 60)} 分钟` : "近 30 分钟采样中";
    const value = seconds >= 60 ? `${formatHourly(recentSample.catches * 3600 / seconds)} 尾/小时` : "采集中";
    const key = [basis, count, value, valid].join("|");
    if (node.dataset.signature === key) return;
    node.dataset.signature = key;
    node.replaceChildren(figure(basis + " · 实时", count, valid ? value : "等待同步"));
  }

  function heatBand(amount, maximum) {
    if (amount == null) return "";
    if (!amount) return "0";
    return String(Math.ceil(4 * amount / maximum));
  }

  function renderHeatmap() {
    const dates = report.insights?.calendar ?? {};
    const week = Array.from({ length: 7 }, (_, i) => shiftGameDay(lastToday, i - 6));
    const max = Math.max(1, ...week.flatMap((day) => Object.values(dates[day]?.hours || {}).map(([n]) => n)));
    const grid = byId("heat-grid");
    const fragment = document.createDocumentFragment();
    fragment.append(element("span"));
    for (let hour = 0; hour < 24; hour++) {
      fragment.append(element("span", hour % 4 ? "" : String(hour).padStart(2, "0"), "heat-axis"));
    }
    let selected = null;
    let lastRecorded = null;
    const inspect = (button) => {
      selected?.removeAttribute("data-selected");
      selected = button;
      selected.dataset.selected = "true";
      heatSelection = selected.dataset.slot;
      text("heat-detail", selected.title);
    };
    for (const day of week) {
      const label = element("button", day.slice(5), "heat-day");
      label.type = "button";
      label.title = `查看 ${day} 日报`;
      label.addEventListener("click", () => selectDay(day === lastToday ? "" : day));
      fragment.append(label);
      // A recorded hour with zero catches still carries useful fishing time.
      if (!Object.values(dates[day]?.hours ?? {}).some(Boolean)) {
        fragment.append(element("span", "无分时记录", "heat-empty"));
        continue;
      }
      for (let hour = 0; hour < 24; hour++) {
        const pair = dates[day]?.hours?.[hour];
        const cell = element("button", undefined, "heat-cell");
        cell.type = "button";
        cell.dataset.band = heatBand(pair?.[0], max);
        cell.dataset.slot = day + "-" + hour;
        cell.title = day + " · " + describeHour(hour, { recorded: !!pair, catches: pair?.[0], duration_secs: pair?.[1] });
        cell.setAttribute("aria-label", cell.title);
        cell.disabled = !pair;
        if (pair) {
          lastRecorded = cell;
          if (cell.dataset.slot === heatSelection) selected = cell;
          cell.addEventListener("click", () => inspect(cell));
          cell.addEventListener("focus", () => inspect(cell));
          cell.addEventListener("pointerenter", () => inspect(cell));
        }
        fragment.append(cell);
      }
    }
    grid.replaceChildren(fragment);
    if (selected || lastRecorded) inspect(selected || lastRecorded);
    else text("heat-detail", "近 7 日暂无分时记录");
    const cutoff = Number(new Intl.DateTimeFormat("en-GB", { timeZone: "Asia/Shanghai", hour: "2-digit", hourCycle: "h23" }).format(new Date()));
    const compare = week.slice(-2).map((day) => {
      const entry = dates[day];
      if (!entry?.hours) return null;
      const recorded = Object.entries(entry.hours).filter(([hour]) => Number(hour) < cutoff);
      return recorded.length ? recorded.reduce((sum, [, pair]) => sum + pair[0], 0) : null;
    });
    const [yesterday, today] = compare;
    let comparison = "按上鱼时刻归日，颜色表示每小时上鱼量。";
    if (cutoff && today != null && yesterday != null) {
      const partial = week.slice(-2).some((day) => dates[day]?.partial);
      comparison = `按上鱼时刻统计至 ${hourLabel(cutoff)}，今日 ${formatCount(today)} 尾，昨日同期 ${formatCount(yesterday)} 尾。`;
      if (partial) comparison += "部分场次缺少分时记录。";
    }
    text("compare-days", comparison);
  }

  function renderCalendar() {
    const month = calendarMonth || lastToday.slice(0, 7);
    const start = month + "-01";
    const end = shiftGameDay(start, 32).slice(0, 7) + "-01";
    const active = report.days.filter((row) => row.day.startsWith(month));
    const maximum = Math.max(1, ...active.map((row) => row.catches));
    const byDay = new Map(active.map((row) => [row.day, row.catches]));
    const monthTotal = active.reduce((sum, row) => sum + row.catches, 0);
    text("calendar-title", `${month.slice(0, 4)} 年 ${Number(month.slice(5))} 月`);
    text("month-summary", `${byDay.size} 天有记录 · ${formatCount(monthTotal)} 尾`);
    const first = report.days.at(-1)?.day || lastToday;
    byId("prev-month").disabled = month <= first.slice(0, 7);
    byId("next-month").disabled = month >= lastToday.slice(0, 7);
    const fragment = document.createDocumentFragment();
    for (const weekday of "一二三四五六日") fragment.append(element("span", weekday, "weekday"));
    const pad = (new Date(start + "T00:00:00Z").getUTCDay() + 6) % 7;
    for (let i = 0; i < pad; i++) fragment.append(element("span"));
    for (let day = start; day < end; day = shiftGameDay(day, 1)) {
      const catches = byDay.get(day);
      const button = element("button", undefined, "calendar-cell");
      button.type = "button";
      button.disabled = catches == null;
      button.dataset.band = heatBand(catches, maximum);
      button.setAttribute("aria-pressed", String(day === lastSelectedDay && !pickedSessionId));
      button.setAttribute("aria-label", day + (catches == null ? " 暂无记录" : ` ${formatCount(catches)} 尾`));
      button.append(element("span", String(Number(day.slice(8)))), element("strong", catches == null ? "" : formatCount(catches)));
      button.addEventListener("click", () => {
        selectDay(day === lastToday ? "" : day);
        window.scrollTo({ top: 0, behavior: reducedMotion.matches ? "instant" : "smooth" });
      });
      fragment.append(button);
    }
    byId("month-grid").replaceChildren(fragment);
    const best = [...report.days].sort((a, b) => b.catches - a.catches)[0];
    text("day-record", best ? `历史单日最高 · ${best.day} · ${formatCount(best.catches)} 尾` : "");
  }

  function renderAnalysis(scope) {
    const { hours, sessions, covered } = scopeHours(scope);
    const best = hours.map((item, hour) => ({ hour, ...item })).filter((row) => row.duration_secs >= 600)
      .sort((a, b) => hourlyRate(b) - hourlyRate(a))[0];
    text("hour-coverage", `已记录 ${covered} / ${sessions} 场 · ${chartScale === "rate" ? "按有效时长折算尾/小时" : "按北京时间分时累计"}`);
    const live = element("div");
    live.id = "recent-figure";
    byId("analysis-figures").replaceChildren(
      figure("高效时段", best ? hourLabel(best.hour) : "—", best ? `${formatHourly(hourlyRate(best))} 尾/小时 · 至少 10 分钟` : "每时段需累计 10 分钟"),
      live,
    );
    renderRecent();
    renderHourlyChart(hours, best?.hour);
    renderHeatmap();
    renderCalendar();
  }

  function parseIncomeSettings(input) {
    let weights = [input.one, input.two, input.three].map(Number);
    if (weights.some((n) => !Number.isFinite(n) || n < 0 || n > 100) || !weights.some(Boolean)) weights = [65, 30, 5];
    const [one, two, three] = weights;
    const tier = ["1", "1.1", "1.15", "1.2", "custom"].includes(input.tier) ? input.tier : "1.2";
    const multiplier = Number(input.multiplier);
    return {
      one, two, three, tier,
      multiplier: multiplier >= 1 && multiplier <= 5 ? multiplier : 1.2,
      cook: input.cook === "all" ? "all" : "normal",
      radiant: input.radiant === "sell" ? "sell" : "keep",
    };
  }

  function loadIncomeSettings() {
    try {
      return parseIncomeSettings(JSON.parse(localStorage.getItem("fishing-income-v1")) || {});
    } catch {
      return parseIncomeSettings({});
    }
  }

  function fillIncomeForm() {
    const form = byId("profit-form");
    for (const [key, value] of Object.entries(incomeSettings)) form.elements.namedItem(key).value = String(value);
    updateCustomTier();
  }

  function updateCustomTier() {
    const form = byId("profit-form");
    const show = form.elements.tier.value === "custom";
    byId("custom-tier").hidden = !show;
    form.elements.multiplier.disabled = !show;
  }

  function saveIncomeSettings(input) {
    incomeSettings = parseIncomeSettings(input);
    fillIncomeForm();
    let message = "估算已更新";
    try {
      localStorage.setItem("fishing-income-v1", JSON.stringify(incomeSettings));
    } catch {
      message = "设置仅在本次打开期间生效";
    }
    if (report) renderIncome(resolveActiveScope());
    showToast(message);
  }

  function coins(amount) {
    return Number.isFinite(amount) ? formatCount(Math.round(amount)) : "—";
  }

  function weightedPrice(stars) {
    const { one, two, three } = incomeSettings;
    return (stars[0] * one + stars[1] * two + stars[2] * three) / (one + two + three);
  }

  function estimateIncome(scope) {
    const catalog = report.insights?.prices || {};
    const settings = incomeSettings;
    const multiplier = settings.tier === "custom" ? settings.multiplier : Number(settings.tier);
    let direct = 0;
    let cookable = 0;
    let soupBase = 0;
    let lowest = Infinity;
    let priced = 0;
    let kept = 0;
    let unknown = 0;
    const rows = new Map();
    for (const fish of scope.fish) {
      const radiant = Math.min(fish.count, fish.radiant || 0);
      const regular = fish.count - radiant;
      const soldRare = settings.radiant === "sell" ? radiant : 0;
      const quantity = regular + soldRare;
      kept += radiant - soldRare;
      if (!quantity) continue;
      const price = catalog[fish.name];
      if (!price?.stars) {
        unknown += quantity;
        continue;
      }
      const unit = weightedPrice(price.stars);
      const value = regular * unit + soldRare * price.stars[2];
      direct += value;
      priced += quantity;
      if (price.cook && regular && (settings.cook === "all" || price.quality === "normal")) {
        cookable += regular;
        soupBase += regular * unit;
        lowest = Math.min(lowest, unit);
      }
      const row = rows.get(price.name) || { name: price.name, quantity: 0, value: 0, quality: price.quality };
      row.quantity += quantity;
      row.value += value;
      rows.set(row.name, row);
    }
    if (cookable % 2) soupBase -= lowest;
    const pots = Math.floor(cookable / 2);
    const gain = soupBase * (multiplier - 1);
    const missing = Math.max(0, (scope.summary.catches ?? 0) - priced - kept - unknown);
    const duration = scope.summary.duration_secs;
    const perHour = duration >= 30 && priced ? 3600 / duration : null;
    return {
      direct, pots, gain, soup: direct + gain, priced, kept, unknown, missing, multiplier, perHour,
      rows: [...rows.values()].sort((a, b) => b.value - a.value || b.quantity - a.quantity),
    };
  }

  function renderIncome(scope) {
    const estimate = estimateIncome(scope);
    const { one, two, three, radiant } = incomeSettings;
    const { direct, soup, gain, priced, kept, unknown, missing, pots, perHour, multiplier, rows } = estimate;
    text("valuation-preset", `${one} / ${two} / ${three} · ×${multiplier.toFixed(2)}`);
    text("valuation-coverage", `已计价 ${formatCount(priced)} 尾 · 保留焕彩 ${formatCount(kept)} 尾 · 未计价 ${formatCount(missing + unknown)} 尾`);
    const hourValue = (amount) => perHour ? `${coins(amount * perHour)} 碎钱/小时` : "时薪数据不足";
    const market = figure("生鱼直卖", priced ? coins(direct) : "—", hourValue(direct));
    const kitchen = figure("时鱼汤方案", priced ? coins(soup) : "—", hourValue(soup));
    market.prepend(gameIcon("碎钱"));
    kitchen.prepend(gameIcon("时鱼汤"));
    byId("income-compare").replaceChildren(market, kitchen);
    text("income-gain", priced ? `加工预计多得 ${coins(gain)} 碎钱 · 增幅 ${formatPercent(gain, direct)}` : "暂无可估价的渔获");
    text("soup-split", `每 2 尾煮 1 锅，可做 ${formatCount(pots)} 锅时鱼汤，其余 ${formatCount(priced - pots * 2)} 尾直卖。`);
    const forecasts = [8, 12, 24].map((hours) => {
      const line = element("tr");
      line.append(element("td", `${hours} 小时`), element("td", perHour ? coins(hours * perHour * direct) : "—"),
        element("td", perHour ? coins(hours * perHour * soup) : "—"));
      return line;
    });
    byId("income-outlook").replaceChildren(...forecasts);
    text("income-species", `${rows.length} 种`);
    const fragment = document.createDocumentFragment();
    for (const row of rows) {
      const item = element("div", undefined, "income-row");
      const name = element("span", row.name, "income-name");
      name.dataset.quality = row.quality;
      const icon = gameIcon(row.name);
      if (icon) name.prepend(icon);
      const bar = element("progress");
      bar.max = rows[0].value || 1;
      bar.value = row.value;
      bar.setAttribute("aria-label", `${row.name} 占直卖收入 ${formatPercent(row.value, direct)}`);
      item.append(name, element("small", `${formatCount(row.quantity)} 尾`), bar, element("strong", coins(row.value)));
      fragment.append(item);
    }
    if (!rows.length) fragment.append(element("p", "当前范围暂无已计价鱼种", "empty"));
    byId("income-rows").replaceChildren(fragment);
    const rules = [];
    if (missing) rules.push(`${formatCount(missing)} 尾未记录鱼名`);
    if (unknown) rules.push(`${formatCount(unknown)} 尾未匹配到售价`);
    if (rules.length) rules.push("均已排除");
    text("income-unknown", rules.join("，"));
    let highest = 0;
    let bestDay = null;
    for (const [day, item] of Object.entries(report.insights?.dates ?? {})) {
      if (!item.revenue || item.duration < 30) continue;
      const raw = weightedPrice(item.revenue) + (radiant === "sell" ? item.radiantSale : 0);
      const hourly = raw * 3600 / item.duration;
      if (hourly > highest) {
        highest = hourly;
        bestDay = day;
      }
    }
    text("income-best", bestDay ? `历史最高日均直卖时薪 · ${bestDay} · ${coins(highest)} 碎钱/小时` : "");
  }

  function renderRarityBar(summary) {
    const total = summary.catches ?? 0;
    const radiant = summary.radiant_catches ?? 0;
    const gold = summary.gold_rarity_catches ?? 0;
    const purple = summary.purple_catches ?? 0;
    const normal = Math.max(0, total - gold - purple);

    text("rarity-total-text", `总计 ${formatCount(total)} 尾`);
    text("legend-radiant", formatCount(radiant));
    text("legend-gold", formatCount(gold));
    text("legend-purple", formatCount(purple));
    text("legend-normal", formatCount(normal));
    text("pct-radiant", formatPercent(radiant, total));
    text("pct-gold", formatPercent(gold, total));
    text("pct-purple", formatPercent(purple, total));
    text("pct-normal", formatPercent(normal, total));

    const svg = byId("rarity-bar-svg");
    const widthTotal = 600;
    if (!total) {
      svg.replaceChildren(svgEl("rect", { x: 0, y: 0, width: widthTotal, height: 12, rx: 6, class: "rbar-empty" }));
      return;
    }

    const baseSegments = [
      { value: gold, cls: "rbar-gold" },
      { value: purple, cls: "rbar-purple" },
      { value: normal, cls: "rbar-normal" },
    ].filter((s) => s.value > 0);
    const segCount = baseSegments.length + (radiant > 0 ? 1 : 0);
    const gap = segCount > 1 ? 2 : 0;
    const radWidth = radiant > 0 ? Math.max(12, Math.round((radiant / total) * widthTotal)) : 0;
    const remainingWidth = Math.max(0, widthTotal - radWidth - gap * Math.max(0, segCount - 1));
    const baseTotal = baseSegments.reduce((acc, s) => acc + s.value, 0) || 1;

    const nodes = [];
    let cursor = 0;
    if (radiant > 0) {
      nodes.push(svgEl("rect", { x: 0, y: 0, width: radWidth, height: 12, rx: 4, class: "rbar-radiant" }));
      cursor += radWidth + gap;
    }
    for (let i = 0; i < baseSegments.length; i += 1) {
      const seg = baseSegments[i];
      const rawW = i === baseSegments.length - 1
        ? Math.max(0, widthTotal - cursor)
        : (seg.value / baseTotal) * remainingWidth;
      const w = Math.max(3, rawW);
      if (w > 0 && cursor < widthTotal) {
        nodes.push(svgEl("rect", { x: cursor.toFixed(2), y: 0, width: Math.min(w, widthTotal - cursor).toFixed(2), height: 12, rx: 4, class: seg.cls }));
        cursor += w + gap;
      }
    }
    svg.replaceChildren(...nodes);
  }

  function renderTrend(today, selected) {
    const items = new Map(report.days.map((row) => [row.day, row.catches]));
    const dates = Array.from({ length: weekDayCount }, (_, index) => shiftGameDay(today, index + 1 - weekDayCount));
    const max = Math.max(1, ...dates.map((date) => items.get(date) ?? 0));
    const recordedValues = dates.filter((d) => items.has(d)).map((d) => items.get(d));
    const avg = recordedValues.length ? recordedValues.reduce((a, b) => a + b, 0) / recordedValues.length : 0;

    text("trend-avg", recordedValues.length ? `日均 ${hourlyNumber.format(avg)} 尾` : "暂无趋势");

    const avgSvg = byId("trend-avg-svg");
    const guideNodes = [25, 50, 75].map((gy) =>
      svgEl("line", { x1: 0, y1: gy, x2: 700, y2: gy, class: "trend-guide-line" }),
    );
    if (avg > 0) {
      const y = Math.max(3, Math.min(97, 100 - (avg / max) * 100));
      guideNodes.push(svgEl("line", { x1: 0, y1: y.toFixed(1), x2: 700, y2: y.toFixed(1), class: "trend-avg-line" }));
    }
    avgSvg.replaceChildren(...guideNodes);

    const fragment = document.createDocumentFragment();
    for (const date of dates) {
      const recorded = items.has(date);
      const value = items.get(date) ?? 0;
      const isSelected = date === selected;
      const button = element("button", undefined, recorded ? "trend-day-btn" : "trend-day-btn trend-empty");
      button.type = "button";
      const description = recorded ? `${date} 渔获 ${formatCount(value)} 尾` : `${date} 暂无记录`;
      button.setAttribute("aria-label", description);
      button.title = description;
      button.setAttribute("aria-pressed", String(isSelected));

      const barHeight = value > 0 ? Math.max(5, (value / max) * 100) : 0;
      const barY = 100 - barHeight;
      const svg = svgEl("svg", { class: "trend-bar-svg", viewBox: "0 0 28 100", preserveAspectRatio: "none", "aria-hidden": "true" });
      svg.append(svgEl("rect", { x: 4, y: 0, width: 20, height: 100, rx: 5, class: "trend-bar-track" }));
      if (barHeight > 0) {
        svg.append(svgEl("rect", { x: 4, y: barY.toFixed(1), width: 20, height: barHeight.toFixed(1), rx: 5, class: "trend-bar-fill" }));
        if (isSelected && barHeight >= 8) {
          svg.append(svgEl("rect", { x: 6, y: (barY + 2).toFixed(1), width: 16, height: 2.5, rx: 1.25, class: "trend-bar-cap" }));
        }
      }

      const dateSpan = element("span", undefined, "trend-date");
      dateSpan.append(document.createTextNode(date.slice(5)));
      if (date === today) {
        dateSpan.append(element("span", "今日", "trend-today-tag"));
      }

      button.append(
        element("span", recorded ? formatCount(value) : "—", "trend-number"),
        svg,
        dateSpan,
      );
      button.addEventListener("click", () => selectDay(date === today ? "" : date));
      fragment.append(button);
    }
    byId("trend-chart").replaceChildren(fragment);
  }

  function renderModes(scope) {
    const container = byId("mode-list");
    const entries = Object.entries(scope.modes ?? {}).sort((left, right) => right[1].catches - left[1].catches);
    if (!entries.length) {
      text("modes-summary", "暂无数据");
      container.replaceChildren(element("p", "暂无模式统计", "empty"));
      return;
    }
    text("modes-summary", scope.isTask ? "单次任务" : `${formatCount(entries.length)} 种模式`);
    const maxCatches = Math.max(1, ...entries.map(([, stats]) => stats.catches || 0));
    const totalCatches = entries.reduce((sum, [, stats]) => sum + (stats.catches || 0), 0);

    const fragment = document.createDocumentFragment();
    for (const [mode, stats] of entries) {
      const card = element("div", undefined, "mode-row");
      const top = element("div", undefined, "mode-row-top");

      const left = element("div", undefined, "mode-name-group");
      const badge = element("span", undefined, "mode-badge");
      badge.append(createModeIcon(mode), document.createTextNode(modeName(mode)));
      const sessionMeta = !scope.isTask && stats.sessions ? ` · ${formatCount(stats.sessions)} 场` : "";
      left.append(
        badge,
        element("span", `${formatDuration(stats.duration_secs)}${sessionMeta}`, "mode-duration"),
      );
      if (stats.radiant_catches) left.append(element("span", `焕${stats.radiant_catches}`, "mini-tag radiant"));
      if (stats.gold_rarity_catches) left.append(element("span", `金${stats.gold_rarity_catches}`, "mini-tag gold"));
      if (stats.purple_catches) left.append(element("span", `紫${stats.purple_catches}`, "mini-tag purple"));

      const right = element("div", undefined, "mode-stats-group");
      const share = totalCatches ? ` (${formatPercent(stats.catches, totalCatches)})` : "";
      right.append(
        element("span", `${formatCount(stats.catches)} 尾${share}`, "mode-catches"),
        element("span", `${formatHourly(hourlyRate(stats))} 尾/小时`, "mode-rate-pill"),
      );

      top.append(left, right);

      const barSvg = svgEl("svg", { class: "mode-bar-svg", viewBox: "0 0 400 6", preserveAspectRatio: "none", "aria-hidden": "true" });
      const fillWidth = Math.max(4, Math.round(((stats.catches || 0) / maxCatches) * 400));
      barSvg.append(
        svgEl("rect", { x: 0, y: 0, width: 400, height: 6, rx: 3, class: "bar-track" }),
        svgEl("rect", { x: 0, y: 0, width: fillWidth, height: 6, rx: 3, class: "bar-fill-accent" }),
      );

      card.append(top, barSvg);
      fragment.append(card);
    }
    container.replaceChildren(fragment);
  }

  function renderTrophyShelf(scope) {
    const shelf = byId("trophy-shelf");
    if (!shelf || !report) return;
    const fishList = scope.fish ?? [];
    const radiantFish = fishList
      .filter((item) => (item.radiant ?? 0) > 0)
      .sort((a, b) => b.radiant - a.radiant || b.count - a.count);
    const goldFish = fishList
      .filter((item) => item.rarity === "gold" && item.count > 0 && !(item.radiant > 0))
      .sort((a, b) => b.count - a.count);

    if (!radiantFish.length && !goldFish.length) {
      shelf.hidden = true;
      shelf.replaceChildren();
      return;
    }

    const searchInput = byId("fish-search");
    const activeSearch = searchInput.value.trim().toLowerCase();
    const fragment = document.createDocumentFragment();
    fragment.append(element("span", "✦ 稀有高光", "trophy-label"));

    function buildTrophyChip(item, isRadiant) {
      const chip = element("button", undefined, isRadiant ? "trophy-chip radiant" : "trophy-chip");
      chip.type = "button";
      const pressed = activeSearch === item.name.toLowerCase();
      chip.setAttribute("aria-pressed", String(pressed));
      const label = isRadiant ? `焕彩·${item.name}` : item.name;
      const qty = isRadiant ? item.radiant : item.count;
      const icon = gameIcon(item.name);
      if (icon) chip.append(icon);
      chip.append(document.createTextNode(label), element("b", `×${formatCount(qty)}`));
      chip.addEventListener("click", () => {
        const already = searchInput.value.trim().toLowerCase() === item.name.toLowerCase();
        if (!already && fishQuality) {
          const conflicts = (fishQuality === "radiant" && !(item.radiant > 0))
            || (fishQuality === "gold" && item.rarity !== "gold")
            || (fishQuality === "purple" && item.rarity !== "purple")
            || (fishQuality === "normal" && (item.rarity === "gold" || item.rarity === "purple"));
          if (conflicts) {
            fishQuality = "";
            syncFishQualityUI();
          }
        }
        searchInput.value = already ? "" : item.name;
        renderFish();
      });
      return chip;
    }

    for (const item of radiantFish) fragment.append(buildTrophyChip(item, true));
    for (const item of goldFish) fragment.append(buildTrophyChip(item, false));
    shelf.replaceChildren(fragment);
    shelf.hidden = false;
  }

  function syncFishQualityUI() {
    for (const btn of fishQualityButtons) {
      btn.setAttribute("aria-pressed", String(btn.dataset.quality === fishQuality));
    }
    for (const btn of legendFilterButtons) {
      btn.setAttribute("aria-pressed", String(btn.dataset.quality === fishQuality));
    }
  }

  function setFishQuality(nextQuality, { scrollToSpecies = false } = {}) {
    fishQuality = fishQuality === nextQuality && nextQuality !== "" ? "" : nextQuality;
    syncFishQualityUI();
    renderFish();
    if (scrollToSpecies) {
      const qualityNames = { radiant: "焕彩", gold: "金色", purple: "紫色", normal: "常规" };
      byId("species-panel")?.scrollIntoView({ behavior: reducedMotion.matches ? "instant" : "smooth", block: "start" });
      showToast(fishQuality ? `已筛选：${qualityNames[fishQuality] || ""}鱼种` : "已显示全部鱼种");
    }
  }

  function setFishSort(nextSort) {
    fishSort = nextSort;
    byId("sort-count").setAttribute("aria-pressed", String(fishSort === "count"));
    byId("sort-rarity").setAttribute("aria-pressed", String(fishSort === "rarity"));
    renderFish();
  }

  function renderFish() {
    if (!report) return;
    const scope = resolveActiveScope();
    renderTrophyShelf(scope);
    const fish = scope.fish ?? [];
    const totalCatches = scope.summary?.catches || fish.reduce((acc, item) => acc + item.count, 0);
    const keyword = byId("fish-search").value.trim().toLowerCase();
    const resetBtn = byId("fish-reset");
    if (resetBtn) resetBtn.hidden = !keyword && !fishQuality;

    const filtered = fish.filter((entry) => {
      if (fishQuality === "radiant") {
        if (!(entry.radiant > 0)) return false;
      } else if (fishQuality === "normal") {
        if (entry.rarity === "gold" || entry.rarity === "purple") return false;
      } else if (fishQuality && entry.rarity !== fishQuality) {
        return false;
      }
      return !keyword || entry.name.toLowerCase().includes(keyword);
    });

    const sorted = [...filtered].sort((a, b) => {
      if (fishSort === "rarity") {
        const tierA = a.radiant > 0 ? 4 : (rarityWeight[a.rarity] ?? 0);
        const tierB = b.radiant > 0 ? 4 : (rarityWeight[b.rarity] ?? 0);
        if (tierB !== tierA) return tierB - tierA;
      }
      if (b.count !== a.count) return b.count - a.count;
      return a.name.localeCompare(b.name, "zh-CN");
    });

    const list = byId("fish-list");
    if (!fish.length) {
      text("species-count", "0 种");
      list.replaceChildren(element("li", scope.isTask ? "该次任务暂无鱼种记录" : (isGroupedReport(pickedDay) ? "该时段暂无鱼种记录" : "当日暂无鱼种记录"), "empty"));
      return;
    }

    const countText = sorted.length === fish.length
      ? `${formatCount(fish.length)} 种`
      : `筛选 ${formatCount(sorted.length)} / ${formatCount(fish.length)} 种`;
    text("species-count", countText);

    if (!sorted.length) {
      list.replaceChildren(element("li", "没有符合条件的鱼种", "empty"));
      return;
    }

    const maxCount = Math.max(1, ...sorted.map((item) => item.count));
    const fragment = document.createDocumentFragment();
    sorted.forEach((entry, idx) => {
      const rank = idx + 1;
      const line = element("li", undefined, "fish-row");
      line.dataset.rarity = entry.rarity || "normal";
      if (entry.radiant > 0) line.dataset.radiant = "true";

      const rankClass = rank <= 3 ? `fish-rank top-${rank}` : "fish-rank";
      const rankBadge = element("span", String(rank), rankClass);

      const nameCell = element("div", undefined, "fish-name-cell");
      const icon = gameIcon(entry.name);
      if (icon) nameCell.append(icon);
      nameCell.append(element("span", entry.name, "fish-name-text"));
      if (entry.radiant > 0) {
        nameCell.append(element("span", entry.radiant > 1 ? `焕彩×${entry.radiant}` : "焕彩", "rarity radiant"));
      }
      if (entry.rarity === "gold" || entry.rarity === "purple") {
        nameCell.append(element("span", entry.rarity === "gold" ? "金" : "紫", `rarity ${entry.rarity}`));
      }

      const barColorClass = entry.radiant > 0
        ? "bar-fill-radiant"
        : entry.rarity === "gold"
          ? "bar-fill-gold"
          : entry.rarity === "purple"
            ? "bar-fill-purple"
            : "bar-fill-normal";
      const barWidth = Math.max(4, Math.round((entry.count / maxCount) * 200));
      const barSvg = svgEl("svg", { class: "fish-bar-svg", viewBox: "0 0 200 6", preserveAspectRatio: "none", "aria-hidden": "true" });
      barSvg.append(
        svgEl("rect", { x: 0, y: 0, width: 200, height: 6, rx: 3, class: "bar-track" }),
        svgEl("rect", { x: 0, y: 0, width: barWidth, height: 6, rx: 3, class: barColorClass }),
      );

      const countCell = element("div", undefined, "fish-count-cell");
      countCell.append(
        element("strong", formatCount(entry.count)),
        element("small", formatPercent(entry.count, totalCatches)),
      );

      line.append(rankBadge, nameCell, barSvg, countCell);
      fragment.append(line);
    });
    list.replaceChildren(fragment);
  }

  function renderSessions(activeScope) {
    const sessions = report?.daily?.sessions ?? [];
    const ordered = sessionsSort === "rate"
      ? [...sessions].sort((a, b) => (hourlyRate(b) ?? -1) - (hourlyRate(a) ?? -1))
      : sessions;
    const total = isGroupedReport(pickedDay) ? (report?.daily?.summary.sessions ?? sessions.length) : sessions.length;
    const limited = total > sessions.length;
    text("sessions-count", `${formatCount(total)} 场${limited ? ` · 显示最近 ${formatCount(sessions.length)} 场` : ""} · 点击任意一场查看该次任务`);

    const more = byId("sessions-more");
    more.hidden = sessions.length <= 12;
    more.textContent = showAllSessions ? "收起流水" : limited ? "展开近期流水" : "展开全部流水";
    more.setAttribute("aria-expanded", String(showAllSessions));

    const selectedId = activeScope?.isTask ? activeScope.session?.id : null;
    const fragment = document.createDocumentFragment();
    for (const session of showAllSessions ? ordered : ordered.slice(0, 12)) {
      const isSelected = Boolean(selectedId && session.id && selectedId === session.id);
      const row = element("tr", undefined, isSelected ? "session-row is-selected" : "session-row");
      row.tabIndex = 0;
      row.setAttribute("aria-selected", String(isSelected));
      row.title = [pondStrategy(session), "点击查看该次任务统计"].filter(Boolean).join(" · ");

      const modeTd = element("td");
      const modeTag = element("span", modeName(session.mode), "mode-pill-sm");
      if (session.mode === pondMode) modeTag.dataset.pond = "";
      modeTd.append(modeTag);

      const rareTd = element("td");
      const rareWrap = element("div", undefined, "session-rare-cell");
      if (session.radiant_catches) rareWrap.append(element("span", `焕${session.radiant_catches}`, "mini-tag radiant"));
      if (session.gold_rarity_catches) rareWrap.append(element("span", `金${session.gold_rarity_catches}`, "mini-tag gold"));
      if (session.purple_catches) rareWrap.append(element("span", `紫${session.purple_catches}`, "mini-tag purple"));
      if (!rareWrap.childNodes.length) rareWrap.append(element("span", "—"));
      rareTd.append(rareWrap);

      const stateTd = element("td");
      const statusWrap = element("div", undefined, "session-status-cell");
      const stateBadge = element("span", sessionStates[session.status] ?? (session.status || "—"), "session-state");
      stateBadge.dataset.state = session.status || "unknown";
      statusWrap.append(stateBadge);
      if (session.id) {
        statusWrap.append(element("span", isSelected ? "查看中" : "查看 ›", "session-action-cue"));
      }
      stateTd.append(statusWrap);

      row.append(
        element("td", timestamp(session.startedAt, dayTimeFmt)),
        modeTd,
        element("td", formatDuration(session.duration_secs)),
        element("td", `${formatCount(session.catches)} / ${formatCount(session.casts)}`, "table-number"),
        element("td", formatHourly(hourlyRate(session)), "table-number"),
        rareTd,
        stateTd,
      );
      for (const cell of row.cells) cell.dataset.label = sessionColumns[cell.cellIndex];
      if (session.id) {
        row.addEventListener("click", () => selectSession(session.id));
        row.addEventListener("keydown", (event) => {
          if (event.key === "Enter" || event.key === " ") {
            event.preventDefault();
            selectSession(session.id);
          }
        });
      }
      fragment.append(row);
    }
    if (!sessions.length) {
      fragment.append(emptyTableRow(isGroupedReport(pickedDay) ? "该时段暂无钓鱼流水" : "当日暂无钓鱼流水", 7));
    }
    byId("sessions-list").replaceChildren(fragment);
  }

  function renderReport(today, selected) {
    lastToday = today;
    lastSelectedDay = selected;
    const scope = resolveActiveScope();
    const summary = scope.summary ?? {};
    const grouped = !scope.isTask && isGroupedReport(selected);

    let selection;
    if (scope.isTask && scope.session) {
      const s = scope.session;
      const stateText = sessionStates[s.status] ?? (s.status || "—");
      selection = `${timestamp(s.startedAt, dayTimeFmt)} 开始 · ${modeName(s.mode)} · ${stateText}`;
    } else if (selected === allDays) {
      selection = "全部记录 · 按任务开始日期统计";
    } else if (selected === recentWeek) {
      const first = shiftGameDay(today, 1 - weekDayCount);
      selection = `${first} 至 ${today} 开始的任务`;
    } else {
      selection = `${selected} 00:00–23:59 开始的任务`;
    }

    let hasRecords = scope.isTask ? Boolean(scope.session) : Boolean(report.daily);
    if (!scope.isTask && selected === allDays) hasRecords = report.days.length > 0;
    if (!scope.isTask && selected === recentWeek) hasRecords = summary.active_days > 0;
    if (scope.isTask && pondStrategy(scope.session)) selection += " · " + pondStrategy(scope.session);
    if (report.filterMode === pondMode && !scope.isTask) selection = "鱼塘河钓 · " + selection;
    text("selection-status", selection + (hasRecords ? "" : " · 暂无记录"));
    const pondCount = byId("pond-count");
    const pond = scope.modes[pondMode];
    pondCount.hidden = !pond;
    pondCount.textContent = pond ? `${formatCount(pond.catches)} 尾` : "";
    text("live-title", report.filterMode ? "实时日志 · 全部模式" : "实时日志");

    const catches = summary.catches ?? 0;
    const casts = summary.casts ?? 0;
    const rateVal = casts ? Math.round((catches * 1000) / casts) / 10 : null;
    const hourly = scope.catchesPerHour;
    const sessionCount = scope.isTask ? 1 : (grouped ? summary.sessions : (report.daily?.sessions?.length ?? summary.sessions ?? 0));
    const durationLabel = formatDuration(summary.duration_secs);

    const catchesEl = byId("catches");
    const scopeId = (report.filterMode || "all") + (scope.isTask ? `task:${scope.session?.id || ""}` : `day:${selected}`);
    const shouldPop = lastRenderedScopeId === scopeId && lastRenderedCatches !== null && catches > lastRenderedCatches;
    text("catches", formatCount(catches));
    catchesEl.dataset.length = catchesEl.textContent.length;
    catchesEl.setAttribute("aria-label", `上鱼总量 ${formatCount(catches)} 尾`);
    if (lastRenderedScopeId !== null && lastRenderedScopeId !== scopeId && !reducedMotion.matches) {
      catchesEl.animate(
        [{ opacity: .45, transform: "translateY(.06em)" }, { opacity: 1, transform: "translateY(0)" }],
        { duration: 440, easing: "cubic-bezier(.22,1,.36,1)" },
      );
    }
    if (shouldPop && catchesEl) {
      catchesEl.classList.remove("is-updated");
      void catchesEl.offsetWidth;
      catchesEl.classList.add("is-updated");
    }
    lastRenderedScopeId = scopeId;
    lastRenderedCatches = catches;

    text("casts-sub", `抛竿 ${formatCount(casts)} 次`);
    text("hero-duration", `垂钓 ${durationLabel}`);
    text("hero-sessions", scope.isTask ? modeName(scope.session.mode) : `共 ${formatCount(sessionCount)} 场`);

    text("hourly-catches", formatHourly(hourly));
    text("hourly-unit", Number.isFinite(hourly) ? "尾/小时" : "");
    text("recorded-duration", !scope.isTask && sessionCount > 0
      ? `场均 ${formatCount(Math.round(catches / sessionCount))} 尾`
      : `抛竿 ${formatCount(casts)} 次`);

    text("rate", rateVal !== null ? number.format(rateVal) : "—");
    text("rate-unit", rateVal !== null ? "%" : "");
    text("loss-sub", `脱钩 ${formatCount(summary.escaped)} · 超时 ${formatCount(summary.timeouts)}`);

    const ring = byId("rate-ring-fill");
    if (ring) {
      const clamped = rateVal !== null ? Math.max(0, Math.min(100, rateVal)) : 0;
      const offset = RATE_RING_CIRCUMFERENCE * (1 - clamped / 100);
      ring.setAttribute("stroke-dasharray", RATE_RING_CIRCUMFERENCE.toFixed(1));
      ring.setAttribute("stroke-dashoffset", offset.toFixed(1));
    }

    const goldCount = summary.gold_rarity_catches ?? 0;
    const purpleCount = summary.purple_catches ?? 0;
    const radiantCount = summary.radiant_catches ?? 0;
    const rareSum = goldCount + purpleCount;
    text("rare-total", formatCount(rareSum));
    text("rare-rate", catches ? `占 ${formatPercent(rareSum, catches)}` : "—");
    text("radiant", formatCount(radiantCount));
    text("gold", formatCount(goldCount));
    text("purple", formatCount(purpleCount));

    const newCount = summary.new_catches ?? 0;
    const newBadge = byId("new-catches-badge");
    if (newBadge) {
      newBadge.hidden = newCount <= 0;
      text("new-catches", formatCount(newCount));
    }

    text("extra-metric-label", grouped ? "有记录天数" : report.filterMode ? "鱼塘累计渔获" : "累计总渔获");
    text("extra-metric-value", formatCount(grouped ? summary.active_days : report.totals.catches));
    text("extra-metric-unit", grouped ? "天" : "尾");
    text("sessions-summary-sub", grouped
      ? `共 ${formatCount(sessionCount)} 场`
      : `历史共 ${formatCount(report.totals.sessions)} 场 · ${formatCount(report.totals.active_days)} 天`);

    for (const value of dashboard.querySelectorAll(".kpi-value strong")) {
      value.dataset.length = value.textContent.length;
    }
    renderDays(today, selected);
    renderRarityBar(summary);
    renderTrend(today, selected);
    renderModes(scope);
    renderFish();
    renderSessions(scope);
    renderCurrentPage(scope);
  }

  function appendHighlightedSearch(parent, segment, keyword) {
    if (!keyword) {
      parent.append(document.createTextNode(segment));
      return;
    }
    const lowerSeg = segment.toLowerCase();
    let idx = 0;
    while (idx < segment.length) {
      const hit = lowerSeg.indexOf(keyword, idx);
      if (hit === -1) {
        parent.append(document.createTextNode(segment.slice(idx)));
        break;
      }
      if (hit > idx) {
        parent.append(document.createTextNode(segment.slice(idx, hit)));
      }
      parent.append(element("mark", segment.slice(hit, hit + keyword.length), "tok-match"));
      idx = hit + keyword.length;
    }
  }

  function renderRichLogText(paragraph, message, keyword) {
    const tokenPattern = /(\[金\]|\[紫\]|\[焕彩\]|\[焕\])/g;
    let lastIndex = 0;
    for (const match of message.matchAll(tokenPattern)) {
      const start = match.index ?? 0;
      if (start > lastIndex) {
        appendHighlightedSearch(paragraph, message.slice(lastIndex, start), keyword);
      }
      const token = match[0];
      const cls = token === "[金]" ? "tok-gold" : token === "[紫]" ? "tok-purple" : "tok-radiant";
      paragraph.append(element("span", token, cls));
      lastIndex = start + token.length;
    }
    if (lastIndex < message.length) {
      appendHighlightedSearch(paragraph, message.slice(lastIndex), keyword);
    }
  }

  function summarizePatrolSettlement(rest) {
    const castsMatch = rest.match(/共抛竿\s*(\d+)\s*次/);
    const catchesMatch = rest.match(/完成收竿\s*(\d+)\s*次/);
    const head = castsMatch || catchesMatch
      ? `抛竿 ${castsMatch ? castsMatch[1] : "—"} / 收竿 ${catchesMatch ? catchesMatch[1] : "—"}`
      : rest.split(/[；;]/)[0].trim();

    const parts = rest.split(/渔获统计[：:]\s*/);
    if (parts.length < 2) return `巡逻结算：${rest}`;

    const entries = parts[1].replace(/[。.]+$/, "").split(/[、，,]+/).map((s) => s.trim()).filter(Boolean);
    const radiantItems = [];
    const goldItems = [];
    let purpleCount = 0;

    for (const entry of entries) {
      if (/\[焕彩\]|\[焕\]/.test(entry)) {
        radiantItems.push(entry);
      } else if (/\[金\]/.test(entry)) {
        goldItems.push(entry);
      } else if (/\[紫\]/.test(entry)) {
        const countMatch = entry.match(/[×xX]\s*(\d+)/);
        purpleCount += countMatch ? Number(countMatch[1]) : 1;
      }
    }

    const highlights = [...radiantItems, ...goldItems];
    if (purpleCount > 0) highlights.push(`[紫] ×${purpleCount}`);
    const fishSummary = highlights.length
      ? `${highlights.join("、")}（共 ${entries.length} 种）`
      : `共 ${entries.length} 种（常规）`;
    return `巡逻结算：${head} · ${fishSummary}`;
  }

  function summarizeLogRow(row) {
    const raw = row.text || "";
    if (row.level !== "error" && row.level !== "warning" && LOG_NOISE_PATTERNS.some((p) => p.test(raw))) {
      return null;
    }
    if (/^常驻辅助已启动[：:]/.test(raw)) {
      return { ...row, text: "常驻辅助已启动（自动提竿）", rawLines: [raw], condensed: true };
    }
    if (/^开始海岸巡逻自动钓鱼[（(]/.test(raw)) {
      return { ...row, text: "开始海岸巡逻自动钓鱼", rawLines: [raw], condensed: true };
    }
    const turnMatch = raw.match(/(?:识别海岸尽头障碍|检测到海岸尽头或障碍).*?海面位于(左侧|右侧)/);
    if (turnMatch) {
      const side = turnMatch[1] === "左侧" ? "左" : "右";
      return { ...row, text: `海岸掉头（海面在${side}）`, groupType: "patrol", rawLines: [`[${timestamp(row.time, timeFmt)}] ${raw}`], condensed: true };
    }
    const scanMatch = raw.match(/已沿海岸巡逻\s*(\d+s)\s*暂未确认可抛竿鱼影.*?深海占比\s*(\d+%)(?:.*?闭环命中\/误检\s*([\d/]+))?/);
    if (scanMatch) {
      const [, dur, sea, hit] = scanMatch;
      return {
        ...row,
        text: `巡逻 ${dur} 未发现鱼影（深海 ${sea}${hit ? ` · 命中 ${hit}` : ""}）`,
        groupType: "patrol",
        rawLines: [`[${timestamp(row.time, timeFmt)}] ${raw}`],
        condensed: true,
      };
    }
    const cookMatch = raw.match(/^已完成第\s*(\d+)\s*轮烹饪/);
    if (cookMatch) {
      return {
        ...row,
        text: `烹饪进度：第 ${cookMatch[1]} 轮`,
        groupType: "cook",
        round: Number(cookMatch[1]),
        rawLines: [`[${timestamp(row.time, timeFmt)}] ${raw}`],
        condensed: true,
      };
    }
    const endMatch = raw.match(/^海岸巡逻自动钓鱼(?:结束|已停止)[：:]\s*(.+)/);
    if (endMatch) {
      return { ...row, text: summarizePatrolSettlement(endMatch[1]), rawLines: [raw], condensed: true };
    }
    if (/^自动做菜已启动[（(]/.test(raw)) {
      return { ...row, text: "开始自动做菜（蓝品及以下）", rawLines: [raw], condensed: true };
    }
    const cookStop = raw.match(/^检测到紫色.*?已自动停机[。.]?(?:（已完成\s*(\d+)\s*轮）)?/);
    if (cookStop) {
      const doneText = cookStop[1] ? `（完成 ${cookStop[1]} 轮）` : "";
      return { ...row, text: `做菜自动停机：出现紫品食材${doneText}`, rawLines: [raw], condensed: true };
    }
    if (/^游戏已离开前台/.test(raw)) {
      return {
        ...row,
        text: "窗口切离前台，任务暂停",
        groupType: "pause",
        rawLines: [`[${timestamp(row.time, timeFmt)}] ${raw}`],
        condensed: true,
      };
    }
    if (/^游戏窗口已关闭/.test(raw)) {
      return { ...row, text: "游戏窗口关闭，等待重连", rawLines: [raw], condensed: true };
    }
    return { ...row, rawLines: null, condensed: false };
  }

  function condenseLogs(rows) {
    const out = [];
    for (const row of rows) {
      const item = summarizeLogRow(row);
      if (!item) continue;
      const prev = out[out.length - 1];
      if (item.groupType && prev && prev.groupType === item.groupType) {
        prev.streakCount = (prev.streakCount || 1) + 1;
        prev.rawLines.push(...item.rawLines);
        prev.time = item.time;
        if (item.groupType === "cook") {
          prev.firstRound = prev.firstRound ?? prev.round;
          prev.lastRound = item.round;
          prev.text = `烹饪进度：第 ${prev.firstRound} ~ ${prev.lastRound} 轮`;
        } else if (item.groupType === "patrol") {
          prev.turns = (prev.turns || (prev.text.includes("掉头") ? 1 : 0)) + (item.text.includes("掉头") ? 1 : 0);
          prev.scans = (prev.scans || (prev.text.includes("未发现") ? 1 : 0)) + (item.text.includes("未发现") ? 1 : 0);
          const parts = [];
          if (prev.turns) parts.push(`掉头 ${prev.turns} 次`);
          if (prev.scans) parts.push(`寻鱼 ${prev.scans} 次`);
          prev.text = `海岸巡逻中（${parts.join(" · ")}）`;
        } else if (item.groupType === "pause") {
          prev.text = `窗口切离前台，任务暂停（×${prev.streakCount}）`;
        }
      } else {
        out.push({ ...item, streakCount: 1 });
      }
    }
    return out;
  }

  function distanceFromLatestLog() {
    return logScroll.scrollHeight - logScroll.clientHeight - logScroll.scrollTop;
  }

  function updateLogLatest() {
    const atBottom = distanceFromLatestLog() < 6;
    logLatest.disabled = atBottom;
    if (atBottom) unseenLogs = 0;
    text("log-latest-label", unseenLogs > 0 && !atBottom ? `最新 (${unseenLogs})` : "最新");
  }

  function jumpToLatestLog() {
    stickToLatest = true;
    if (logScroll.clientHeight > 0) {
      logScroll.scrollTop = logScroll.scrollHeight;
    }
    unseenLogs = 0;
    updateLogLatest();
  }

  function syncQuickLogChips() {
    for (const chip of quickLogChips) {
      chip.setAttribute("aria-pressed", String(chip.dataset.quickLevel === quickLogFilter));
    }
  }

  function renderLogs(force = false) {
    if (paused && !force) return;
    const keyword = byId("log-search").value.trim().toLowerCase();
    const baseRows = compactLogs ? condenseLogs(liveRows) : liveRows;

    const filtered = baseRows.filter((row) => {
      if (quickLogFilter === "warn_error") {
        if (row.level !== "warning" && row.level !== "error") return false;
      } else if (quickLogFilter === "catch_only") {
        if (!CATCH_LOG_PATTERN.test(row.text)) return false;
      } else if (quickLogFilter === "pond") {
        if (!/鱼塘|河钓|白线巡塘/.test([row.text, ...(row.rawLines ?? [])].join(" "))) return false;
      } else if (selectedLogLevel && row.level !== selectedLogLevel) {
        return false;
      }
      if (!keyword) return true;
      const rawHay = row.rawLines ? row.rawLines.join(" ") : "";
      return `${row.text} ${row.source} ${rawHay}`.toLowerCase().includes(keyword);
    });
    filteredLogs = filtered;

    const visible = logScroll.clientHeight > 0;
    const shouldStick = stickToLatest || (visible && distanceFromLatestLog() < 48);
    const prevCount = logList.childElementCount;
    const countPrefix = paused ? "已暂停 · " : "";
    const countLabel = compactLogs
      ? `${countPrefix}精简 ${formatCount(filtered.length)} 条（原文 ${formatCount(liveRows.length)}）`
      : `${countPrefix}${formatCount(filtered.length)} / ${formatCount(liveRows.length)} 条`;
    text("log-count", countLabel);
    text("mobile-log-badge", formatCount(compactLogs ? baseRows.length : liveRows.length));

    if (!filtered.length) {
      const reason = liveRows.length ? "没有符合条件的日志" : "暂无运行日志";
      logList.replaceChildren(element("li", reason, "empty"));
      updateLogLatest();
      return;
    }

    const fragment = document.createDocumentFragment();
    for (const row of filtered) {
      const expandable = Boolean(row.rawLines && row.rawLines.length);
      const rowKey = `${row.time}|${row.level}|${row.groupType || row.text.slice(0, 24)}`;
      const isExpanded = expandable && expandedLogKeys.has(rowKey);
      const itemClass = row.condensed
        ? (expandable ? "log-item is-condensed is-expandable" : "log-item is-condensed")
        : "log-item";
      const item = element("li", undefined, itemClass);
      item.dataset.level = row.level;
      if (expandable) {
        item.tabIndex = 0;
        item.setAttribute("aria-expanded", String(isExpanded));
      }

      const meta = element("div", undefined, "log-meta");
      const at = element("time", timestamp(row.time, timeFmt));
      at.dateTime = row.time;
      at.title = timestamp(row.time, dayTimeFmt);
      const label = element("span", levels[row.level] ?? "信息", "log-label");
      label.dataset.level = row.level;
      meta.append(at, label, element("span", row.source, "log-source"));

      if (expandable) {
        const pillText = isExpanded
          ? "收起"
          : (row.streakCount > 1 ? `×${row.streakCount} 展开` : "原文");
        meta.append(element("span", pillText, "log-expand-pill"));
      }

      const msg = element("p", undefined, "log-message");
      renderRichLogText(msg, row.text, keyword);
      item.append(meta, msg);

      if (isExpanded) {
        const rawBox = element("div", undefined, "log-raw-box");
        for (const rawLine of row.rawLines) {
          rawBox.append(element("div", rawLine, "log-raw-line"));
        }
        item.append(rawBox);
      }

      if (expandable) {
        const toggleExpand = () => {
          if (expandedLogKeys.has(rowKey)) expandedLogKeys.delete(rowKey);
          else expandedLogKeys.add(rowKey);
          renderLogs(true);
        };
        item.addEventListener("click", toggleExpand);
        item.addEventListener("keydown", (event) => {
          if (event.key === "Enter" || event.key === " ") {
            event.preventDefault();
            toggleExpand();
          }
        });
      }
      fragment.append(item);
    }
    logList.replaceChildren(fragment);

    if (shouldStick) {
      jumpToLatestLog();
    } else {
      if (filtered.length > prevCount && !force) {
        unseenLogs += filtered.length - prevCount;
      }
      updateLogLatest();
    }
  }

  function playChime(kind) {
    try {
      const Ctx = window.AudioContext || window.webkitAudioContext;
      if (!Ctx) return;
      if (!audioCtx) audioCtx = new Ctx();
      if (audioCtx.state === "suspended") audioCtx.resume();
      const notes = kind === "radiant"
        ? [523.25, 659.25, 783.99, 1046.5]
        : kind === "gold"
          ? [587.33, 880]
          : kind === "alert"
            ? [392, 311.13]
            : [659.25, 987.77];
      const base = audioCtx.currentTime;
      notes.forEach((freq, idx) => {
        const osc = audioCtx.createOscillator();
        const gain = audioCtx.createGain();
        osc.type = kind === "alert" ? "triangle" : "sine";
        osc.frequency.setValueAtTime(freq, base + idx * 0.085);
        gain.gain.setValueAtTime(0.0001, base + idx * 0.085);
        gain.gain.exponentialRampToValueAtTime(0.09, base + idx * 0.085 + 0.02);
        gain.gain.exponentialRampToValueAtTime(0.0001, base + idx * 0.085 + 0.28);
        osc.connect(gain);
        gain.connect(audioCtx.destination);
        osc.start(base + idx * 0.085);
        osc.stop(base + idx * 0.085 + 0.3);
      });
    } catch {
      // Ignore Web Audio failures cleanly.
    }
  }

  function sendDesktopNotice(title, body) {
    try {
      if (typeof Notification !== "undefined" && Notification.permission === "granted" && document.hidden) {
        new Notification(title, { body });
      }
    } catch {
      // Ignore desktop notification failures.
    }
  }

  function evaluateAlerts(data) {
    const totals = data.alertTotals ?? data.report?.totals;
    const latestError = [...(data.logs ?? [])].reverse().find((r) => r.level === "error");
    const lastErrorKey = latestError ? `${latestError.time}|${latestError.text}` : "";
    const curOnline = Boolean(data.appOnline);

    if (!alertBaseline) {
      alertBaseline = {
        totalRadiant: totals ? (totals.radiant_catches ?? 0) : 0,
        totalGold: totals ? (totals.gold_rarity_catches ?? 0) : 0,
        hasTotals: Boolean(totals),
        appOnline: curOnline,
        lastErrorKey,
      };
      return;
    }

    if (totals && !alertBaseline.hasTotals) {
      alertBaseline.totalRadiant = totals.radiant_catches ?? 0;
      alertBaseline.totalGold = totals.gold_rarity_catches ?? 0;
      alertBaseline.hasTotals = true;
    }

    if (alertsEnabled) {
      if (totals) {
        const nextRadiant = totals.radiant_catches ?? 0;
        const nextGold = totals.gold_rarity_catches ?? 0;
        if (nextRadiant > alertBaseline.totalRadiant) {
          playChime("radiant");
          showToast("✦ 捕获焕彩鱼种！");
          sendDesktopNotice("星布谷地 · 焕彩出货！", "刚刚捕获了稀有焕彩鱼种");
        } else if (nextGold > alertBaseline.totalGold) {
          playChime("gold");
          showToast("★ 捕获金色鱼种！");
          sendDesktopNotice("星布谷地 · 金色出货！", "刚刚捕获了金色稀有鱼种");
        }
      }
      if ((alertBaseline.appOnline && !curOnline) || (lastErrorKey && lastErrorKey !== alertBaseline.lastErrorKey)) {
        playChime("alert");
        showToast("⚠ 检测到异常或同步离线");
        sendDesktopNotice("星布谷地 · 运行提醒", curOnline ? "实时日志出现错误条目" : "MaaPetit 同步已离线");
      }
    }

    if (totals) {
      alertBaseline.totalRadiant = totals.radiant_catches ?? 0;
      alertBaseline.totalGold = totals.gold_rarity_catches ?? 0;
    }
    alertBaseline.appOnline = curOnline;
    if (lastErrorKey) alertBaseline.lastErrorKey = lastErrorKey;
  }

  let retryFailures = 0;
  async function refresh() {
    clearTimeout(timer);
    pending?.abort();
    const active = new AbortController();
    pending = active;
    const query = new URLSearchParams();
    if (pickedDay) query.set("date", pickedDay);
    if (pickedMode) query.set("mode", pickedMode);
    if (reportKey) query.set("key", reportKey);
    if (logsTag) query.set("logsTag", logsTag);
    const deadline = setTimeout(() => active.abort(), 9000);
    try {
      const response = await fetch(`api/snapshot?${query}`, { cache: "no-store", signal: active.signal });
      if (active.signal.aborted || pending !== active) return;
      if (response.status === 401) {
        location.assign("login");
        return;
      }
      if (!response.ok) throw new Error(`HTTP ${response.status}`);
      const data = await response.json();
      if (active.signal.aborted || pending !== active) return;
      retryFailures = 0;
      if (data.viewer && window.dashboardSpaces?.accept(data.viewer) === false) return;
      dashboard.setAttribute("aria-busy", "false");
      text("calendar-date", `北京时间 ${data.calendarDate}`);
      renderConnection(data);
      recentSample = data.recent || null;
      if (data.report) {
        if ((data.report.filterMode ?? "") !== pickedMode) throw new Error("mode mismatch");
        report = data.report;
        renderReport(data.today, data.day);
        reportKey = data.key;
        byId("copy-report").disabled = false;
        byId("export-csv").disabled = false;
      } else {
        renderRecent();
      }
      if (!paused && Array.isArray(data.logs)) {
        logsTag = data.logsTag || "";
        const fingerprint = logsTag || JSON.stringify(data.logs);
        if (fingerprint !== logFingerprint) {
          liveRows = data.logs;
          logFingerprint = fingerprint;
          renderLogs();
        }
      }
      evaluateAlerts(data);
    } catch {
      if (pending === active) {
        dashboard.setAttribute("aria-busy", "false");
        retryFailures += 1;
        setStatus("正在自动重连", "offline");
        if (!report) text("selection-status", "正在重新获取看板数据");
      }
    } finally {
      clearTimeout(deadline);
      if (pending === active) {
        if (retryFailures && retryFailures <= 3) {
          timer = setTimeout(refresh, [450, 1000, 1800][retryFailures - 1]);
        } else {
          timer = setTimeout(refresh, 2800);
        }
      }
    }
  }

  // Mode and day are independent. A drill-down belongs to its original mode.
  for (const btn of modeFilters) {
    if (btn.dataset.modeFilter === pondMode) btn.prepend(createModeIcon(pondMode));
    btn.addEventListener("click", () => {
      const choice = btn.dataset.modeFilter;
      if (choice === pickedMode) return;
      pickedMode = choice;
      if (pickedSessionId !== "latest") pickedSessionId = null;
      focusedHour = heatSelection = null;
      showAllSessions = false;
      reportKey = "";
      syncRangeButtons();
      byId("copy-report").disabled = byId("export-csv").disabled = true;
      dashboard.setAttribute("aria-busy", "true");
      text("selection-status", choice ? "正在读取鱼塘河钓记录…" : "正在读取全部模式…");
      triggerSwapReveal();
      refresh();
    });
  }
  // Range, date & exit-task listeners
  for (const btn of rangeButtons) {
    btn.addEventListener("click", () => selectDay(btn.dataset.range ?? ""));
  }
  const exitTaskBtn = byId("exit-task-view");
  if (exitTaskBtn) {
    exitTaskBtn.addEventListener("click", () => selectDay(pickedDay));
  }

  // Species listeners
  byId("fish-search").addEventListener("input", renderFish);
  for (const btn of fishQualityButtons) {
    btn.addEventListener("click", () => setFishQuality(btn.dataset.quality ?? ""));
  }
  for (const btn of legendFilterButtons) {
    btn.addEventListener("click", () => setFishQuality(btn.dataset.quality ?? "", { scrollToSpecies: true }));
  }
  byId("fish-reset").addEventListener("click", () => {
    byId("fish-search").value = "";
    fishQuality = "";
    syncFishQualityUI();
    renderFish();
  });
  byId("sort-count").addEventListener("click", () => setFishSort("count"));
  byId("sort-rarity").addEventListener("click", () => setFishSort("rarity"));

  // Sessions sort & expand
  byId("sessions-sort-time").addEventListener("click", () => {
    sessionsSort = "time";
    byId("sessions-sort-time").setAttribute("aria-pressed", "true");
    byId("sessions-sort-rate").setAttribute("aria-pressed", "false");
    renderSessions(resolveActiveScope());
  });
  byId("sessions-sort-rate").addEventListener("click", () => {
    sessionsSort = "rate";
    byId("sessions-sort-time").setAttribute("aria-pressed", "false");
    byId("sessions-sort-rate").setAttribute("aria-pressed", "true");
    renderSessions(resolveActiveScope());
  });
  byId("sessions-more").addEventListener("click", () => {
    showAllSessions = !showAllSessions;
    renderSessions(resolveActiveScope());
  });

  // Live logs listeners
  byId("log-search").addEventListener("input", () => renderLogs(true));
  byId("log-compact").addEventListener("click", (event) => {
    compactLogs = !compactLogs;
    event.currentTarget.setAttribute("aria-pressed", String(compactLogs));
    text("log-compact-label", compactLogs ? "精简" : "完整");
    renderLogs(true);
    showToast(compactLogs ? "已切换为精简日志" : "已切换为完整原始日志");
  });
  for (const chip of quickLogChips) {
    chip.addEventListener("click", () => {
      const val = chip.dataset.quickLevel ?? "";
      quickLogFilter = val;
      if (val !== "warn_error" && val !== "catch_only" && val !== "pond") {
        selectedLogLevel = val;
        levelSelect.setValue(val);
      } else {
        selectedLogLevel = "";
        levelSelect.setValue("");
      }
      syncQuickLogChips();
      renderLogs(true);
    });
  }
  byId("copy-logs").addEventListener("click", async () => {
    if (!filteredLogs.length) {
      showToast("当前没有可复制的日志");
      return;
    }
    const textBody = filteredLogs.map((row) =>
      `[${timestamp(row.time, timeFmt)}] [${levels[row.level] ?? "信息"}] [${row.source}] ${row.text}`
    ).join("\n");
    const ok = await copyText(textBody);
    showToast(ok ? `已复制 ${formatCount(filteredLogs.length)} 条日志` : "复制失败，请手动选择");
  });
  logLatest.addEventListener("click", jumpToLatestLog);
  logScroll.addEventListener("scroll", () => {
    if (logScroll.clientHeight > 0) {
      stickToLatest = distanceFromLatestLog() < 48;
      updateLogLatest();
    }
  }, { passive: true });
  if (typeof ResizeObserver !== "undefined") {
    const logObserver = new ResizeObserver(() => {
      if (logScroll.clientHeight > 0 && stickToLatest) {
        jumpToLatestLog();
      }
    });
    logObserver.observe(logScroll);
  }
  byId("pause").addEventListener("click", (event) => {
    paused = !paused;
    event.currentTarget.setAttribute("aria-pressed", String(paused));
    text("pause-label", paused ? "继续" : "暂停");
    if (consoleDot) consoleDot.classList.toggle("paused", paused);
    const liveTag = byId("console-live-tag");
    if (liveTag) {
      liveTag.textContent = paused ? "已暂停" : "2.8 秒刷新";
      liveTag.classList.toggle("is-paused", paused);
    }
    renderLogs(true);
    if (!paused) refresh();
  });

  // Topbar alert bell, manual refresh & Hero copy/export
  const alertToggle = byId("alert-toggle");
  function syncAlertToggleUI() {
    if (!alertToggle) return;
    alertToggle.setAttribute("aria-pressed", String(alertsEnabled));
    alertToggle.setAttribute("aria-label", alertsEnabled ? "关闭稀有与异常提醒" : "开启稀有与异常提醒");
  }
  syncAlertToggleUI();
  if (alertToggle) {
    alertToggle.addEventListener("click", () => {
      alertsEnabled = !alertsEnabled;
      try {
        localStorage.setItem("xbgd_alerts", String(alertsEnabled));
      } catch {
        // Ignore storage errors.
      }
      syncAlertToggleUI();
      if (alertsEnabled) {
        playChime("confirm");
        if (typeof Notification !== "undefined" && Notification.permission === "default") {
          Notification.requestPermission().catch(() => {});
        }
        showToast("已开启稀有出货与异常提醒");
      } else {
        showToast("已静音稀有与异常提醒");
      }
    });
  }

  byId("refresh-now").addEventListener("click", (event) => {
    const btn = event.currentTarget;
    btn.classList.remove("is-spinning");
    void btn.offsetWidth;
    btn.classList.add("is-spinning");
    setTimeout(() => btn.classList.remove("is-spinning"), 700);
    reportKey = "";
    refresh();
    showToast("已刷新最新数据");
  });

  function csvCell(value) {
    const str = String(value ?? "");
    return /[",\r\n]/.test(str) ? `"${str.replace(/"/g, "\"\"")}"` : str;
  }

  function formatCsvRow(cells) {
    return cells.map(csvCell).join(",");
  }

  const exportCsvBtn = byId("export-csv");
  if (exportCsvBtn) {
    exportCsvBtn.addEventListener("click", () => {
      const scope = resolveActiveScope();
      if (!report || (!report.daily && !scope.session)) {
        showToast("暂无可导出的渔获数据");
        return;
      }
      const summary = scope.summary ?? {};
      const catches = summary.catches ?? 0;
      const lines = [
        formatCsvRow(["【渔获概览】", byId("selection-status")?.textContent || ""]),
        formatCsvRow(["统计范围", "上鱼数", "抛竿数", "效率(尾/小时)", "时长(秒)", "焕彩", "金色", "紫色"]),
        formatCsvRow([
          scope.isTask ? `单次任务(${modeName(scope.session?.mode)})` : (lastSelectedDay || "今日"),
          catches,
          summary.casts ?? 0,
          Number.isFinite(scope.catchesPerHour) ? hourlyNumber.format(scope.catchesPerHour) : "",
          summary.duration_secs ?? 0,
          summary.radiant_catches ?? 0,
          summary.gold_rarity_catches ?? 0,
          summary.purple_catches ?? 0,
        ]),
        "",
        formatCsvRow(["【鱼种排行】"]),
        formatCsvRow(["排名", "鱼种名称", "基础品质", "焕彩数", "数量", "占比"]),
      ];
      (scope.fish ?? []).forEach((item, idx) => {
        const qualityName = item.rarity === "gold" ? "金色" : (item.rarity === "purple" ? "紫色" : "常规");
        lines.push(formatCsvRow([
          idx + 1,
          item.name,
          qualityName,
          item.radiant ?? 0,
          item.count ?? 0,
          formatPercent(item.count ?? 0, catches),
        ]));
      });
      const sessions = scope.isTask
        ? (scope.session ? [scope.session] : [])
        : (report?.daily?.sessions ?? []);
      if (sessions.length) {
        lines.push("", formatCsvRow(["【钓鱼流水】"]), formatCsvRow(["开始时间", "模式", "时长(秒)", "上鱼", "抛竿", "效率(尾/小时)", "焕彩", "金", "紫", "状态", "鱼塘策略"]));
        for (const s of sessions) {
          lines.push(formatCsvRow([
            timestamp(s.startedAt, dayTimeFmt),
            modeName(s.mode),
            s.duration_secs ?? 0,
            s.catches ?? 0,
            s.casts ?? 0,
            Number.isFinite(hourlyRate(s)) ? hourlyNumber.format(hourlyRate(s)) : "",
            s.radiant_catches ?? 0,
            s.gold_rarity_catches ?? 0,
            s.purple_catches ?? 0,
            sessionStates[s.status] ?? (s.status || ""),
            pondStrategy(s),
          ]));
        }
      }
      const blob = new Blob([`\uFEFF${lines.join("\r\n")}`], { type: "text/csv;charset=utf-8;" });
      const url = URL.createObjectURL(blob);
      const link = document.createElement("a");
      const scopeTag = scope.isTask ? "task" : (lastSelectedDay || "today");
      link.href = url;
      link.download = `xbgd-fishing-${report.filterMode ? "pond-" : ""}${scopeTag}.csv`;
      document.body.append(link);
      link.click();
      link.remove();
      setTimeout(() => URL.revokeObjectURL(url), 1000);
      showToast("已导出 CSV 报表");
    });
  }

  byId("copy-report").addEventListener("click", async (event) => {
    const scope = resolveActiveScope();
    if (!report || (!report.daily && !scope.session)) {
      showToast("暂无可复制的日报数据");
      return;
    }
    const btn = event.currentTarget;
    const labelSpan = btn.querySelector("span");
    const summary = scope.summary ?? {};
    const catches = summary.catches ?? 0;
    const casts = summary.casts ?? 0;
    const rate = casts ? `${number.format(Math.round((catches * 1000) / casts) / 10)}%` : "—";
    const topFish = (scope.fish ?? []).slice(0, 5)
      .map((item, idx) => `${idx + 1}. ${item.name}×${formatCount(item.count)}`)
      .join("、");
    const lines = [
      scope.isTask ? "【星布谷地 · 单次任务统计】" : "【星布谷地 · 渔获日报】",
      byId("selection-status").textContent,
      `上鱼：${formatCount(catches)} 尾 | 抛竿：${formatCount(casts)} 次 | 上鱼率：${rate}`,
      `效率：${formatHourly(scope.catchesPerHour)} 尾/小时 | 时长：${formatDuration(summary.duration_secs)}`,
      `稀有：焕彩 ${formatCount(summary.radiant_catches)} · 金 ${formatCount(summary.gold_rarity_catches)} · 紫 ${formatCount(summary.purple_catches)}`,
    ];
    if (topFish) lines.push(`热门鱼种：${topFish}`);
    const ok = await copyText(lines.join("\n"));
    if (ok) {
      btn.classList.add("is-copied");
      if (labelSpan) labelSpan.textContent = "已复制 ✓";
      setTimeout(() => {
        btn.classList.remove("is-copied");
        if (labelSpan) labelSpan.textContent = "复制日报";
      }, 1600);
    }
    showToast(ok ? "渔获日报已复制到剪贴板" : "复制失败，请检查浏览器权限");
  });

  // Navigation keeps the report selection and the live log stream across views.
  const backToTop = byId("back-to-top");
  if (!reducedMotion.matches) {
    const reveal = new IntersectionObserver((entries) => {
      for (const entry of entries) {
        if (!entry.isIntersecting) continue;
        reveal.unobserve(entry.target);
        entry.target.animate(
          [{ opacity: .46, transform: "translateY(14px)" }, { opacity: 1, transform: "translateY(0)" }],
          { duration: 420, easing: "cubic-bezier(.22,1,.36,1)" },
        );
      }
    }, { rootMargin: "0px 0px 45px" });
    for (const panel of document.querySelectorAll(".report-view .panel")) reveal.observe(panel);
  }
  if (backToTop) {
    const updateTopButton = () => {
      const visible = String(window.scrollY > 320);
      if (backToTop.dataset.visible !== visible) backToTop.dataset.visible = visible;
    };
    updateTopButton();
    window.addEventListener("scroll", updateTopButton, { passive: true });
    backToTop.addEventListener("click", () => {
      window.scrollTo({ top: 0, behavior: reducedMotion.matches ? "instant" : "smooth" });
    });
  }

  for (const link of document.querySelectorAll("a[data-page]")) {
    link.addEventListener("click", (event) => {
      if (event.ctrlKey || event.metaKey || event.shiftKey || event.altKey) return;
      event.preventDefault();
      navigate(link.dataset.page);
    });
  }
  window.addEventListener("hashchange", () => {
    const hash = location.hash.slice(1);
    displayPage(hash, Object.hasOwn(pageTitles, hash));
  });
  for (const tab of mobileTabButtons) {
    tab.addEventListener("click", () => {
      if (tab.dataset.view === "live") {
        setMobileTab("live");
        window.scrollTo({ top: 0, behavior: "instant" });
        jumpToLatestLog();
      } else {
        navigate(tab.dataset.view);
      }
    });
  }
  byId("current-detail").addEventListener("click", () => selectDay("task"));
  for (const button of document.querySelectorAll("[data-chart]")) {
    button.addEventListener("click", () => {
      chartScale = button.dataset.chart;
      for (const option of document.querySelectorAll("[data-chart]")) {
        option.setAttribute("aria-pressed", String(option === button));
      }
      if (report) renderAnalysis(resolveActiveScope());
    });
  }
  for (const direction of ["prev", "next"]) {
    byId(direction + "-month").addEventListener("click", () => {
      if (!report) return;
      const base = (calendarMonth || lastToday.slice(0, 7)) + "-01";
      calendarMonth = shiftGameDay(base, direction === "prev" ? -1 : 32).slice(0, 7);
      renderCalendar();
    });
  }
  const profitForm = byId("profit-form");
  fillIncomeForm();
  profitForm.elements.tier.addEventListener("change", updateCustomTier);
  profitForm.addEventListener("submit", (event) => {
    event.preventDefault();
    const input = Object.fromEntries(new FormData(profitForm));
    if (!(Number(input.one) + Number(input.two) + Number(input.three))) {
      showToast("至少设置一个大于零的星级权重");
      return;
    }
    saveIncomeSettings(input);
  });
  byId("reset-profit").addEventListener("click", (event) => {
    event.preventDefault();
    const top = window.scrollY;
    saveIncomeSettings({});
    // The custom multiplier can disappear and change the browser's scroll anchor.
    requestAnimationFrame(() => {
      if (currentPage === "income" && window.scrollY !== top) {
        window.scrollTo({ top, behavior: "instant" });
      }
    });
  });
  displayPage(location.hash.slice(1), false);

  document.addEventListener("visibilitychange", () => {
    if (!document.hidden) refresh();
  });
  window.addEventListener("online", () => {
    retryFailures = 0;
    refresh();
  });
  window.addEventListener("pageshow", (event) => {
    if (event.persisted) refresh();
  });

  setInterval(() => {
    updateConnectionTicker();
    updateCatchClock();
  }, 1000);
  refresh();
}
