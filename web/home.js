"use strict";

(() => {
  const display = document.getElementById("home-host");
  const toast = document.getElementById("home-toast");
  const server = location.origin + "/fishing";
  display.textContent = server.slice(location.protocol.length + 2);
  let toastTimer;
  function message(value) {
    clearTimeout(toastTimer);
    toast.textContent = value;
    toast.dataset.visible = "true";
    toastTimer = setTimeout(() => { toast.dataset.visible = "false"; }, 2700);
  }
  document.getElementById("copy-site").addEventListener("click", async () => {
    try {
      await navigator.clipboard.writeText(server);
      message("服务器地址已复制");
    } catch {
      display.textContent = server;
      const range = document.createRange();
      range.selectNodeContents(display);
      const selection = getSelection();
      selection.removeAllRanges();
      selection.addRange(range);
      message("已选中服务器地址，请手动复制");
    }
  });
  async function enableQR() {
    const response = await fetch("/fishing/api/download-qr", {cache:"no-store"});
    if (!response.ok) return;
    const {matrix} = await response.json();
    if (!Array.isArray(matrix) || !matrix.length || matrix.length > 185 ||
        !matrix.every(line => typeof line === "string" && line.length === matrix.length && /^[01]+$/.test(line))) return;
    const canvas = document.getElementById("apk-code");
    const width = matrix.length;
    const scale = 6;
    canvas.width = canvas.height = width * scale;
    const ctx = canvas.getContext("2d");
    ctx.fillStyle = "#fff";
    ctx.fillRect(0, 0, canvas.width, canvas.height);
    ctx.fillStyle = "#0f1730";
    for (let i = 0; i < width * width; i++) {
      if (matrix[Math.floor(i / width)][i % width] === "1") {
        ctx.fillRect((i % width) * scale, Math.floor(i / width) * scale, scale, scale);
      }
    }
    const dialog = document.getElementById("qr-dialog");
    const show = document.getElementById("show-qr");
    show.hidden = false;
    show.addEventListener("click", () => dialog.showModal());
    document.getElementById("qr-close").addEventListener("click", () => dialog.close());
  }
  async function loadDownloads() {
    const files = {};
    for (const link of document.querySelectorAll("a[download][data-sha256]")) {
      files[link.closest("[data-platform]").dataset.platform] = {
        filename: link.download, bytes: Number(link.dataset.bytes), sha256: link.dataset.sha256,
      };
    }
    // Support an older server or a locally served development page.
    if (!Object.keys(files).length) {
      const response = await fetch("/fishing/api/downloads", { cache: "no-store" });
      if (!response.ok) throw new Error();
      Object.assign(files, await response.json());
    }
    for (const card of document.querySelectorAll("[data-platform]")) {
      const file = files[card.dataset.platform];
      const link = card.querySelector("a[download]");
      if (!link) continue;
      if (!file || file.bytes <= 0 || file.filename !== link.download) {
        link.removeAttribute("href");
        link.setAttribute("aria-disabled", "true");
        link.textContent = "暂未提供下载";
        continue;
      }
      card.querySelector(".file-size").textContent = (file.bytes / 1048576).toFixed(1) + " MB";
      card.querySelector("code").textContent = file.sha256;
      card.querySelector(".checksum").hidden = false;
      if (card.dataset.platform === "android") enableQR().catch(() => {});
    }
  }
  loadDownloads().catch(() => message("文件详情暂时不可用，可直接点击下载"));
})();

(() => {
  const get = id => document.getElementById("trial-" + id);
  const dialog = get("dialog"), claim = get("claim"), status = get("message");
  let pending = false, timer = 0, generation = 0;
  async function request(path) {
    const r = await fetch("/fishing/api/trial/" + path, {
      method: "POST", credentials: "same-origin", cache: "no-store",
      headers: {"Content-Type": "application/json"}, body: "{}"
    });
    const result = await r.json();
    if (!r.ok && !["trial_empty", "trial_cooldown", "trial_cookie_required"].includes(result.error)) throw new Error();
    return result;
  }
  function show(info) {
    const wait = Math.max(0, Number(info.nextAt || 0) - info.serverTime);
    const due = Date.now() + wait;
    const issued = Boolean(info.secret);
    get("issued").hidden = !issued;
    claim.hidden = issued;
    claim.disabled = true;
    get("duration").textContent = info.trialMinutes ?
      (issued ? "领取成功 · " : "试用时长 · ") + info.trialMinutes + " 分钟" : "暂无可领取的试用秘钥";
    if (issued) {
      get("secret").textContent = info.secret;
      get("copy").focus();
      return;
    }
    if (info.error === "trial_cookie_required") {
      status.textContent = "请允许本站使用 Cookie，重新打开窗口后再领取。";
      return;
    }
    if (wait > 0) {
      const count = () => {
        const left = Math.ceil((due - Date.now()) / 1000);
        if (left <= 0) { clearInterval(timer); refresh(false); return; }
        status.textContent = "距下次可领取还有 " + Math.floor(left / 60) + " 分 " + String(left % 60).padStart(2, "0") + " 秒";
      };
      timer = setInterval(count, 1000);
      count();
    } else if (!info.available) {
      status.textContent = "试用名额已领完，请联系本站管理员补充。";
    } else {
      claim.disabled = false;
    }
  }
  async function refresh(take) {
    if (pending) return;
    const requestId = ++generation;
    pending = claim.disabled = true;
    get("close").disabled = take;
    status.textContent = take ? "正在领取…" : "";
    clearInterval(timer);
    try {
      const result = await request(take ? "claim" : "status");
      if (dialog.open && requestId === generation) {
        status.textContent = "";
        show(result);
      }
    } catch {
      status.textContent = "暂时无法连接，请关闭窗口后重试。";
    } finally {
      if (requestId === generation) pending = get("close").disabled = false;
    }
  }
  get("open").addEventListener("click", () => {
    dialog.showModal();
    refresh(false);
  });
  get("close").addEventListener("click", () => dialog.close());
  dialog.addEventListener("cancel", e => { if (get("close").disabled) e.preventDefault(); });
  dialog.addEventListener("close", () => {
    generation++;
    clearInterval(timer);
    pending = get("close").disabled = claim.hidden = false;
    get("issued").hidden = claim.disabled = true;
    get("secret").textContent = status.textContent = "";
    get("duration").textContent = "正在查询试用名额…";
  });
  claim.addEventListener("click", () => refresh(true));
  async function copy(use) {
    try {
      await navigator.clipboard.writeText(get("secret").textContent);
      status.textContent = "已复制，请妥善保存。";
      if (use) { dialog.close(); location.assign("/fishing/login"); }
    } catch {
      status.textContent = "请长按或选中上方秘钥手动复制，再打开网页登录入口。";
    }
  }
  get("copy").addEventListener("click", () => copy(false));
  get("use").addEventListener("click", () => copy(true));
  if (location.hash === "#trial") {
    history.replaceState(null, "", location.pathname);
    get("open").click();
  }
  window.addEventListener("pagehide", () => { if (dialog.open) dialog.close(); });
})();
