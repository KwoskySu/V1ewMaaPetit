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

  function render() {
    const q = get("admin-filter").value.trim().toLowerCase();
    const fragment = document.createDocumentFragment();
    let online = 0;
    for (const k of items) {
      const expired = k.expiresAt != null && k.expiresAt <= Date.now();
      const available = k.enabled && !expired;
      if (available && k.online) online++;
      const trial = k.keyType === "trial";
      const pending = trial && !k.claimedAt;
      const phase = pending ? "待领取" : trial && !k.trialStartedAt ? "待首次登录" : trial ? "试用" : "常用";
      if (![k.label, k.notes, k.keyPrefix, k.deviceName, phase, trial ? "试用" : "常用"].join(" ").toLowerCase().includes(q)) continue;
      const row = node("article", null, "key-row glass-pane");
      const heading = node("div", null, "window-head");
      const state = !k.enabled ? "已禁用" : expired ? "已过期" : k.running ? "挂机中" : k.online ? "在线" : "离线";
      const badge = node("span", state, "status");
      badge.dataset.tone = available && k.online ? "online" : available ? "idle" : "offline";
      heading.append(node("h3", k.label), badge);
      const id = node("div", null, "key-badges");
      id.append(node("code", k.keyPrefix));
      id.append(node("span", phase + (trial ? " · " + k.trialMinutes + " 分钟" : "")));
      if (!pending) id.append(node("span", k.passwordSet ? "已设二次密码" : "待设置二次密码"));
      if (k.keyId === "default") id.append(node("span", "默认"));
      if (k.canView) id.append(node("span", "查看"));
      if (k.canSync) id.append(node("span", "上报"));
      if (!k.canSync && !k.canView) id.append(node("span", "无权限"));
      const data = node("dl", null, "key-facts");
      for (const [title, value] of [
        ["累计渔获", number.format(k.totalCatches) + " 尾"], ["最近设备", k.deviceName || "尚未标记"],
        ["最后同步", stamp(k.lastSyncAt)], ["最近访问", stamp(k.lastSeenAt)],
        ...(trial ? [["领取时间", stamp(k.claimedAt)], ["开始时间", stamp(k.trialStartedAt)]] : []),
        ["有效期至", k.expiresAt == null ? (trial ? "首次登录后计时" : "长期有效") : stamp(k.expiresAt)],
        ["显示文案", k.timeText || "自动"], ["备注", k.notes || "—"],
      ]) data.append(node("dt", title), node("dd", value));
      const tools = node("div", null, "key-actions");
      tools.append(button("编辑", () => edit("update", k)));
      if (!pending) tools.append(button("轮换", () => edit("rotate", k)));
      if (k.passwordSet) tools.append(button("重置二次密码", async event => {
        if (!confirm("重置「" + k.label + "」的二次密码？当前登录将全部失效，下次由持有秘钥的人重新设置。试用计时与数据不会重置。")) return;
        event.currentTarget.disabled = true;
        try {
          await api("keys/" + k.keyId + "/reset-password", {confirm:k.keyId});
          await load();
        } catch (ex) { get("admin-notice").textContent = ex.message; render(); }
      }));
      tools.append(
        button(k.enabled ? "禁用" : "启用", async (event) => {
          if (k.enabled && !confirm("禁用「" + k.label + "」会中止查看和上报。确定继续？")) return;
          event.currentTarget.disabled = true;
          try {
            await api("keys/" + k.keyId + "/update", { enabled: !k.enabled });
            await load();
          } catch (ex) {
            get("admin-notice").textContent = ex.message;
            render();
          }
        }));
      if (k.keyId !== "default") {
        tools.append(button("删除", () => {
          deleting = k;
          get("delete-name").textContent = k.label + " · " + k.keyPrefix;
          get("delete-form").reset();
          get("delete-error").textContent = "";
          get("delete-key").showModal();
        }, "chip-btn danger"));
      }
      row.append(heading, id, data, tools);
      fragment.append(row);
    }
    if (!fragment.childNodes.length) fragment.append(node("p", "没有匹配的空间", "empty"));
    get("admin-rows").replaceChildren(fragment);
    const stock = items.filter(k => k.keyType === "trial" && !k.claimedAt && k.enabled && k.canView).length;
    get("admin-stats").textContent = items.length + " 个空间 · " + online + " 个在线 · 可领取 " + stock + " 份";
  }
  async function load() {
    const current = ++listRequest;
    try {
      const result = await api("keys");
      if (current !== listRequest) return;
      items = result.keys;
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
    try {
      const result = await api("generate", { kind: kind.value, length: Number(length.value) });
      if (current !== draftRequest) return;
      draft.value = result.secret;
      get("save-key").disabled = false;
    } catch (ex) {
      if (current === draftRequest) get("editor-error").textContent = ex.message;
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
    if (custom) return;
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
    get("trial-help").textContent = create ?
      "每个名额对应独立空账本。领取时生成 24 位高强度秘钥。首次登录开始计时，发出后不重复分配。" :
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
    fields.keyType.value = item?.keyType || initialType;
    get("key-fields").disabled = get("key-fields").hidden = rotating;
    get("generator").disabled = get("generator").hidden = updating;
    get("save-key").disabled = false;
    get("editor-error").textContent = "";
    get("editor-title").textContent = rotating ? "轮换 · " + item.label : updating ? "编辑空间" : "新建秘钥";
    get("save-key").textContent = rotating ? "确认轮换" : updating ? "保存修改" : "确认新建";
    get("key-warning").textContent = rotating ?
      "轮换会使旧秘钥和登录会话失效，新秘钥需首次设密。保留历史数据和试用计时。" + (item.keyId === "default" ? "原版查看口令及上报令牌仍可用。" : "") :
      "建议使用高强度秘钥。短数字更容易被猜中。";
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
      if (result.secret) {
        get("secret-once").textContent = result.secret;
        get("reveal-label").textContent = result.key.label;
        get("copy-state").textContent = "";
        get("reveal-key").showModal();
      }
      await load();
      if (result.created) get("admin-notice").textContent = "已添加 " + result.created + " 份试用名额。";
    } catch (ex) {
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
  get("admin-filter").addEventListener("input", render);
  get("reload-keys").addEventListener("click", load);
  setInterval(() => {
    if (!document.hidden && !document.querySelector("dialog[open]") && !get("admin-rows").contains(document.activeElement)) load();
  }, 15000);
  load();
})();
