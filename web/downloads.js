"use strict";

(() => {
  const hex = bytes => Array.from(new Uint8Array(bytes), b => b.toString(16).padStart(2, "0")).join("");
  const hash = async bytes => hex(await crypto.subtle.digest("SHA-256", bytes));
  const mb = n => (n / 1048576).toFixed(1);
  const online = () => navigator.onLine !== false;

  // Persist verified public installer bytes only. Browsers without storage
  // still retry and resume in memory for as long as this tab stays open.
  let db;
  function openCache() {
    return new Promise(resolve => {
      let settled = false;
      const finish = value => {
        if (settled) { value?.close(); return; }
        settled = true;
        clearTimeout(limit);
        resolve(value);
      };
      const limit = setTimeout(() => finish(null), 2000);
      try {
        const req = indexedDB.open("vmp-downloads", 1);
        req.onupgradeneeded = () => req.result.createObjectStore("parts");
        req.onerror = req.onblocked = () => finish(null);
        req.onsuccess = () => {
          req.result.onversionchange = () => req.result.close();
          finish(req.result);
        };
      } catch { finish(null); }
    });
  }

  async function cache(action, key, value) {
    const connection = await (db ??= openCache());
    if (!connection) return null;
    return new Promise(resolve => {
      const limit = setTimeout(() => resolve(null), 3000);
      const finish = v => { clearTimeout(limit); resolve(v); };
      try {
        const read = action === "get" || action === "keys";
        const tx = connection.transaction("parts", read ? "readonly" : "readwrite");
        const store = tx.objectStore("parts");
        let req;
        if (action === "keys") req = store.getAllKeys();
        if (action === "get") req = store.get(key);
        if (action === "save") req = store.put(value, key);
        if (action === "clear") for (const k of key) store.delete(k);
        tx.oncomplete = () => finish(req ? req.result : true);
        tx.onerror = tx.onabort = () => finish(null);
      } catch { finish(null); }
    });
  }

  function wait(ms, signal) {
    return new Promise(resolve => {
      const end = () => {
        clearTimeout(timer);
        signal.removeEventListener("abort", end);
        resolve();
      };
      const timer = setTimeout(end, ms);
      signal.addEventListener("abort", end, { once: true });
    });
  }

  class Installer {
    constructor(card, link, meta) {
      this.link = link;
      this.name = link.download;
      this.url = link.href;
      this.total = Number(meta.bytes);
      this.size = Number(meta.partSize);
      this.digest = meta.sha256;
      this.parts = meta.parts.match(/.{24}/g);
      this.label = link.lastChild;
      this.key = this.name + "/" + this.digest + "/";
      this.blocks = new Map();
      // Only complete, verified blocks go to disk. Keep the partial bytes of
      // each active request in this tab so even a mid-block stall can resume.
      this.partial = new Map();
      this.received = 0;
      this.resume = false;
      this.epoch = 0;
      this.run = null;

      const basic = document.createElement("a");
      basic.className = "transfer-direct";
      basic.href = this.url;
      basic.download = this.name;
      basic.textContent = "普通下载";
      basic.title = "交给浏览器直接下载原文件";
      card.querySelector(".file-size").after(basic);

      this.box = document.createElement("div");
      this.box.className = "transfer";
      this.box.hidden = true;
      this.bar = document.createElement("progress");
      this.bar.max = this.total;
      this.bar.value = 0;
      this.bar.setAttribute("aria-label", this.name + " 下载进度");
      const line = document.createElement("div");
      line.className = "transfer-line";
      this.status = document.createElement("span");
      this.status.setAttribute("role", "status");
      this.amount = document.createElement("output");
      this.amount.setAttribute("aria-live", "off");
      line.append(this.status, this.amount);
      this.box.append(this.bar, line);
      card.querySelector(".app-actions").after(this.box);

      link.addEventListener("click", e => {
        if (this.saved || e.ctrlKey || e.metaKey || e.shiftKey || e.altKey) return;
        e.preventDefault();
        if (this.busy) return;
        if (this.run) this.pause(false);
        else this.start(true);
      });
      window.addEventListener("offline", () => {
        if (this.run && !this.busy) this.pause(true);
      });
      window.addEventListener("online", () => {
        if (this.resume && !this.run) this.start();
      });
      this.checkCache();
    }

    async checkCache() {
      const entries = await cache("keys");
      if (!entries || this.epoch) return;
      const prior = entries.filter(k => typeof k === "string" && k.startsWith(this.name + "/"));
      const stale = prior.filter(k => !k.startsWith(this.key));
      if (stale.length) cache("clear", stale);
      const keys = new Set(prior);
      const kept = this.parts.reduce((sum, _, i) => sum + (keys.has(this.key + i) ? this.length(i) : 0), 0);
      if (kept) {
        this.label.data = " 继续下载";
        this.draw("已找到上次的进度", "paused", kept);
      }
    }

    length(i) { return Math.min(this.size, this.total - i * this.size); }

    draw(text, state = "loading", n) {
      if (n === undefined) {
        n = this.received;
        for (const block of this.partial.values()) n += block.used;
        if (state !== "complete" && this.received !== this.total) n = Math.min(n, this.total - 1);
      }
      this.box.hidden = false;
      this.box.dataset.state = state;
      this.bar.value = n;
      if (this.status.textContent !== text) this.status.textContent = text;
      this.amount.textContent = Math.floor(n * 100 / this.total) + "% · " + mb(n) + " / " + mb(this.total) + " MB";
    }

    pause(resume, text) {
      clearTimeout(this.retry);
      this.resume = resume;
      this.epoch++;
      this.run?.abort();
      this.run = null;
      this.busy = false;
      this.link.removeAttribute("aria-busy");
      this.label.data = " 继续下载";
      this.draw(text || (resume ? "网络已断开，联网后自动继续" : "已暂停"), "paused");
    }

    async part(i, attempt, signal) {
      const expected = this.length(i);
      let block = this.partial.get(i);
      if (!block) {
        block = { bytes: new Uint8Array(expected), used: 0 };
        this.partial.set(i, block);
      }
      if (block.used === expected) {
        if (await this.valid(i, block.bytes)) return block.bytes;
        block.used = 0;
      }
      // Independently cacheable blocks avoid pulling the whole installer
      // through a cold CDN cache. A standard byte range is the alternate path.
      const range = (block.used > 0 && (attempt === 0 || attempt % 3 !== 0)) || attempt % 3 === 2;
      let offset = range ? block.used : 0;
      const from = i * this.size + offset, to = i * this.size + expected - 1;
      const path = range ? this.url : "/fishing/downloads/parts/" + this.digest + "/" + i + ".bin";
      const controller = new AbortController();
      const abort = () => controller.abort();
      signal.addEventListener("abort", abort, { once: true });
      let idle;
      const arm = () => { clearTimeout(idle); idle = setTimeout(abort, 14000); };
      try {
        arm();
        const response = await fetch(path, {
          signal: controller.signal, credentials: "omit", redirect: "error",
          cache: attempt ? "reload" : "default",
          headers: range ? { Range: "bytes=" + from + "-" + to } : {}
        });
        if (range && response.status === 206 &&
            response.headers.get("Content-Range") !== "bytes " + from + "-" + to + "/" + this.total) {
          throw Error("version");
        }
        if (response.status !== (range ? 206 : 200)) throw Error("http");
        const declared = response.headers.get("Content-Length");
        if (declared !== null && +declared !== expected - offset) throw Error("length");
        if (response.body?.getReader) {
          const reader = response.body.getReader();
          while (true) {
            const { value, done } = await reader.read();
            if (done) break;
            if (signal.aborted || controller.signal.aborted) throw Error("interrupted");
            if (!value.byteLength) continue;
            arm();
            block.bytes.set(value, offset);
            offset += value.length;
            block.used = Math.max(block.used, offset);
            if (performance.now() - (this.lastPaint || 0) >= 160) {
              this.lastPaint = performance.now();
              this.draw(range ? "正在续传" : "下载中");
            }
          }
          if (offset !== expected) throw Error("partial");
        } else {
          const buf = new Uint8Array(await response.arrayBuffer());
          if (signal.aborted || buf.length !== expected - offset) throw Error("partial");
          block.bytes.set(buf, offset);
          block.used = expected;
        }
        if (!await this.valid(i, block.bytes)) {
          if (!signal.aborted) this.partial.delete(i);
          throw Error("hash");
        }
        return block.bytes;
      } finally {
        clearTimeout(idle);
        signal.removeEventListener("abort", abort);
        controller.abort();
      }
    }

    async valid(i, bytes) {
      return bytes?.byteLength === this.length(i) && (await hash(bytes)).startsWith(this.parts[i]);
    }

    async start(manual = false) {
      if (this.saved || this.run) return;
      if (!manual && !online()) { this.pause(true); return; }
      clearTimeout(this.retry);
      const epoch = ++this.epoch;
      const run = this.run = new AbortController();
      const live = () => epoch === this.epoch && !run.signal.aborted;
      this.resume = false;
      this.label.data = " 暂停下载";
      this.draw("正在连接…");
      try {
        const cached = new Set(await cache("keys") || []);
        const order = this.parts.map((_, i) => i).filter(i => !this.blocks.has(i));
        let cursor = 0;
        const worker = async () => {
          while (live() && cursor < order.length) {
            const i = order[cursor++];
            const k = this.key + i;
            const local = cached.has(k) ? await cache("get", k) : null;
            let bytes = await this.valid(i, local) ? local : null;
            if (!live()) return;
            let attempts = 0;
            while (live() && !bytes) {
              const before = this.partial.get(i)?.used || 0;
              try {
                bytes = await this.part(i, attempts, run.signal);
              } catch (e) {
                if (!live()) return;
                if (e.message === "version") {
                  this.pause(false, "安装包已变化，请刷新页面获取新版");
                  return;
                }
                if (!online()) { this.pause(true); return; }
                attempts = (this.partial.get(i)?.used || 0) > before ? 1 : attempts + 1;
                if (attempts >= 6) {
                  this.pause(true, "网络较慢，15 秒后自动续传");
                  this.retry = setTimeout(() => this.start(), 15000);
                  return;
                }
                this.draw("连接不稳定，正在重试…");
                await wait(Math.min(5000, 450 * (2 ** (attempts - 1))), run.signal);
              }
            }
            if (!live()) return;
            this.partial.delete(i);
            this.blocks.set(i, bytes);
            this.received += bytes.byteLength;
            this.draw("下载中");
            if (bytes !== local) await cache("save", k, bytes);
          }
        };
        await Promise.all(Array.from({ length: 3 }, () => worker()));
        if (!live()) return;
        if (this.blocks.size !== this.parts.length || this.received !== this.total) throw Error("incomplete");
        this.busy = true;
        this.link.setAttribute("aria-busy", "true");
        this.draw("正在校验完整文件…");
        const bytes = new Uint8Array(this.total);
        for (const [i, block] of this.blocks) bytes.set(block, i * this.size);
        if (await hash(bytes) !== this.digest) {
          this.blocks.clear();
          this.received = 0;
          await cache("clear", this.parts.map((_, i) => this.key + i));
          throw Error("integrity");
        }
        if (!live()) return;
        const type = this.name.endsWith(".apk") ? "application/vnd.android.package-archive" : "application/octet-stream";
        this.saved = URL.createObjectURL(new Blob([bytes], { type }));
        this.blocks.clear();
        this.run = null;
        this.busy = false;
        this.link.removeAttribute("aria-busy");
        this.link.href = this.saved;
        this.label.data = " 再次保存";
        this.draw("校验通过，若未保存请点上方按钮", "complete");
        this.link.click();
        cache("clear", this.parts.map((_, i) => this.key + i));
      } catch (e) {
        if (live()) this.pause(false, e.message === "integrity" ?
          "校验失败，请重新下载" : "保存暂不可用，可选择普通下载");
      }
    }
  }

  for (const card of document.querySelectorAll("[data-platform]")) {
    const link = card.querySelector("a[download][data-sha256]");
    if (!link) continue;
    const meta = link.dataset;
    const size = Number(meta.partSize), total = Number(meta.bytes);
    const details = card.querySelector(".checksum");
    details.querySelector("code").textContent = meta.sha256;
    details.hidden = false;
    if (!window.crypto?.subtle || !window.AbortController ||
        !window.fetch || !URL.createObjectURL || !Number.isSafeInteger(total) || total < 1 ||
        size !== 524288 || !/^[a-f0-9]{64}$/.test(meta.sha256) ||
        !/^[a-f0-9]+$/.test(meta.parts || "") || meta.parts.length !== Math.ceil(total / size) * 24 ||
        new URL(link.href).origin !== location.origin || !link.lastChild || link.lastChild.nodeType !== 3) continue;
    new Installer(card, link, meta);
  }
})();
