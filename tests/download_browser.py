"""Local-only browser integration for the public installers. Uses an empty temporary profile."""
import asyncio
from collections import Counter
from hashlib import sha256
from pathlib import Path
import os
import sys
import tempfile
import threading
import time
from urllib.parse import urlparse

from playwright.async_api import async_playwright, expect

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))
from server import DashboardServer, Handler, PART_BYTES


class InterruptOneBlock(Handler):
    """The browser must resume at byte 131072 inside the fifth Windows block."""
    def download_part(self, digest, index):
        if index==4 and self.server.test_drop:
            self.server.test_drop=False
            path,meta=self.server.packages['V1ewMaaPetit.exe']
            assert meta["sha256"]==digest
            self.send_response(200)
            self.send_header("Content-Type","application/octet-stream")
            self.send_header("Content-Length",str(PART_BYTES))
            self.end_headers()
            with path.open("rb") as f:
                f.seek(index*PART_BYTES)
                self.wfile.write(f.read(131072))
            self.wfile.flush()
            time.sleep(.2)
            self.close_connection=True
            return
        return super().download_part(digest,index)

async def check(browser, site, server, page_type, width, fixture):
    ctx = await browser.new_context(viewport={"width":width,"height":900}, accept_downloads=True)
    page = await ctx.new_page()
    problems = []
    page.on('pageerror', lambda e: problems.append(str(e)))
    seen, ranges = Counter(), []
    corrupted, unavailable = False, False
    async def route_handler(route):
        nonlocal corrupted, unavailable
        req = route.request
        parsed = urlparse(req.url)
        if parsed.scheme in ('http','https') and parsed.hostname != "127.0.0.1":
            problems.append("External request")
            return await route.abort()
        if "/downloads/parts/" in parsed.path:
            i=int(parsed.path.split("/")[-1].split(".")[0])
            seen[i]+=1
            if fixture=="faults" and i==1:
                if seen[i]==1:
                    corrupted=True
                    return await route.fulfill(status=200,body=b"X"*PART_BYTES,content_type="application/octet-stream")
                return await route.fulfill(status=503,body="busy")
            if fixture=="faults" and i==2 and seen[i]==1:
                unavailable=True
                return await route.abort("timedout")
            if fixture=="resume":
                await asyncio.sleep(.105)
        elif req.headers.get('range'):
            ranges.append(req.headers['range'])
        try:
            await route.continue_()
        except Exception:
            if not page.is_closed():raise
    await ctx.route("**/*",route_handler)
    if fixture=="no-storage":
        await ctx.add_init_script("Object.defineProperty(window,'indexedDB',{get(){throw new Error('storage disabled')}})")
    url=site+page_type
    await page.goto(url,wait_until="load")
    await page.wait_for_selector('.transfer-direct',timeout=6000)
    assert await page.evaluate("document.documentElement.scrollWidth <= window.innerWidth"), (page_type,width)
    chosen='android' if fixture=='resume' or fixture=='no-storage' else 'windows'
    server.test_drop=fixture=='faults'
    card=page.locator('[data-platform="'+chosen+'"]')
    button=card.locator('a.home-link')
    pagename="lite" if page_type!="/" else "main"
    root=ROOT/'build'
    await page.screenshot(path=str(root/f'dl-{pagename}-{width}.png'),full_page=True)
    payload=server.packages["V1ewMaaPetit."+("apk" if chosen=="android" else "exe")][1]
    if fixture=="resume":
        async def wait_for_progress(threshold):
            for _ in range(100):
                if await card.locator("progress").evaluate("p=>p.value")>=threshold:
                    return
                await asyncio.sleep(.05)
            raise AssertionError((await card.inner_text(),seen,problems))
        await button.click()
        await wait_for_progress(2*PART_BYTES)
        await ctx.set_offline(True)
        await expect(card.locator(".transfer")).to_have_attribute("data-state","paused")
        before=await card.locator('progress').evaluate('p=>p.value')
        await ctx.set_offline(False)
        await wait_for_progress(before+PART_BYTES)
        await button.click()
        assert await card.locator(".transfer").get_attribute('data-state')=="paused"
        await page.wait_for_timeout(360)
        committed=await card.locator("progress").evaluate("p=>p.value")
        assert committed>=2*PART_BYTES
        await page.reload(wait_until="load")
        await expect(button).to_contain_text('继续下载')
        assert await card.locator("progress").evaluate('p=>p.value')>=committed
        await page.screenshot(path=str(root/'dl-resume-390.png'),full_page=True)
        earlier=seen[0]
    async with page.expect_download(timeout=45000) as info:
        await button.click()
    result=await info.value
    path=await result.path()
    assert result.suggested_filename==payload["filename"]
    assert sha256(path.read_bytes()).hexdigest()==payload["sha256"]
    assert not problems,problems
    assert await card.locator('.transfer').get_attribute('data-state')=='complete'
    assert await page.evaluate("document.documentElement.scrollWidth <= window.innerWidth")
    if fixture=="faults":
        assert corrupted and unavailable and seen[1]==2 and seen[2]>=2 and f"bytes={PART_BYTES}-{PART_BYTES*2-1}" in ranges, (seen,ranges)
        assert f'bytes={4*PART_BYTES+131072}-{5*PART_BYTES-1}' in ranges, (seen,ranges)
        print('Mid-block disconnect resumed exactly at byte 131072 in block five')
    if fixture=="resume":
        assert seen[0]==earlier,"Completed block requested a second time"
        print('Offline + resume + refresh passed. Bytes retained:',committed)
    await page.screenshot(path=str(root/f'dl-{pagename}-{width}-done.png'),full_page=True)
    print("PASS",page_type,width,fixture,payload["filename"],payload['bytes'],"bytes",len(seen),'blocks, full SHA matches')
    await ctx.close()

async def run():
    with tempfile.TemporaryDirectory() as temp,DashboardServer(0,Path(temp)) as server:
        server.RequestHandlerClass=InterruptOneBlock
        server.test_drop=False
        t=threading.Thread(target=server.serve_forever,args=(.04,),daemon=True)
        t.start()
        url=f'http://127.0.0.1:{server.server_port}'
        try:
            async with async_playwright() as p:
                edge=Path(os.environ['ProgramFiles(x86)'])/'Microsoft/Edge/Application/msedge.exe'
                browser=await p.chromium.launch(executable_path=str(edge) if edge.exists() else None,
                   headless=True,args=['--disable-background-networking','--no-first-run'])
                try:
                    for endpoint,width,fixture in [('/downloads#android',390,'resume'),('/fishing/downloads/',1170,'faults'),
                                                   ('/',390,'no-storage'),('/',1280,'normal'),('/downloads',320,'normal')]:
                        await check(browser,url,server,endpoint,width,fixture)
                finally:
                    await browser.close()
        finally:
            server.shutdown()
            t.join(2)

if __name__=="__main__":asyncio.run(run())
