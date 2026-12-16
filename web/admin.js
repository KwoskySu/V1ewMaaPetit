"use strict";

(() => {
  const get = (id) => document.getElementById(id);
  const editor = get("key-editor");
  const form = get("key-form");
  const fields = form.elements;
  const kind = get("key-kind");
  const length = get("key-length");
  const draft = get("draft-secret");
  const errors = {
    invalid_duration: "请填写试用时长（整分钟）。", invalid_quantity: "每次可添加 1–50 个试用名额。",
    invalid_timeText: "显示文案不能超过 64 个字符。", trial_view_required: "试用秘钥需要开启查看权限。",
    invalid_type:"已有空间不能改变秘钥类型。", trial_unissued:"未领取的试用名额不需要轮换。",
    duplicate_secret: "该秘钥已被使用，请换一个。",
    invalid_secret: "秘钥仅允许 6–64 位英文字母或数字。",
    invalid_length: "请输入所选方式允许的位数。",
    invalid_label: "请填写空间名称。", invalid_expiry: "请检查有效期。",
    invalid_permissions: "请检查权限。", default_protected: "不能删除默认空间。",
    rate_limited: "请稍后再试。", unknown_key: "这个空间已经不存在，请刷新列表。",
  };
  const dateFormat = new Intl.DateTimeFormat("zh-CN", {
    timeZone: "Asia/Shanghai", year: "numeric", month: "2-digit", day: "2-digit",
    hour: "2-digit", minute: "2-digit", second: "2-digit", hourCycle: "h23",
  });
  const stamp = (v) => v == null ? "—" : dateFormat.format(v);
  const number = new Intl.NumberFormat("zh-CN");
  let items = [];
  let editing, action, deleting;
  let draftRequest = 0;
  let listRequest = 0;
  let saving = false;

  function node(tag, text, cls) {
    const el = document.createElement(tag);
    if (cls) el.className = cls;
    if (text != null) el.textContent = text;
    return el;
  }
  function button(label, fn, cls = "chip-btn") {
    const el = node("button", label, cls);
    el.type = "button";
    el.addEventListener("click", fn);
    return el;
  }
  async function api(path, body) {
    const response = await fetch("api/admin/" + path, {
      method: body ? "POST" : "GET", cache: "no-store",
      headers: { "Content-Type": "application/json" }, body: body ? JSON.stringify(body) : undefined,
    });
    if (response.status === 401) {
      location.replace("admin/login");
      throw new Error("管理登录已过期。");
    }
    const result = await response.json();
    if (!response.ok) throw new Error(errors[result.error] || "操作失败，请检查输入后重试。");
    return result;
  }

  const panel = get("key-details");
  const pageSize = 20;
  let tab = "all", page = 0, clockOffset = 0;
  const shortDate = new Intl.DateTimeFormat("zh-CN", {
    timeZone: "Asia/Shanghai", year: "numeric", month: "2-digit", day: "2-digit",
  });
  const isTrial = k => k.keyType === "trial";
  const pending = k => isTrial(k) && !k.claimedAt;
  const expired = k => k.expiresAt != null && k.expiresAt <= Date.now() + clockOffset;
  const valid = k => k.enabled && !expired(k);
  const stock = k => pending(k) && valid(k) && k.canView;
  const rights = k => k.canView ? (k.canSync ? "查看和上报" : "仅查看") : k.canSync ? "仅上报" : "无权限";
  function state(k) {
    if (!k.enabled) return "已禁用";
    if (expired(k)) return "已过期";
    if (pending(k)) return "待领取";
    if (isTrial(k) && !k.trialStartedAt) return "待登录";
    if (k.online) return k.running ? "钓鱼中" : "待机中";
    if (!k.lastSyncAt && !k.lastSeenAt) return "未使用";
    return k.canSync ? "离线" : "可使用";
  }
  function expiry(k, precise=false) {
    if (k.expiresAt != null) {
      if (precise) return stamp(k.expiresAt);
      const date = new Date(k.expiresAt + 8 * 3600000);
      return shortDate.format(k.expiresAt) + " " + date.toISOString().slice(11, 16);
    }
    return isTrial(k) ? "登录后 " + k.trialMinutes + " 分钟" : "长期有效";
  }
  async function changeState(k, event) {
    if (k.enabled && !confirm("禁用「" + k.label + "」？当前登录会失效，历史数据保留。")) return;
    event.currentTarget.disabled = true;
    try {
      await api("keys/" + k.keyId + "/update", {enabled: !k.enabled});
      await load();
    } catch (ex) {
      get("admin-notice").textContent = ex.message;
      render();
    }
  }
  function details(k) {
    get("detail-title").textContent = k.label;
    get("detail-error").textContent = "";
    const facts = get("detail-facts");
    facts.replaceChildren();
    const rows = [
      ["秘钥", pending(k) ? "领取时生成" : k.keyPrefix],
      ["类型", isTrial(k) ? "试用 · " + k.trialMinutes + " 分钟" : "常用"],
      ["状态", state(k)], ["数据权限", rights(k)], ["有效期", expiry(k, true)],
      ...(!pending(k) ? [["二次密码", k.passwordSet ? "已设置" : "未设置"]] : []),
      ["累计渔获", number.format(k.totalCatches) + " 尾"],
      ["最近设备", k.deviceName], ["最后同步", stamp(k.lastSyncAt)], ["最近访问", stamp(k.lastSeenAt)],
      ...(isTrial(k) ? [["领取时间", stamp(k.claimedAt)], ["首次登录", stamp(k.trialStartedAt)]] : []),
      ["显示文案", k.timeText], ["备注", k.notes],
    ];
    for (const [key, value] of rows) {
      if (value && value !== "—") facts.append(node("dt", key), node("dd", value));
    }
    const actions = get("detail-actions");
    actions.replaceChildren();
    if (!pending(k)) actions.append(button("更换秘钥", () => { panel.close(); edit("rotate", k); }));
    if (k.passwordSet) actions.append(button("重置二次密码", async event => {
      if (!confirm("确定重置「" + k.label + "」？所有设备将退出，下一次登录需重新设置密码。历史和有效期保留。")) return;
      const trigger = event.currentTarget;
      trigger.disabled = true;
      try {
        await api("keys/" + k.keyId + "/reset-password", {confirm:k.keyId});
        panel.close();
        await load();
      } catch (ex) {
        trigger.disabled = false;
        get("detail-error").textContent = ex.message;
      }
    }));
    if (k.keyId !== "default") actions.append(button("删除", () => {
      panel.close();
      deleting = k;
      get("delete-name").textContent = k.label + (pending(k) ? " · 待领取" : " · " + k.keyPrefix);
      get("delete-form").reset();
      get("delete-error").textContent = "";
      get("delete-key").showModal();
    }, "chip-btn danger"));
    panel.showModal();
  }
  function render() {
    const q = get("admin-filter").value.trim().toLowerCase();
    const filters = {
      all: () => true, regular: k => !isTrial(k), trial: isTrial,
      stock, unavailable: k => !valid(k),
    };
    const matches = items.filter(k => filters[tab](k) &&
      [k.label, k.notes, k.keyPrefix, k.deviceName, state(k), rights(k), isTrial(k) ? "试用" : "常用"]
        .join(" ").toLowerCase().includes(q));
    const pages = Math.max(1, Math.ceil(matches.length / pageSize));
    page = Math.min(page, pages - 1);
    const fragment = document.createDocumentFragment();
    const start = page * pageSize;
    for (const k of matches.slice(start, start + pageSize)) {
      const row = node("article", null, "key-row");
      const identity = node("div", null, "key-name");
      const heading = node("h3", k.label);
      heading.title = k.label;
      const type = k.keyId === "default" ? "默认" : isTrial(k) ? "试用" : "常用";
      identity.append(heading, node("small", type + (pending(k) ? "" : " · " + k.keyPrefix)));
      const badge = node("span", state(k), "key-state");
      badge.dataset.tone = !valid(k) ? "off" : k.online ? "active" : pending(k) ? "ready" : "idle";
      const access = node("span", rights(k), "key-access");
      const until = node("span", expiry(k), "key-until");
      until.title = expiry(k, true);
      const count = node("span", pending(k) ? "—" : number.format(k.totalCatches) + " 尾", "key-total");
      const actions = node("div", null, "key-actions");
      actions.append(
        button("编辑", () => edit("update", k)),
        button(k.enabled ? "禁用" : "启用", e => changeState(k, e)),
        button("更多", () => details(k))
      );
      actions.setAttribute("aria-label", k.label + " 的操作");
      row.append(identity, badge, access, until, count, actions);
      fragment.append(row);
    }
    if (!matches.length) fragment.append(node("p", items.length ? "没有匹配的秘钥" : "还没有秘钥。点「新建秘钥」开始。", "empty"));
    get("admin-rows").replaceChildren(fragment);
    get("key-pages").hidden = pages <= 1;
    get("page-summary").textContent = "共 " + matches.length + " 条 · 第 " + (page+1) + " / " + pages + " 页";
    get("page-before").disabled = page === 0;
    get("page-after").disabled = page+1 >= pages;
    const online = items.filter(k => valid(k) && k.online).length;
    get("admin-stats").textContent = "共 " + items.length + " 把 · " + online + " 在线 · " + items.filter(stock).length + " 份试用可领";
    for (const btn of document.querySelectorAll("[data-group]")) btn.setAttribute("aria-pressed", String(btn.dataset.group === tab));
  }
  for (const btn of document.querySelectorAll("[data-group]")) btn.addEventListener("click", () => {
    tab = btn.dataset.group; page = 0; render();
  });
  function flip(delta) {
    page = Math.max(0, page + delta); render();
    get("keys-heading").scrollIntoView({block:"start"});
  }
  get("page-before").addEventListener("click", () => flip(-1));
  get("page-after").addEventListener("click", () => flip(1));
  async function load() {
    const current = ++listRequest;
    try {
      const result = await api("keys");
      if (current !== listRequest) return;
      items = result.keys;
      clockOffset = result.serverTime ? result.serverTime - Date.now() : 0;
      get("admin-notice").textContent = "";
      render();
    } catch (ex) {
      get("admin-notice").textContent = ex.message;
    }
  }

  async function roll() {
    const current = ++draftRequest;
    draft.value = "";
    get("editor-error").textContent = "";
    get("save-key").disabled = true;
    if (!length.checkValidity()) return;
    get("generator-label").textContent = length.value + " 位" + (kind.value === "digits" ? "随机数字" : "随机秘钥") + " · 更改";
    try {
      const result = await api("generate", { kind: kind.value, length: Number(length.value) });
      if (current !== draftRequest) return;
      draft.value = result.secret;
      get("save-key").disabled = false;
    } catch (ex) {
      if (current === draftRequest) {
        get("generator-options").open = true;
        get("editor-error").textContent = ex.message;
      }
    }
  }
  function setKind() {
    const custom = kind.value === "custom";
    const digits = kind.value === "digits";
    draftRequest++;
    get("length-row").hidden = length.disabled = custom;
    get("roll-key").hidden = custom;
    get("draft-label").textContent = custom ? "自定义秘钥" : "候选秘钥";
    draft.readOnly = !custom;
    draft.value = "";
    get("editor-error").textContent = "";
    get("save-key").disabled = false;
    if (custom) {
      get("generator-label").textContent = "自定义秘钥";
      draft.focus(); return;
    }
    length.min = digits ? "6" : "20";
    length.max = digits ? "32" : "24";
    length.value = digits ? "12" : "24";
    get("quick-lengths").replaceChildren(...(digits ? [8, 12, 16] : [20, 22, 24]).map(n =>
      button(n + " 位", () => { length.value = String(n); roll(); })));
    roll();
  }
  function syncType() {
    const trial = fields.keyType.value === "trial";
    const create = action === "create";
    get("fixed-expiry").hidden = fields.expires.disabled = trial;
    get("trial-settings").hidden = !trial;
    fields.trialMinutes.required = trial;
    fields.trialMinutes.disabled = !trial;
    get("stock-quantity").hidden = fields.quantity.disabled = !trial || !create;
    fields.quantity.required = trial && create;
    fields.keyType.disabled = !create;
    get("type-row").hidden = !create;
    if (create) get("editor-title").textContent = trial ? "添加试用名额" : "新建秘钥";
    get("trial-help").textContent = create ?
      "每次 1–50 份。领取时生成秘钥，首次登录后计时。" :
      "调整时长会以首次登录时间重新计算到期时间。重置二次密码不会延长试用。";
    if (create) {
      get("generator").hidden = get("generator").disabled = trial;
      if (trial) {
        draftRequest++;
        draft.value = "";
        get("save-key").disabled = false;
      } else setKind();
      get("save-key").textContent = trial ? "添加试用名额" : "确认新建";
    }
  }
  fields.keyType.addEventListener("change", syncType);
  function edit(type, item = null, initialType = "regular") {
    editing = item;
    action = type;
    const rotating = type === "rotate";
    const updating = type === "update";
    form.reset();
    get("extra-options").open = false;
    get("generator-options").open = rotating;
    if (initialType === "trial") fields.label.value = "试用";
    fields.keyType.value = item?.keyType || initialType;
    get("key-fields").disabled = get("key-fields").hidden = rotating;
    get("generator").disabled = get("generator").hidden = updating;
    get("save-key").disabled = false;
    get("editor-error").textContent = "";
    get("editor-title").textContent = rotating ? "更换秘钥 · " + item.label : updating ? "编辑秘钥" : "新建秘钥";
    get("save-key").textContent = rotating ? "确认更换" : updating ? "保存修改" : "确认新建";
    get("key-warning").textContent = rotating ?
      "旧秘钥将失效，所有设备需重新登录并设置二次密码。历史和有效期保留。" + (item.keyId === "default" ? "原版查看口令及上报令牌仍可用。" : "") :
      "";
    if (updating) {
      fields.label.value = item.label;
      fields.notes.value = item.notes;
      fields.timeText.value = item.timeText || "";
      fields.trialMinutes.value = item.trialMinutes || "";
      fields.view.checked = item.canView;
      fields.sync.checked = item.canSync;
      fields.enabled.checked = item.enabled;
      fields.expires.value = item.expiresAt == null ? "" :
        new Date(item.expiresAt + 8 * 3600000).toISOString().slice(0, 19);
    }
    if (rotating) setKind();
    else syncType();
    editor.showModal();
  }
  get("generator").addEventListener("invalid", () => { get("generator-options").open = true; }, true);
  kind.addEventListener("change", setKind);
  length.addEventListener("input", () => {
    draftRequest++;
    draft.value = "";
    get("save-key").disabled = true;
  });
  length.addEventListener("change", roll);
  get("roll-key").addEventListener("click", roll);
  form.addEventListener("submit", async event => {
    event.preventDefault();
    if (saving) return;
    const info = {};
    if (action !== "rotate") {
      const expiry = fields.expires.value;
      info.label = fields.label.value.trim();
      info.notes = fields.notes.value.trim();
      info.canView = fields.view.checked;
      info.canSync = fields.sync.checked;
      info.enabled = fields.enabled.checked;
      info.keyType = fields.keyType.value;
      info.timeText = fields.timeText.value.trim();
      if (info.keyType === "trial") {
        info.trialMinutes = Number(fields.trialMinutes.value);
        if (action === "create") info.quantity = Number(fields.quantity.value);
      } else info.expiresAt = expiry ? Date.parse(expiry + "+08:00") : null;
    }
    if (action !== "update" && info.keyType !== "trial") {
      info.secret = draft.value.trim();
      if (!/^[a-zA-Z0-9]{6,64}$/.test(info.secret)) {
        get("generator-options").open = true;
        get("editor-error").textContent = errors.invalid_secret;
        return;
      }
    }
    saving = get("save-key").disabled = true;
    try {
      const path = editing ? "keys/" + editing.keyId + "/" + action : "keys";
      const result = await api(path, info);
      saving = false;
      editor.close();
      if (action === "create") {
        page = 0; tab = info.keyType === "trial" ? "stock" : "regular";
        get("admin-filter").value = "";
      }
      if (result.secret) {
        get("secret-once").textContent = result.secret;
        get("reveal-label").textContent = result.key.label;
        get("copy-state").textContent = "";
        get("reveal-key").showModal();
      }
      await load();
      if (result.created) get("admin-notice").textContent = "已添加 " + result.created + " 份试用名额。";
    } catch (ex) {
      if (ex.message === errors.duplicate_secret || ex.message === errors.invalid_secret) get("generator-options").open = true;
      get("editor-error").textContent = ex.message;
    } finally {
      saving = get("save-key").disabled = false;
    }
  });
  get("copy-key").addEventListener("click", async () => {
    try {
      await navigator.clipboard.writeText(get("secret-once").textContent);
      get("copy-state").textContent = "已复制，请安全保存。";
    } catch {
      const range = document.createRange();
      range.selectNodeContents(get("secret-once"));
      const selection = window.getSelection();
      selection.removeAllRanges();
      selection.addRange(range);
      get("copy-state").textContent = "已选中秘钥，请手动复制。";
    }
  });
  get("delete-form").addEventListener("submit", async event => {
    event.preventDefault();
    const submit = event.currentTarget.querySelector("[type=submit]");
    submit.disabled = true;
    try {
      await api("keys/" + deleting.keyId + "/delete", { confirm: deleting.keyId });
      get("delete-key").close();
      await load();
    } catch (ex) {
      get("delete-error").textContent = ex.message;
    } finally {
      submit.disabled = false;
    }
  });
  editor.addEventListener("cancel", event => { if (saving) event.preventDefault(); });
  editor.addEventListener("close", () => { draftRequest++; draft.value = ""; });
  get("reveal-key").addEventListener("close", () => { get("secret-once").textContent = ""; });
  for (const close of document.querySelectorAll("[data-close]")) {
    close.addEventListener("click", () => { if (!saving) close.closest("dialog").close(); });
  }
  get("new-trial").addEventListener("click", () => edit("create", null, "trial"));
  get("new-key").addEventListener("click", () => edit("create"));
  get("admin-filter").addEventListener("input", () => { page = 0; render(); });
  get("reload-keys").addEventListener("click", load);
  setInterval(() => {
    if (!document.hidden && !document.querySelector("dialog[open]") && !get("admin-rows").contains(document.activeElement)) load();
  }, 15000);
  load();
})();
