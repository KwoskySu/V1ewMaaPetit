"use strict";

window.dashboardSpaces = (() => {
  const get = (id) => document.getElementById(id);
  const dialog = get("space-dialog");
  const feedback = get("space-feedback");
  const trigger = get("connection-pill");
  const input = get("space-secret");
  let active = "";
  let signature = "";
  let busy = false;
  let receivedAt = 0, serverTime = 0, currentKey = null, leaving = false;
  let clocks = [];
  function countdown(key, now) {
    const text = key.timeText || "";
    if (key.expiresAt == null) return (text || "长期有效").replaceAll("{剩余}", "长期有效");
    const left = Math.max(0, Math.ceil((key.expiresAt - now) / 1000));
    if (!left) return "已到期";
    const pad = n => String(n).padStart(2,"0");
    const amount = (left >= 86400 ? Math.floor(left / 86400) + " 天 " : "") +
      pad(Math.floor(left % 86400 / 3600)) + ":" + pad(Math.floor(left % 3600 / 60)) + ":" + pad(left % 60);
    return text.includes("{剩余}") ? text.replaceAll("{剩余}", amount) : (text ? text + " · " : "") + "剩余 " + amount;
  }
  function tick() {
    if (!currentKey || leaving) return;
    const now = serverTime + Math.max(0,Date.now() - receivedAt);
    if (currentKey.expiresAt != null && now >= currentKey.expiresAt) {
      leaving = true;
      document.body.replaceChildren();
      location.replace("./");
      return;
    }
    get("key-time-text").textContent = countdown(currentKey,now);
    for (const [key, label] of clocks) label.textContent = countdown(key,now);
  }
  setInterval(tick, 1000);
  window.addEventListener("pageshow", tick);
  document.addEventListener("visibilitychange", tick);

  function accept(viewer) {
    // A space switch in any tab must also clear the previous report, pending alerts and paused logs.
    if (active && active !== viewer.activeKeyId) {
      location.reload();
      return false;
    }
    active = viewer.activeKeyId;
    receivedAt = Date.now();
    serverTime = viewer.serverTime || receivedAt;
    currentKey = viewer.keys.find(k => k.keyId === active);
    if (!currentKey) { location.replace("login"); return false; }
    get("key-lifetime").hidden = false;
    get("key-kind-label").textContent = currentKey.keyType === "trial" ? "试用秘钥" : "常用秘钥";
    tick();
    const next = JSON.stringify([active, viewer.keys]);
    if (signature === next) return true;
    signature = next;
    clocks = [];
    const list = document.createDocumentFragment();
    for (const key of viewer.keys) {
      const current = key.keyId === active;
      if (current) {
        get("space-name").textContent = key.label;
        trigger.title = key.label + " · 切换或添加秘钥";
        trigger.setAttribute("aria-label", "切换秘钥，当前为" + key.label);
      }
      const item = document.createElement("div");
      item.className = "space-item";
      const choose = document.createElement("button");
      choose.type = "button";
      choose.textContent = (current ? "✦ " : "") + key.label;
      const time = document.createElement("small");
      time.className = "space-remaining";
      time.textContent = countdown(key,serverTime);
      clocks.push([key,time]);
      choose.append(time);
      choose.disabled = current;
      choose.addEventListener("click", () => change("switch", { keyId: key.keyId }));
      const remove = document.createElement("button");
      remove.className = "chip-btn";
      remove.type = "button";
      remove.textContent = "移除";
      remove.setAttribute("aria-label", "移除 " + key.label);
      remove.addEventListener("click", () => {
        if (confirm("从本次登录移除「" + key.label + "」？历史数据不会删除。")) change("remove", { keyId: key.keyId });
      });
      item.append(choose, remove);
      list.append(item);
    }
    get("space-list").replaceChildren(list);
    return true;
  }

  async function change(action, data) {
    if (busy) return;
    busy = true;
    feedback.hidden = false;
    feedback.textContent = "";
    try {
      const response = await fetch("api/viewer/" + action, {
        method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify(data),
      });
      const result = await response.json();
      if (!response.ok) {
        if (result.error === "login_required") return location.replace("login");
        feedback.textContent = response.status === 429 ? "尝试过于频繁，请稍后再试。" :
          "秘钥无效、已过期或不具备查看权限。";
        return;
      }
      input.value = "";
      if (!result.activeKeyId) return location.replace("login");
      if (accept(result) && action !== "remove") dialog.close();
    } catch {
      feedback.textContent = "暂时无法连接服务器，请稍后重试。";
    } finally {
      busy = false;
    }
  }

  trigger.addEventListener("click", () => dialog.showModal());
  get("space-close").addEventListener("click", () => dialog.close());
  dialog.addEventListener("close", () => {
    input.value = "";
    feedback.textContent = "";
  });
  window.mountKeyGate(get("space-form"), input, feedback, result => {
    if (accept(result)) dialog.close();
  });
  return { accept };
})();
