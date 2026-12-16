"""Flutter upgrade and notification test for an empty AVD named PetitFishingIsolated. No production data."""
import argparse
from http.client import HTTPConnection
import json
import time
from datetime import datetime, timedelta, timezone
import secrets
import subprocess
import sys
import tempfile
import threading
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))
from server import DashboardServer, Handler, store_upload, transaction
from test_dashboard import payload, two_tasks


def run():
    parser = argparse.ArgumentParser()
    parser.add_argument("--adb", required=True)
    parser.add_argument("--port", default="5043")
    parser.add_argument("--serial", default="emulator-5680")
    parser.add_argument("--previous",type=Path,action="append",default=[],help="Optional legacy builds to pre-install in order on the isolated emulator.")
    parser.add_argument("--upgrade",type=Path,help="Seed the previous same-identity release, then test an in-place upgrade.")
    parser.add_argument("--preview",type=Path,help="Save the notification shade of the isolated test device")
    parser.add_argument("--legacy-status", action="store_true",help="Simulate 2.1.4 without nested live status and delay the main status channel during sleep.")
    parser.add_argument("--check-resume", action="store_true",help="Verify package-replaced notification recovery without launching the upgraded app.")
    args = parser.parse_args()
    package = "org.v1ewmaapetit.community"

    def adb(*params, timeout=90):
        p = subprocess.run([args.adb, "-P", args.port, "-s", args.serial, *params], capture_output=True,
                           timeout=timeout, encoding="utf-8", errors="replace")
        if p.returncode:
            raise RuntimeError((p.stderr + p.stdout)[:400])
        return p.stdout.strip()

    if not args.serial.startswith("emulator-") or adb("emu", "avd", "name").splitlines()[0] != "PetitFishingIsolated":
        raise RuntimeError("Requires a fresh, isolated PetitFishingIsolated emulator")
    if adb("shell", "getprop", "sys.boot_completed") != "1":
        raise RuntimeError("AVD not ready")
    outputs = ROOT / "flutter-app/build/app/outputs/apk"
    app=outputs / "release/app-release.apk"
    test=outputs / "androidTest/release/app-release-androidTest.apk"
    if not all(p.is_file() for p in (app,test,*args.previous)):
        raise RuntimeError("Missing release, instrumentation APK, or previous signed APK")
    for old in args.previous:
        print("Pre-install legacy package:",adb("install","-r","-g",str(old)))
    print("Install initial package:",adb("install","-r","-g",str(args.upgrade or app)))
    if args.previous:
        assert adb("shell","pm","path","org.petitplanet.fishing").startswith("package:")
    print("Testing tools:",adb("install","-r","-t",str(test)))
    with tempfile.TemporaryDirectory() as temp, DashboardServer(0,Path(temp)) as http:
        ids={}
        sessions={}
        initial_uploads={}
        params=[]
        with transaction(http.database,True) as db:
            for name,n in [("a",12),("c",38),("b",2)]:
                token=secrets.token_hex(20)
                new_key=http.access.manage(db,'create',dict(label='Test-'+name.upper(),secret=token,canSync=True))
                kid=new_key["key"]["keyId"]
                ids[name]=kid
                params.extend(['-e',name,token,'-e',name+'Id',kid])
                # Only this isolated test database uses synthetic two-step proofs.
                password=secrets.token_urlsafe(24)
                row=http.access.authenticate(db,token,dict(setup=True,secondary=password,confirmation=password),True)
                client_token=http.access.issue_client(db,token,row)
                sessions[name]=client_token
                params.extend(['-e',name+'Session',client_token])
                sample=two_tasks(n, 989 if name=="b" else 1800)
                day=next(iter(sample["report"]["days"].values()))
                day["sessions"][0]["lastCatch"].update({
                    "name":{"a":"草鱼","b":"黄脚立","c":"三色锦鲤"}[name],
                    "rarity":{"a":"normal","b":"normal","c":"purple"}[name],
                    "radiant":False, "time":(datetime.now(timezone.utc)-timedelta(seconds=140)).isoformat()})
                if name=="c":sample["running"]=False
                store_upload(db,sample,kid)
                initial_uploads[name]=sample
        seeded_at=time.monotonic()
        background_report=threading.Event()
        restored=set()
        restored_data=threading.Event()
        restoring=threading.Event()
        delay_status=threading.Event()
        allow_status=threading.Event()
        delayed=threading.Event()
        class ObservedHandler(Handler):
            def live_status(self,query):
                response=super().live_status(query)
                if restoring.is_set() and response[0]==200:
                    restored.add(json.loads(response[1])["keyId"])
                    if len(restored)>=3:
                        restored_data.set()
                if args.legacy_status and delay_status.is_set() and json.loads(response[1])["keyId"]==ids["b"]:
                    delayed.set()
                    allow_status.wait(8)
                return response
            def get(self,db,route,query):
                if args.legacy_status:
                    query.pop('withStatus',None)
                reply=super().get(db,route,query)
                if route=="api/v1/snapshot" and reply[0]==200:
                    data=json.loads(reply[1])
                    task=(data.get("report") or {}).get("latestSession") or {}
                    if (data["keyId"]==ids["b"] and task.get("catches")==3 and
                            (("liveStatus" not in data) if args.legacy_status else
                             data.get("liveStatus",{}).get("taskCatches")==3) and
                            any(row["text"]=="log-283" for row in data.get("logs",[]))):
                        background_report.set()
                return reply
        http.RequestHandlerClass=ObservedHandler
        thread=threading.Thread(target=http.serve_forever,daemon=True)
        thread.start()
        port=str(http.server_port)
        def send(account, sample):
            client=HTTPConnection("127.0.0.1",http.server_port,timeout=3)
            try:
                client.request("POST","/fishing/api/sync",json.dumps(sample).encode(),
                               {"Content-Type":"application/json","Authorization":"Bearer "+sessions[account]})
                response=client.getresponse()
                assert response.status==200 and json.loads(response.read())["keyId"]==ids[account]
            finally:
                client.close()

        def await_sleep():
            end=time.monotonic()+4
            while time.monotonic()<end:
                state=adb("shell","dumpsys","power")
                if "mWakefulness=Asleep" in state or "mWakefulness=Dozing" in state:
                    return
                time.sleep(.1)
            raise RuntimeError("The test device never turned its screen off")

        def simulate(action):
            if action=="sleep":
                adb("shell","input","keyevent","KEYCODE_SLEEP")
                await_sleep()
            elif action=="wake":
                if not background_report.wait(5):
                    raise AssertionError("Background app did not fetch changed report, status and logs")
                await_sleep()
                print("PASS screen off: active dashboard and logs advanced alongside the three notifications")
                if args.legacy_status:
                    assert delayed.wait(2),"expected a delayed main account status request"
                    allow_status.set()
                    print("PASS legacy server: the dashboard supplied a new catch before the status reply")
                adb("shell","input","keyevent","KEYCODE_WAKEUP")
                adb("shell","wm","dismiss-keyguard")
            elif action=="background":
                delay_status.set()
                for key, n in (("a",14),("c",43),("b",3)):
                    sample=two_tasks(n,1800)
                    sample["report"]["version"]=f"bg-{key}-{n}"
                    if key=="c":sample["running"]=False
                    send(key,sample)
            elif action=="quiet":
                # Simulate an update from a different process missed by the wake signal.
                store_upload(http.database,two_tasks(15,1800),ids["a"])
            elif action in ("offline","blip"):
                send("a",{"online":False})
            elif action=="recover":
                send("a",two_tasks(16,1800))
            elif action in ("complete","new-run","manual-stop"):
                change=two_tasks(16 if action=="complete" else 18,1800)
                change["report"]["version"]="lifecycle-"+action
                session=next(iter(change["report"]["days"].values()))["sessions"][0]
                if action!="complete":
                    session.update(id="second-run",startedAt="2026-12-11T11:00:00+08:00")
                if action!="new-run":
                    session.update(status="completed" if action=="complete" else "stopped",
                                   endedAt="2026-12-11T11:31:00+08:00",
                                   stopReason="" if action=="complete" else "手动停止")
                # Simulate the non-fishing helper still running after this ledger closes.
                change["running"]=True
                send("a",change)
            elif action=="next":
                change=two_tasks(17,1800)
                day=next(iter(change["report"]["days"].values()))
                day["sessions"][0]["lastCatch"].update(name="金球鲀",cast=17,rarity="gold",radiant=True)
                send("a",change)
            else:
                raise AssertionError("unexpected test phase")
        def monitor_up():
            result=adb('shell','dumpsys','activity','services',package)
            return "FishingMonitorService" in result and "isForeground=true" in result
        def await_card(name):
            deadline=time.monotonic()+32
            last=None
            while time.monotonic()<deadline:
                if monitor_up():
                    notes=adb("shell","dumpsys","notification","--noredact")
                    summary=tuple(s.strip()[:86] for s in notes.splitlines()
                        if ("android.title=String" in s or "android.text=String" in s)
                        and any(w in s for w in ("星海小屋","任务","重试","连接","渔获","恢复","待机中","黄脚立")))
                    if last!=summary:
                        print("AVD monitor", name, "feeds",len(restored),summary[:4],flush=True)
                        last=summary
                    if "fishing-live-v1" in notes and "本次任务 2 尾" in notes and "黄脚立" in notes:
                        print("PASS",name,"active notification with current task and fish",flush=True)
                        return
                time.sleep(.55)
            raise AssertionError(name+" did not post authenticated live status")
        try:
            adb('reverse','tcp:'+port,'tcp:'+port)
            for phase in (("seed","upgrade","reinstall") if args.upgrade else ("fresh","reinstall")):
                if phase=="upgrade":
                    if args.check_resume:
                        adb("shell","am","start","-W","-n",package+"/org.petitplanet.fishing.MainActivity")
                        await_card("previous build")
                        adb("shell","input","keyevent","KEYCODE_HOME")
                        time.sleep(1)
                        if not monitor_up():raise AssertionError("old build stopped before the update")
                    if args.check_resume:
                        restoring.set()
                    print("Upgrade V1ewMaaPetit in place:",adb("install","-r","-g",str(app)))
                    if args.check_resume:
                        for item, sample in initial_uploads.items():
                            send(item,sample)
                        await_card("post-update without opening Activity")
                        if not restored_data.wait(17):raise AssertionError("not all three accounts resumed")
                        restoring.clear()
                        print("PASS three accounts resumed after replacement",flush=True)
                        # Installation and the full nine-second status wait can exceed the
                        # server's 35 s online window on a cold emulator. Act like the
                        # running desktop publisher, without changing any expected fields.
                        print("Publisher age before exercise: %.1fs"%(time.monotonic()-seeded_at),flush=True)
                        for account, fixture in initial_uploads.items():
                            send(account,fixture)
                if phase=="reinstall":
                    print("Verify same-package reinstallation:",adb("install","-r","-g",str(app)))
                    if args.check_resume:
                        time.sleep(4)
                        if monitor_up(): raise AssertionError("user-disabled monitor unexpectedly resumed")
                        print("PASS explicitly disabled monitor stayed off",flush=True)
                command=[args.adb,"-P",args.port,"-s",args.serial,"shell","am","instrument","-w","-r",
                    "-e","phase",phase,"-e","port",port,"-e","preview","yes" if args.preview else "no",*params,
                    package+".test/org.petitplanet.fishing.PlatformTest"]
                with subprocess.Popen(command,stdout=subprocess.PIPE,stderr=subprocess.STDOUT,
                                      encoding="utf-8",errors="replace") as runner:
                    deadline=threading.Timer(130,runner.kill)
                    deadline.start()
                    try:
                        lines=[]
                        for line in runner.stdout:
                            lines.append(line)
                            if "INSTRUMENTATION_STATUS: simulate=" in line:
                                simulate(line.strip().rsplit("=",1)[1])
                        result=''.join(lines)
                    finally:
                        deadline.cancel()
                print(result[:2200])
                if "PASS "+phase not in result or "INSTRUMENTATION_CODE: -1" not in result:
                    raise SystemExit(1)
                if phase in ("fresh","upgrade") and args.preview:
                    # Keep the preview binary. The SDK's pull process can tear
                    # down its transport while a reverse port is still open.
                    for source, suffix in [("notice", ""), ("compact", "-compact"),
                                           ("contrast", "-contrast"), ("compact-contrast", "-compact-contrast")]:
                        picture = subprocess.check_output(
                            [args.adb, "-P", args.port, "-s", args.serial, "exec-out", "cat",
                             f"/sdcard/Android/data/{package}/cache/{source}-qa.png"],
                            timeout=30)
                        if not picture.startswith(b"\x89PNG\r\n\x1a\n") or picture[-8:-4]!=b"IEND":
                            raise RuntimeError(f"Preview incomplete: {source}")
                        args.preview.with_name(args.preview.stem+suffix+".png").write_bytes(picture)
        finally:
            allow_status.set()
            adb("shell","input","keyevent","KEYCODE_WAKEUP")
            http.shutdown()
            if 'tcp:'+port in adb('reverse','--list').split():
                adb('reverse','--remove','tcp:'+port)


if __name__ == "__main__":
    run()
