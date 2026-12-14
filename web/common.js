"use strict";

const byId = (id) => document.getElementById(id);
const reducedMotion = matchMedia("(prefers-reduced-motion: reduce)");

function applyTheme(theme) {
  const next = theme === "dark" ? "dark" : "light";
  document.documentElement.dataset.theme = next;
  document.querySelector('meta[name="theme-color"]')?.setAttribute("content", next === "dark" ? "#0f1730" : "#f6f2e7");
  const toggle = byId("theme-toggle");
  if (toggle) {
    const isDark = next === "dark";
    toggle.setAttribute("aria-pressed", String(isDark));
    toggle.setAttribute("aria-label", isDark ? "切换浅色模式" : "切换深色模式");
  }
}

function initTheme() {
  let saved = null;
  try {
    saved = localStorage.getItem("xbgd_theme_v2");
  } catch {
    saved = null;
  }
  applyTheme(saved || "dark");
  const toggle = byId("theme-toggle");
  if (toggle) {
    document.addEventListener("keydown", (event) => {
      if (event.key.toLowerCase() !== "t" || event.ctrlKey || event.metaKey || event.altKey || event.repeat) return;
      if (event.target.matches("input, textarea, select") || event.target.isContentEditable) return;
      event.preventDefault();
      toggle.click();
    });
    toggle.addEventListener("click", () => {
      const next = document.documentElement.dataset.theme === "dark" ? "light" : "dark";
      applyTheme(next);
      try {
        localStorage.setItem("xbgd_theme_v2", next);
      } catch {
        // Ignore storage errors in private browsing.
      }
    });
  }
}

initTheme();

// The tide and its glints stay on a separate layer behind the original artwork.
function mountTide(canvas) {
  if (!canvas) return;
  const context = canvas.getContext("2d");
  if (!context) return;
  let visible = false;
  let frame = 0;
  let previous = 0;
  let phase = 0;
  let width = 0;
  let height = 0;
  const pointer = { x: 0, y: 0, targetX: 0, targetY: 0, pressure: 0, inside: false };

  function addStar(path, x, y, radius) {
    const w = radius * .8;
    path.moveTo(x, y - radius);
    path.quadraticCurveTo(x, y, x + w, y);
    path.quadraticCurveTo(x, y, x, y + radius);
    path.quadraticCurveTo(x, y, x - w, y);
    path.quadraticCurveTo(x, y, x, y - radius);
  }

  function paint() {
    context.clearRect(0, 0, width, height);
    const dark = document.documentElement.dataset.theme === "dark";
    const columns = Math.min(184, Math.ceil(width / 8));
    const rows = Math.min(30, Math.max(15, Math.round(height / 9)));
    const tide = new Path2D();
    const starlight = new Path2D();
    const starHalo = new Path2D();
    const coral = dark ? null : new Path2D();
    pointer.x += (pointer.targetX - pointer.x) * .22;
    pointer.y += (pointer.targetY - pointer.y) * .22;
    pointer.pressure += ((pointer.inside ? 1 : 0) - pointer.pressure) * .15;

    for (let row = 0; row <= rows; row++) {
      const depth = row / rows;
      const spacing = 1 + .8 * depth;
      for (let column = 0; column <= columns; column++) {
        const u = (column / columns - .5) * spacing + .5;
        if (u < 0 || u > 1) continue;
        const x = u * width;
        const wave = Math.sin(u * 9.5 - phase - depth * 2.8) * .16
          + Math.cos(u * 5.3 + phase * .72 + depth * 2.1) * .1;
        const baseline = height * (.35 + depth ** 1.55 * .72 + wave);
        const distance = Math.hypot(x - pointer.x, baseline - pointer.y);
        const influence = pointer.pressure * Math.max(0, 1 - distance / 200) ** 2;
        const y = baseline - influence * 58;
        // Stable per-point phases avoid flicker as the pointer lifts the swell.
        const seed = column * 137 + row * 29 + row * column * 3;
        const highlight = seed % 21 === 0;
        const size = .55 + depth * .88 + influence;
        if (highlight) {
          const pulse = reducedMotion.matches ? 1 : 1 + .32 * Math.sin(phase * 3.8 + seed * .07);
          const glint = Math.floor(seed / 21);
          if (glint % 6 === 0) {
            const starRadius = (2.4 + size * 1.9) * pulse;
            addStar(starlight, x, y, starRadius);
            const haloRadius = starRadius * 1.45;
            starHalo.moveTo(x + haloRadius, y);
            starHalo.arc(x, y, haloRadius, 0, Math.PI * 2);
          } else {
            const layer = coral && glint % 5 === 1 ? coral : starlight;
            const radius = size * 1.75 * pulse;
            layer.moveTo(x + radius, y);
            layer.arc(x, y, radius, 0, Math.PI * 2);
          }
        } else {
          tide.moveTo(x + size, y);
          tide.arc(x, y, size, 0, Math.PI * 2);
        }
      }
    }
    context.globalAlpha = dark ? .72 : .68;
    context.fillStyle = dark ? "#8cc6ff" : "#2c6a82";
    context.fill(tide);
    context.globalAlpha = dark ? .18 : .14;
    context.fillStyle = dark ? "#ffd978" : "#e5a429";
    context.fill(starHalo);
    context.globalAlpha = 1;
    context.fillStyle = dark ? "#ffd978" : "#e5a429";
    context.fill(starlight);
    if (coral) {
      context.fillStyle = "#dc7248";
      context.fill(coral);
    }
  }

  function tick(now) {
    if (now - previous >= 1000 / 48) {
      phase += Math.min(100, now - previous) * .00048;
      previous = now;
      paint();
    }
    frame = requestAnimationFrame(tick);
  }

  function setActive() {
    cancelAnimationFrame(frame);
    if (!visible || document.hidden || !width || !height) return;
    if (reducedMotion.matches) {
      pointer.inside = false;
      pointer.pressure = 0;
    }
    paint();
    if (!reducedMotion.matches) frame = requestAnimationFrame(tick);
  }
  new ResizeObserver(() => {
    width = canvas.clientWidth;
    height = canvas.clientHeight;
    const ratio = Math.min(devicePixelRatio || 1, 2);
    canvas.width = Math.round(width * ratio);
    canvas.height = Math.round(height * ratio);
    context.setTransform(ratio, 0, 0, ratio, 0, 0);
    setActive();
  }).observe(canvas);
  new IntersectionObserver(([entry]) => {
    visible = entry.isIntersecting;
    setActive();
  }).observe(canvas);
  const scene = canvas.parentElement;
  scene.addEventListener("pointermove", (event) => {
    if (reducedMotion.matches || event.pointerType !== "mouse") return;
    const rect = canvas.getBoundingClientRect();
    pointer.targetX = event.clientX - rect.left;
    pointer.targetY = event.clientY - rect.top;
    if (!pointer.inside) {
      pointer.x = pointer.targetX;
      pointer.y = pointer.targetY;
    }
    pointer.inside = true;
  });
  scene.addEventListener("pointerleave", () => { pointer.inside = false; });
  reducedMotion.addEventListener("change", setActive);
  document.addEventListener("visibilitychange", setActive);
  byId("theme-toggle")?.addEventListener("click", setActive);
}

mountTide(byId("tide-points"));

function mountSheen(selector) {
  if (!matchMedia("(hover: hover) and (pointer: fine)").matches) return;
  for (const card of document.querySelectorAll(selector)) {
    let raf = 0;
    let lastX = 50;
    let lastY = 50;
    card.addEventListener("pointermove", (event) => {
      if (reducedMotion.matches || event.pointerType !== "mouse") return;
      const rect = card.getBoundingClientRect();
      if (!rect.width || !rect.height) return;
      lastX = ((event.clientX - rect.left) / rect.width) * 100;
      lastY = ((event.clientY - rect.top) / rect.height) * 100;
      if (raf) return;
      raf = requestAnimationFrame(() => {
        raf = 0;
        card.style.setProperty("--sheen-x", `${lastX.toFixed(1)}%`);
        card.style.setProperty("--sheen-y", `${lastY.toFixed(1)}%`);
      });
    }, { passive: true });
  }
}

mountSheen(".hero-scene, .last-catch, .kpi-card, .login-card, .current-panel, .rarity-card, .income-panel");

// ==================== Login Page ====================
const loginError = byId("login-error");
if (loginError && new URLSearchParams(location.search).has("error")) {
  loginError.hidden = false;
}

const togglePassword = byId("toggle-password");
const passwordInput = byId("password");
if (togglePassword && passwordInput) {
  togglePassword.addEventListener("click", () => {
    const showing = passwordInput.type === "text";
    passwordInput.type = showing ? "password" : "text";
    togglePassword.setAttribute("aria-pressed", String(!showing));
    togglePassword.setAttribute("aria-label", showing ? "显示口令" : "隐藏口令");
  });
}

if (loginError && location.pathname.endsWith("/connect")) {
  // The app supplies only a short-lived one-use ticket in the fragment.
  const ticket = new URLSearchParams(location.hash.slice(1)).get("ticket");
  history.replaceState(null, "", "login");
  document.querySelector(".login-subtitle").textContent = "正在连接应用中的秘钥…";
  fetch("api/viewer/redeem", {
    method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify({ ticket }),
  }).then((response) => {
    if (!response.ok) throw new Error();
    location.replace("./");
  }).catch(() => {
    document.querySelector(".login-subtitle").textContent = "登录查看渔获、收益和实时日志";
    loginError.hidden = false;
    loginError.textContent = "直达凭证已失效，请从应用重新打开或输入秘钥。";
  });
}

// Both the login form and in-dashboard binding use the same two-step flow.
// The first response contains a step only, never a session or report.
window.mountKeyGate = function (form, input, error, complete) {
  const isLogin = form.id === "key-login";
  const submit = form.querySelector('button[type="submit"]');
  const keyLabel = form.querySelector("label");
  const keyGroup = input.closest(".password-field") || input;
  const title = isLogin ? byId("login-title") : null;
  const sub = isLogin ? document.querySelector(".login-subtitle") : null;
  const subtitle = sub?.textContent;
  const box = document.createElement("div");
  box.className = "secondary-fields";
  const hint = document.createElement("p");
  const back = document.createElement("button");
  back.className = "change-key";
  back.type = "button";
  back.textContent = "更换秘钥";
  function field(label, id) {
    const wrap = document.createElement("label");
    const control = document.createElement("input");
    control.id = id;
    control.type = "password";
    control.autocomplete = "new-password";
    control.maxLength = 128;
    control.spellcheck = false;
    control.setAttribute("aria-describedby", error.id);
    wrap.append(label, control);
    return [wrap, control];
  }
  const [passwordBox, password] = field("二次密码", input.id + "-secondary");
  const [againBox, again] = field("再次输入二次密码", input.id + "-confirmation");
  box.append(hint, passwordBox, againBox, back);
  keyGroup.after(box);
  let step = "", busy = false, generation = 0;
  const messages = {
    invalid_key:"秘钥无效或已轮换，请检查。", key_disabled:"该秘钥已禁用。", key_expired:"该秘钥已到期。",
    permission_denied:"该秘钥没有查看权限。", invalid_secondary:"二次密码错误，请重新输入。",
    password_format:"请输入 8–128 个字符，不能与秘钥相同。",
    password_mismatch:"两次密码不一致，请重新输入。",
    already_configured:"该秘钥已设置二次密码，请使用原密码登录。",
    setup_required:"该秘钥需要先设置二次密码。", password_required:"请输入二次密码。",
    rate_limited:"尝试过于频繁，请一分钟后再试。", reauth_required:"授权发生变化，请重新登录。",
  };
  function tell(text) {
    error.textContent = text;
    error.hidden = !text;
  }
  function display(next, focus = true) {
    step = next;
    const setup = step === "setup";
    box.hidden = !step;
    keyLabel.hidden = keyGroup.hidden = Boolean(step);
    password.required = Boolean(step);
    password.disabled = !step;
    password.autocomplete = setup ? "new-password" : "current-password";
    againBox.hidden = again.disabled = !setup;
    again.required = setup;
    password.value = again.value = "";
    if (title) title.textContent = !step ? "渔获看板" : setup ? "设置二次密码" : "验证二次密码";
    if (sub) sub.textContent = !step ? subtitle : setup ?
      "首次使用，请由本人设置并妥善保管。试用时长从登录成功开始。" : "请输入首次使用该秘钥时设置的密码。";
    hint.textContent = setup ? "使用 8–128 个字符，与秘钥不同。" : isLogin ? "" : "输入该秘钥的二次密码。";
    submit.firstChild.nodeValue = !step ? "下一步" :
      (setup ? "设置并" : "") + (isLogin ? "登录" : "切换空间");
    tell("");
    if (focus) (step ? password : input).focus();
  }
  function reset() {
    generation++;
    busy = submit.disabled = back.disabled = false;
    input.value = "";
    input.type = "password";
    input.readOnly = false;
    display("", false);
  }
  back.addEventListener("click", () => { reset(); input.focus(); });
  form.addEventListener("submit", async event => {
    event.preventDefault();
    if (busy) return;
    const secret = input.value.trim();
    if (!secret) { display(""); tell("请输入秘钥。"); return; }
    if (step === "setup" && (password.value.trim().length < 8 || password.value.trim() === secret)) {
      tell(messages.password_format); return;
    }
    if (step === "setup" && password.value !== again.value) {
      tell(messages.password_mismatch); again.focus(); return;
    }
    const requestId = ++generation;
    const payload = { secret, viewer: true };
    let endpoint = "api/auth/challenge";
    if (step) {
      endpoint = isLogin ? "api/viewer/login" : "api/viewer/bind";
      payload.secondary = password.value;
      if (step === "setup") { payload.setup = true; payload.confirmation = again.value; }
    }
    busy = submit.disabled = back.disabled = input.readOnly = true;
    tell("");
    try {
      const r = await fetch(endpoint, {
        method:"POST", cache:"no-store", headers:{"Content-Type":"application/json"},
        body:JSON.stringify(payload),
      });
      const result = await r.json();
      if (generation !== requestId) return;
      if (!r.ok) {
        const reason = result.error;
        if (reason === "login_required") return location.replace("login");
        if (reason === "already_configured") display("password");
        if (reason === "setup_required") display("setup");
        if (["key_expired","key_disabled","invalid_key","reauth_required"].includes(reason)) display("");
        tell(messages[reason] || "登录未完成，请检查信息后重试。");
        if (reason === "invalid_secondary") { password.value = ""; password.focus(); }
        return;
      }
      if (!step) {
        if (!["setup","password"].includes(result.step)) throw new Error();
        display(result.step);
      } else {
        reset();
        complete(result);
      }
    } catch {
      if (generation === requestId) tell("暂时无法连接，请检查网络后重试。");
    } finally {
      if (generation === requestId) busy = submit.disabled = back.disabled = input.readOnly = false;
    }
  });
  display("", false);
  window.addEventListener("pagehide", reset);
  form.closest("dialog")?.addEventListener("close", reset);
  return reset;
};
if (byId("key-login")) {
  window.mountKeyGate(byId("key-login"), passwordInput, loginError, () => location.replace("./"));
  if (new URLSearchParams(location.search).has("error")) {
    loginError.textContent = "登录未完成，请重新验证秘钥和二次密码。";
    loginError.hidden = false;
  }
}
