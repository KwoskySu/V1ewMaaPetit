"""Petit Planet Windows dashboard client. All network and MaaPetit reads are off the UI thread."""
import argparse
import ctypes
import json
import os
import queue
import secrets
import sys
import tempfile
import threading
import tkinter as tk
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from tkinter import filedialog, messagebox, ttk

import win32api
import win32con
import win32event
import win32gui
import winerror
from PIL import Image, ImageTk

from collector import (ApiError, Capture, DEFAULT_SITE, Vault, auto_start, discover,
                       open_web, request, verify)
from sync_worker import read_report


TITLE = "星布谷地 · 渔获助手"
C = {"bg": "#0f1730", "surface": "#172242", "pill": "#23335d", "gold": "#f4c759",
     "text": "#f6f1e3", "muted": "#a0b7d8", "sky": "#7ec4ff", "dark": "#131d3b"}
FONT = "Microsoft YaHei UI"
MODES = {"coastal": "海岸巡逻", "fixed": "定点钓鱼", "bazaar_bridge": "星空街市",
         "bazaar": "星空街市", "assist": "常驻辅助"}
TRAY_CLASS = "V1ewMaaPetitLegacyTray"


class Tray:
    def __init__(self, app):
        self.app = app
        self.message = win32con.WM_USER + 73
        self.recover = win32gui.RegisterWindowMessage("TaskbarCreated")
        wc = win32gui.WNDCLASS()
        wc.hInstance = win32api.GetModuleHandle(None)
        wc.lpszClassName = TRAY_CLASS
        wc.lpfnWndProc = self.handle
        self.hwnd = win32gui.CreateWindow(win32gui.RegisterClass(wc), TITLE, 0,
                                         0, 0, 0, 0, 0, 0, wc.hInstance, None)
        self.icon = win32gui.LoadIcon(0, win32con.IDI_APPLICATION)
        if getattr(sys, "frozen", False):
            try:
                self.icon = win32gui.ExtractIconEx(sys.executable, 0)[1][0]
            except Exception:
                pass
        self.install()

    def install(self):
        flags = win32gui.NIF_ICON | win32gui.NIF_MESSAGE | win32gui.NIF_TIP
        win32gui.Shell_NotifyIcon(win32gui.NIM_ADD, (self.hwnd, 1, flags, self.message, self.icon, TITLE))

    def handle(self, hwnd, msg, wp, lp):
        if msg == self.recover:
            self.install()
            return 0
        if msg == win32con.WM_APP + 5:
            self.app.post(self.app.show)
            return 0
        if msg == self.message:
            if lp == win32con.WM_LBUTTONDBLCLK:
                self.app.post(self.app.show)
            elif lp == win32con.WM_RBUTTONUP:
                menu = win32gui.CreatePopupMenu()
                try:
                    for i, name in enumerate(("打开渔获助手", "停止同步" if self.app.capture else "开始同步", "退出"), 1):
                        win32gui.AppendMenu(menu, win32con.MF_STRING, i, name)
                    x, y = win32gui.GetCursorPos()
                    win32gui.SetForegroundWindow(hwnd)
                    choice = win32gui.TrackPopupMenu(menu, win32con.TPM_RETURNCMD | win32con.TPM_RIGHTBUTTON,
                                                    x, y, 0, hwnd, None)
                    if choice in (1, 2, 3):
                        self.app.post((self.app.show, self.app.toggle_capture, self.app.quit)[choice - 1])
                    win32gui.PostMessage(hwnd, win32con.WM_NULL, 0, 0)
                finally:
                    win32gui.DestroyMenu(menu)
            return 0
        return win32gui.DefWindowProc(hwnd, msg, wp, lp)

    def close(self):
        win32gui.Shell_NotifyIcon(win32gui.NIM_DELETE, (self.hwnd, 1))
        win32gui.DestroyWindow(self.hwnd)


def pretty_error(ex):
    if isinstance(ex, ApiError):
        return str(ex)
    if isinstance(ex, ValueError) and not isinstance(ex, json.JSONDecodeError):
        return "请检查目录、服务器地址或秘钥格式。"
    return "连接失败，请检查服务器与网络。"


def label(parent, text="", size=10, color="text", bold=False, **options):
    return tk.Label(parent, text=text, bg=parent["bg"], fg=C[color], bd=0, anchor="w",
                    font=(FONT, size, "bold" if bold else "normal"), **options)


def button(parent, text, fn, primary=False):
    return tk.Button(parent, text=text, command=fn, cursor="hand2", relief="flat", bd=0, padx=13, pady=7,
                     font=(FONT, 10, "bold" if primary else "normal"),
                     fg=C["dark" if primary else "text"], bg=C["gold" if primary else "pill"],
                     activebackground=C["sky"], activeforeground=C["dark"])


def panel(parent, color="surface", **kwargs):
    return tk.Frame(parent, bg=C[color], **kwargs)


def title_for(profile):
    return profile["alias"] or profile["label"]


def caption(p):
    return title_for(p) + " · " + p["site"].split("/")[2] + " · " + p["keyId"][:6]


class Client:
    def __init__(self, window, vault, smoke=False):
        self.window, self.vault = window, vault
        self.data = vault.read()
        self.keys = self.data["profiles"]
        self.jobs = queue.Queue()
        self.pool = ThreadPoolExecutor(max_workers=6, thread_name_prefix="Petit")
        self.in_flight = set()
        self.results = {}
        self.capture = self.source = self.tray = None
        self.discovery_id = 0
        self.targets = []
        self.quitting = False
        window.title(TITLE)
        window.geometry("1040x710")
        window.minsize(865, 640)
        window.configure(bg=C["bg"])
        window.protocol("WM_DELETE_WINDOW", self.hide)
        self.message = tk.StringVar(value="添加秘钥即可查看状态。上报前请确认目标空间和账本。")
        self.source_note = tk.StringVar(value="准备检测 MaaPetit…")
        self.sync_note = tk.StringVar(value="尚未启动同步")
        self.auto = tk.BooleanVar(value=auto_start())
        self.make_ui()
        self.redraw()
        if not smoke:
            try:
                self.tray = Tray(self)
            except Exception:
                self.message.set("系统托盘不可用，关闭窗口将退出。")
            self.window.after(85, self.drain)
            self.window.after(120, self.scan_saved)
            self.window.after(240, self.poll)


    def make_ui(self):
        w = self.window
        style = ttk.Style(w)
        style.theme_use("clam")
        style.configure("Treeview", font=(FONT, 10), background=C["surface"], foreground=C["text"],
                        borderwidth=0, fieldbackground=C["surface"], rowheight=40)
        style.map("Treeview", background=[("selected", "#2e4d78")], foreground=[("selected", C["text"])])
        style.configure("Treeview.Heading", background=C["pill"], foreground=C["sky"], font=(FONT, 10), borderwidth=0)
        style.map("Treeview.Heading", background=[("active", C["pill"])])
        style.configure("TCombobox", padding=6, font=(FONT, 10))
        header = panel(w, "bg")
        header.pack(fill="x", padx=24, pady=(21, 13))
        art = (Path(sys._MEIPASS) if getattr(sys, "frozen", False) else Path(__file__).resolve().parents[1]) / "web/rod.webp"
        with Image.open(art) as rod:
            self.logo = ImageTk.PhotoImage(rod.resize((50, 50), Image.Resampling.LANCZOS))
        w.iconphoto(True, self.logo)
        label(header, image=self.logo).pack(side="left", padx=(0, 13))
        brand = panel(header, "bg")
        brand.pack(side="left")
        label(brand, "星布谷地 · 渔获助手", 18, bold=True).pack(anchor="w")
        label(brand, "✦  PETIT PLANET   /   WINDOWS", 9, "gold").pack(anchor="w")
        button(header, "＋ 添加秘钥", self.add, True).pack(side="right")
        button(header, "立即刷新", lambda: self.poll(False)).pack(side="right", padx=10)

        actions = panel(w, "bg")
        actions.pack(fill="x", padx=24, pady=(2, 8))
        label(actions, "01   /   我的空间", 11, "sky", True).pack(side="left")
        for title, fn in (("打开网页 ↗", self.open_site), ("重新验证", self.reverify), ("移除", self.remove)):
            button(actions, title, fn).pack(side="right", padx=(7, 0))

        container = panel(w)
        container.pack(fill="both", expand=True, padx=24)
        columns = [("空间名称", 167), ("权限", 82), ("运行状态", 130), ("今日", 72), ("累计", 94),
                   ("尾 / 小时", 94), ("最近上鱼", 170)]
        self.table = ttk.Treeview(container, columns=list(range(7)), show="headings", selectmode="browse", height=4)
        for i, (name, width) in enumerate(columns):
            self.table.heading(i, text=name)
            self.table.column(i, width=width, minwidth=52, anchor="center")
        scroll = ttk.Scrollbar(container, command=self.table.yview)
        self.table.configure(yscrollcommand=scroll.set)
        scroll.pack(side="right", fill="y")
        self.table.pack(side="left", fill="both", expand=True)
        self.table.bind("<Double-1>", lambda _: self.open_site())
        self.table.bind("<<TreeviewSelect>>", self.choose)
        label(w, textvariable=self.message, color="muted").pack(fill="x", padx=25, pady=8)

        box = panel(w, padx=18, pady=15)
        box.pack(fill="x", padx=24, pady=(6, 10))
        box.columnconfigure(1, weight=1)
        label(box, "02   /   采集与同步", 12, "sky", True).grid(row=0, column=0, columnspan=2, sticky="w")
        tools = panel(box)
        tools.grid(row=0, column=2, sticky="e")
        self.detect_btn = button(tools, "重新检测", lambda: self.scan())
        self.detect_btn.pack(side="left", padx=6)
        self.dir_btn = button(tools, "选择目录", self.pick_root)
        self.dir_btn.pack(side="left")
        label(box, textvariable=self.source_note, color="muted").grid(row=1, column=0, columnspan=3, sticky="ew", pady=(7, 11))
        label(box, "账号账本").grid(row=2, column=0, sticky="w", padx=(0, 20))
        label(box, "上报至").grid(row=3, column=0, sticky="w", padx=(0, 20))
        self.ledger = ttk.Combobox(box, state="readonly", font=(FONT, 10))
        self.target = ttk.Combobox(box, state="readonly", font=(FONT, 10))
        self.ledger.grid(row=2, column=1, sticky="ew", pady=4)
        self.target.grid(row=3, column=1, sticky="ew", pady=4)
        self.start_btn = button(box, "开始同步", self.toggle_capture, True)
        self.start_btn.grid(row=2, column=2, rowspan=2, sticky="nsew", padx=(15, 0), pady=5)
        label(box, textvariable=self.sync_note, color="gold").grid(row=4, column=0, columnspan=3, sticky="ew", pady=(9,0))
        foot = panel(w, "bg")
        foot.pack(fill="x", padx=24, pady=(0, 14))
        tk.Checkbutton(foot, text="登录 Windows 后自启", variable=self.auto, command=self.change_auto,
                       font=(FONT, 10), bg=C["bg"], fg=C["text"], activebackground=C["bg"],
                       activeforeground=C["sky"], selectcolor=C["pill"]).pack(side="left")
        button(foot, "退出程序", self.quit).pack(side="right")
        button(foot, "收至托盘", self.hide).pack(side="right", padx=9)

    def post(self, fn, *args):
        self.jobs.put((fn, args))

    def drain(self):
        while not self.jobs.empty() and not self.quitting:
            fn, args = self.jobs.get_nowait()
            fn(*args)
        if not self.quitting:
            self.window.after(90, self.drain)

    def task(self, work, done):
        def run():
            try:
                result = work()
            except Exception as error:
                self.post(done, None, pretty_error(error))
            else:
                self.post(done, result, None)
        self.pool.submit(run)

    def selected(self):
        ids = self.table.selection()
        return next((p for p in self.keys if ids and p["id"] == ids[0]), None)

    def choose(self, event=None):
        p = self.selected()
        if p:
            self.message.set(caption(p) + ("   ·   双击可直达网页" if p["canView"] else "   ·   仅上报，无查看权限"))

    def redraw(self):
        previous = self.active_target()
        ids = {p["id"] for p in self.keys}
        for i in self.table.get_children():
            if i not in ids:
                self.table.delete(i)
        for p in self.keys:
            i = p["id"]
            record = self.results.get(i, {})
            caps = "查看 / 上报" if p["canView"] and p["canSync"] else "查看" if p["canView"] else "上报"
            state = record.get("error") or ("正在连接" if p["canView"] else "仅上报")
            if "online" in record:
                state = "离线" if not record["online"] else MODES.get(record.get("mode"), "任务运行中") if record["running"] else "在线待机"
            fish = record.get("lastFish") or "—"
            if record.get("lastFishRadiant"):
                fish = "✦ " + fish
            values = (title_for(p), caps, state, record.get("todayCatches", "—"), record.get("totalCatches", "—"),
                      record.get("catchesPerHour") if record.get("catchesPerHour") is not None else "—", fish)
            if self.table.exists(i):
                self.table.item(i, values=values)
            else:
                self.table.insert("", "end", iid=i, values=values)
        self.targets = [p for p in self.keys if p["canSync"]]
        self.target.configure(values=[caption(p) for p in self.targets])
        match = previous["id"] if previous else self.data["capture"].get("id")
        if self.targets:
            self.target.current(next((i for i, p in enumerate(self.targets) if p["id"] == match), 0))
        else:
            self.target.set("")

    def active_target(self):
        i = self.target.current()
        return self.targets[i] if 0 <= i < len(self.targets) else None

    def save(self):
        try:
            self.vault.save(self.data)
            return True
        except Exception:
            messagebox.showerror(TITLE, "无法使用 DPAPI 保存本机配置。请检查磁盘及当前用户。", parent=self.window)
            return False


    def add(self):
        dialog = tk.Toplevel(self.window, bg=C["surface"])
        dialog.title("添加秘钥")
        dialog.resizable(False, False)
        dialog.transient(self.window)
        dialog.grab_set()
        box = panel(dialog, padx=22, pady=20)
        box.pack(fill="both", expand=True)
        label(box, "✦  连接一处数据空间", 15, "gold", True).pack(anchor="w")
        entries = []
        for name in ("看板地址", "本地备注（可不填）", "访问秘钥"):
            label(box, name).pack(anchor="w", pady=(12, 4))
            entry = ttk.Entry(box, show="•" if len(entries) == 2 else "", width=48, font=(FONT, 10))
            entry.pack(fill="x", ipady=6)
            entries.append(entry)
        entries[0].insert(0, DEFAULT_SITE)
        entries[2].focus_set()
        status = label(box, "仅向上面指定的服务器验证，秘钥由 Windows 加密保存。", color="muted")
        status.pack(anchor="w", pady=12)

        def done(p, error):
            if not dialog.winfo_exists():
                return
            submit.configure(state="normal")
            if error:
                status.configure(text=error)
                return
            duplicate = next((v for v in self.keys if v["site"] == p["site"] and v["secret"] == p["secret"]), None)
            if duplicate:
                duplicate.update(p)
                p = duplicate
            else:
                p["id"] = secrets.token_hex(10)
                self.keys.append(p)
            self.save()
            self.redraw()
            self.table.selection_set(p["id"])
            self.poll(False)
            dialog.destroy()

        def login(*_):
            if submit["state"] == "disabled":
                return
            url, alias, token = (e.get() for e in entries)
            submit.configure(state="disabled")
            status.configure(text="正在验证…")
            self.task(lambda: verify(url, token, alias), done)
        submit = button(box, "验证并添加", login, True)
        submit.pack(fill="x")
        dialog.bind("<Return>", login)

    def reverify(self):
        p = self.selected()
        if not p:
            self.message.set("请先在上方选择一个空间。")
            return

        def done(fresh, error):
            if p not in self.keys:
                return
            if error:
                self.message.set(error)
            else:
                p.update(fresh)
                self.save()
                self.redraw()
                self.message.set("已重新核对权限 · " + title_for(p))
                self.poll(False)
        self.task(lambda: verify(p["site"], p["secret"], p["alias"]), done)

    def remove(self):
        p = self.selected()
        if not p:
            self.message.set("请选择要从本机移除的秘钥。")
            return
        if self.capture and p["id"] == self.capture.profile["id"]:
            self.message.set("该秘钥正在上报，请先停止同步。")
            return
        if not messagebox.askyesno(TITLE, "仅从本机移除「" + title_for(p) + "」？不会删除服务器数据。"):
            return
        self.keys.remove(p)
        self.results.pop(p["id"], None)
        if self.data["capture"].get("id") == p["id"]:
            self.data["capture"] = {}
        self.save()
        self.redraw()
        self.message.set("已从本机移除。")

    def open_site(self):
        p = self.selected()
        if not p or not p["canView"]:
            self.message.set("请选择具有查看权限的秘钥。")
            return
        self.task(lambda: open_web(p), lambda _, error: self.message.set(error or "已在浏览器打开看板。"))

    def poll(self, repeat=True):
        for p in self.keys:
            if not p["canView"] or p["id"] in self.in_flight:
                continue
            self.in_flight.add(p["id"])

            def done(record, error, p=p):
                self.in_flight.discard(p["id"])
                if p not in self.keys:
                    return
                self.results[p["id"]] = record or {"error": error}
                if record:
                    p["label"] = record.get("label") or p["label"]
                self.redraw()

            self.task(lambda p=p: request(p, "v1/status"), done)
        if repeat:
            self.window.after(5000, self.poll)

    def change_auto(self):
        try:
            auto_start(self.auto.get())
        except OSError:
            self.auto.set(not self.auto.get())
            self.message.set("无法更改当前用户登录启动项。")

    def pick_root(self):
        root = filedialog.askdirectory(parent=self.window, title="选择 MaaPetit 安装目录")
        if root:
            self.scan(root)

    def scan_saved(self):
        saved = self.data["capture"]
        self.scan(saved.get("maa_root"), bool(saved.get("enabled")))

    def scan(self, root=None, restore=False):
        if self.capture:
            return
        self.discovery_id += 1
        mark = self.discovery_id
        self.source_note.set("正在读取本机 MaaPetit 端口、进程及账号账本…")
        self.source = None
        self.ledger.set("")
        self.ledger.configure(values=())

        def scanned(result, error):
            if mark != self.discovery_id or self.capture:
                return
            if not result or not result.ledgers:
                self.source_note.set("暂未找到有效账本，请确认安装目录和钓鱼记录。")
                if restore:
                    self.window.after(15000, lambda: self.retry_scan(mark))
                return
            self.source = result
            self.source_note.set(f"{result.root}   ·   " + (f"端口 {result.port}" if result.port in result.ports else "离线账本")
                                 + f"   ·   {len(result.ledgers)} 个账号")
            self.ledger.configure(values=[x.description for x in result.ledgers])
            saved = self.data["capture"]
            pos = next((i for i, x in enumerate(result.ledgers) if x.key == saved.get("account_key")), None)
            self.ledger.current(pos if pos is not None else 0)
            if restore:
                target = next((i for i, p in enumerate(self.targets) if p["id"] == saved.get("id")), None)
                if target is None or pos is None:
                    self.sync_note.set("原秘钥或账本未找到，不会改用其他空间。")
                    return
                self.target.current(target)
                self.start_capture(True)
        self.task(lambda: discover(root), scanned)

    def retry_scan(self, mark):
        if mark == self.discovery_id and not self.capture and self.data["capture"].get("enabled"):
            self.scan_saved()

    def toggle_capture(self):
        if self.capture:
            self.stop_capture()
        else:
            self.start_capture(False)

    def start_capture(self, restore):
        p = self.active_target()
        if not p or not self.source or self.ledger.current() < 0:
            self.show()
            self.sync_note.set("请选择账本及允许上报的秘钥。")
            return
        account = self.source.ledgers[self.ledger.current()]
        if not restore and not messagebox.askokcancel(TITLE,
                f"账号账本：{account.description}\n上报至：{caption(p)}\n\n仅同步渔获记录、钓鱼状态和脱敏后的钓鱼日志。"
                "请勿让两台电脑同时向同一空间上报。", parent=self.window):
            return
        config = dict(maa_root=str(self.source.root), maa_port=self.source.port, account_key=account.key,
                      id=p["id"], enabled=True)
        self.data["capture"] = config
        self.save()

        def notify(msg, stopped=False):
            self.post(self.on_capture, capture, msg, stopped)
        capture = Capture(p, config, notify)
        self.capture = capture
        self.sync_note.set("正在连接上报接口…")
        self.lock_controls(True)
        capture.start()

    def on_capture(self, capture, msg, stopped):
        if capture is self.capture:
            if stopped:
                self.stop_capture()
            self.sync_note.set(msg)

    def lock_controls(self, lock):
        for selector in (self.ledger, self.target):
            selector.configure(state="disabled" if lock else "readonly")
        for btn in (self.detect_btn, self.dir_btn):
            btn.configure(state="disabled" if lock else "normal")
        self.start_btn.configure(text="停止同步" if lock else "开始同步")

    def stop_capture(self):
        if self.capture:
            self.capture.stop()
            self.capture = None
        self.data["capture"]["enabled"] = False
        self.save()
        self.lock_controls(False)
        self.sync_note.set("同步已停止")

    def show(self):
        self.window.deiconify()
        self.window.lift()
        self.window.focus_force()

    def hide(self):
        if self.tray:
            self.window.withdraw()
        elif messagebox.askokcancel(TITLE, "系统托盘不可用，确定退出？"):
            self.quit()

    def quit(self):
        self.quitting = True
        if self.capture:
            self.capture.stop()
        if self.tray:
            self.tray.close()
        self.pool.shutdown(wait=False, cancel_futures=True)
        self.window.destroy()



def self_test(destination):
    """No tray, network upload, registry mutation or use of actual stored credentials."""
    result = {}
    try:
        with tempfile.TemporaryDirectory() as folder:
            vault = Vault(folder)
            fake = secrets.token_urlsafe(24)
            vault.save({"profiles": [{"secret": fake}], "capture": {}})
            result["dpapi"] = fake.encode() not in vault.path.read_bytes() and vault.read()["profiles"][0]["secret"] == fake
            vault.save({"profiles": [], "capture": {}})
            window = tk.Tk()
            window.withdraw()
            app = Client(window, vault, smoke=True)
            window.update_idletasks()
            result["ui"] = app.table.winfo_exists() == 1
            app.quit()
            source = discover()
            result.update(ports=source.ports, ledgers=len(source.ledgers), processMatch=source.running_path,
                          active=bool(source.ledgers and source.ledgers[0].active))
            if source.ledgers and source.port in source.ports:
                report = read_report(source.port, source.ledgers[0].key, source.root)
                result.update(days=len(report["days"]), prices=bool(report["insights"]["prices"]))
    except Exception as error:
        result["error"] = type(error).__name__
    Path(destination).write_text(json.dumps(result, ensure_ascii=False), encoding="utf-8")
    return int(bool(result.get("error")) or not result.get("dpapi") or not result.get("ui"))


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--background", action="store_true")
    parser.add_argument("--self-test", type=Path)
    args = parser.parse_args()
    ctypes.windll.user32.SetProcessDPIAware()
    if args.self_test:
        return self_test(args.self_test)
    mutex = win32event.CreateMutex(None, False, r"Local\V1ewMaaPetitLegacyClient")
    if win32api.GetLastError() == winerror.ERROR_ALREADY_EXISTS:
        hwnd = win32gui.FindWindow(TRAY_CLASS, TITLE)
        if hwnd:
            win32gui.PostMessage(hwnd, win32con.WM_APP + 5, 0, 0)
        return 0
    window = tk.Tk()
    window.withdraw()
    try:
        vault = Vault()
        try:
            vault.read()
        except Exception:
            messagebox.showerror(TITLE, "无法解密本机配置，原文件已保留。请使用保存它的 Windows 账号。")
            return 1
        app = Client(window, vault)
        if not args.background or not app.tray or not app.keys:
            app.show()
        window.mainloop()
    finally:
        win32api.CloseHandle(mutex)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
