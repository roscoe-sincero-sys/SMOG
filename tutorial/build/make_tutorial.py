"""
Builds the SMOG tutorial video (tutorial/SMOG-Tutorial.mp4) from scratch.

What it does, in order:
  1. Writes the narration with an Edge TTS voice (cached, so a rebuild only re-voices changed lines).
  2. Starts SMOG against the SMOG_Demo database (Development mode, so sign-in and reset codes go to the server log).
  3. Drives Chrome through the scenes in scenes.py, with an on-screen cursor and chapter titles, while recording
     every frame the browser paints.
  4. Assembles the frames and narration into an MP4 with ffmpeg, with closed captions and chapter markers.

Run from anywhere:  python tutorial/build/make_tutorial.py
Options:            --chapters 2,3   record only some chapters (signs in silently first)
                    --dry            walk the scenes quickly without recording or narration (to test the steps)
                    --keep-server    reuse a SMOG already running on http://localhost:5170

Needs: Python 3.11+, `pip install edge-tts playwright`, Google Chrome, ffmpeg/ffprobe on PATH, the .NET 9 SDK,
SQL Server with the SMOG_Demo database (src/demo/README.md), and sqlcmd.
"""
from __future__ import annotations

import argparse
import asyncio
import base64
import hashlib
import json
import os
import pathlib
import re
import shutil
import subprocess
import sys
import tempfile
import textwrap
import time

import edge_tts
from playwright.async_api import async_playwright, Page, Locator

import scenes

ROOT = pathlib.Path(__file__).resolve().parents[2]
WEB = ROOT / 'src' / 'Smog.Web'
SIGN_INS = WEB / 'App_Data' / 'Demo-sign-ins.json'
OUT_DIR = ROOT / 'tutorial'
OUT_MP4 = OUT_DIR / 'SMOG-Tutorial.mp4'
OUT_SRT = OUT_DIR / 'SMOG-Tutorial.srt'
WORK = pathlib.Path(os.environ.get('SMOG_TUTORIAL_WORK', pathlib.Path(tempfile.gettempdir()) / 'smog-tutorial'))
BASE = 'http://localhost:5170'
VOICE = 'en-US-AvaMultilingualNeural'
VIEW_W, VIEW_H, SCALE = 1600, 900, 1.2          # rendered at 1920 x 1080
DATABASE = 'SMOG_Demo'

# Words the voice should spell out or say differently. The captions keep the written form.
SAY_AS = {
    'NPDES': 'N P D E S', 'FY ID': 'F Y I D', 'SMOG_Demo': 'SMOG demo', 'e-mail': 'email', 'E-mail': 'Email',
    'SSN': 'S S N', 'NOV': 'N O V', 'NOVs': 'N O Vs', 'IDs': 'I Ds', ' ID ': ' I D ',
}


def log(msg: str) -> None:
    print(f'[{time.strftime("%H:%M:%S")}] {msg}', flush=True)


# ---------------------------------------------------------------------------------------------------------------
# Narration
# ---------------------------------------------------------------------------------------------------------------
def spoken(text: str) -> str:
    for k, v in SAY_AS.items():
        text = text.replace(k, v)
    return text


def media_duration(path: pathlib.Path) -> float:
    out = subprocess.run(['ffprobe', '-v', 'error', '-show_entries', 'format=duration', '-of', 'csv=p=0', str(path)],
                         capture_output=True, text=True, check=True).stdout
    return float(out.strip())


async def voice_lines(lines: dict[str, str]) -> dict[str, tuple[pathlib.Path, float]]:
    tts = WORK / 'tts'
    tts.mkdir(parents=True, exist_ok=True)
    gate = asyncio.Semaphore(4)

    async def one(key: str, text: str) -> tuple[str, pathlib.Path]:
        say = spoken(text)
        path = tts / (hashlib.sha1((VOICE + '|' + say).encode()).hexdigest()[:16] + '.mp3')
        if path.exists() and path.stat().st_size > 0:
            return key, path
        part = path.with_suffix('.part')
        async with gate:
            for attempt in range(5):
                try:
                    # the service occasionally stalls without an error, so give each request a deadline
                    await asyncio.wait_for(edge_tts.Communicate(say, VOICE, rate='+0%').save(str(part)), timeout=60)
                    if part.stat().st_size > 0:
                        part.replace(path)
                        return key, path
                    raise RuntimeError('empty audio')
                except Exception as e:
                    log(f'TTS retry {attempt + 1} for {key}: {type(e).__name__} {e}')
                    await asyncio.sleep(2 + attempt * 2)
        raise RuntimeError(f'Could not voice line {key}')

    done = await asyncio.gather(*(one(k, t) for k, t in lines.items()))
    return {key: (path, media_duration(path)) for key, path in done}


# ---------------------------------------------------------------------------------------------------------------
# SMOG server, pointed at SMOG_Demo for this process only
# ---------------------------------------------------------------------------------------------------------------
class Server:
    def __init__(self, keep: bool):
        self.keep = keep
        self.proc: subprocess.Popen | None = None
        self.log_path = WORK / 'smog-server.log'
        self.bin_settings = WEB / 'bin' / 'Debug' / 'net9.0' / 'appsettings.json'
        self.saved_settings: str | None = None

    @staticmethod
    def connection_string() -> str:
        out = subprocess.run(['dotnet', 'user-secrets', 'list'], cwd=WEB, capture_output=True, text=True).stdout
        m = re.search(r'^ConnectionStrings:Smog = (.+)$', out, re.M)
        if not m:
            raise SystemExit('No ConnectionStrings:Smog user secret. See docs/user-secrets.md.')
        cs = m.group(1).strip()
        return re.sub(r'(Initial Catalog|Database)=[^;]+', rf'\1={DATABASE}', cs, flags=re.I)

    @staticmethod
    def sql_server(cs: str) -> str:
        return re.search(r'(?:Data Source|Server)=([^;]+)', cs, re.I).group(1)

    def start(self) -> None:
        cs = self.connection_string()
        server = self.sql_server(cs)
        sig = subprocess.run(['sqlcmd', '-S', server, '-E', '-d', DATABASE, '-h', '-1', '-W', '-Q',
                              'set nocount on; exec util.uspGetDatabaseSignature'],
                             capture_output=True, text=True, check=True).stdout.strip().splitlines()[0].strip()
        self.server = server
        if self.keep:
            log('Using the SMOG already running.')
            return
        log('Building SMOG...')
        subprocess.run(['dotnet', 'build', '-nologo', '-v', 'q'], cwd=WEB, check=True, capture_output=True)
        # The "database changed" banner compares the deployed appsettings.json with the database. Point the build
        # output's copy (not the source file) at SMOG_Demo's signature while recording; restored in stop().
        self.saved_settings = self.bin_settings.read_text(encoding='utf-8')
        self.bin_settings.write_text(re.sub(r'"DatabaseSignature": "[^"]*"', f'"DatabaseSignature": "{sig}"',
                                            self.saved_settings), encoding='utf-8')
        env = dict(os.environ, ConnectionStrings__Smog=cs,
                   Auditing__SpoolPath=str(WEB / 'App_Data' / 'Demo-audit'))
        self.log_path.parent.mkdir(parents=True, exist_ok=True)
        self.logf = open(self.log_path, 'w', encoding='utf-8')
        log('Starting SMOG against SMOG_Demo...')
        self.proc = subprocess.Popen(['dotnet', 'run', '--no-build', '--launch-profile', 'http'], cwd=WEB, env=env,
                                     stdout=self.logf, stderr=subprocess.STDOUT)
        for _ in range(120):
            time.sleep(1)
            text = self.log_path.read_text(encoding='utf-8', errors='ignore')
            if 'Now listening on' in text:
                return
            if self.proc.poll() is not None:
                raise SystemExit('SMOG stopped while starting:\n' + text[-3000:])
        raise SystemExit('SMOG did not start in time.')

    def mark(self) -> int:
        return len(self.read_log())

    def read_log(self) -> str:
        path = self.log_path if not self.keep else pathlib.Path(os.environ.get('SMOG_SERVER_LOG', self.log_path))
        return path.read_text(encoding='utf-8', errors='ignore')

    async def code(self, kind: str, mark: int) -> str:
        """The latest Development code written to the server log after `mark` ('one-time' or 'password reset')."""
        for _ in range(80):
            found = re.findall(r'DEVELOPMENT ' + kind + r' code for \S+: (\S+)', self.read_log()[mark:])
            if found:
                return found[-1]
            await asyncio.sleep(0.25)
        raise RuntimeError(f'No {kind} code appeared in the server log.')

    def stop(self) -> None:
        if self.proc and self.proc.poll() is None:
            subprocess.run(['taskkill', '/PID', str(self.proc.pid), '/T', '/F'], capture_output=True)
        if self.saved_settings is not None:
            self.bin_settings.write_text(self.saved_settings, encoding='utf-8')


# ---------------------------------------------------------------------------------------------------------------
# In-page helpers: a visible cursor, click ripples and chapter titles (the recording has no real mouse pointer)
# ---------------------------------------------------------------------------------------------------------------
OVERLAY_JS = r"""
(() => {
  if (window.__tut) return; window.__tut = true;
  const install = () => {
    const root = document.documentElement;
    const c = document.createElement('div');
    c.innerHTML = '<svg width="30" height="30" viewBox="0 0 28 28"><path d="M4 2 L4 22.5 L9.2 17.4 L13 26 L16.8 24.3 L13.1 15.9 L20.4 15.9 Z" fill="#111" stroke="#fff" stroke-width="1.7" stroke-linejoin="round"/></svg>';
    Object.assign(c.style, {position:'fixed', left:'0', top:'0', width:'30px', height:'30px', zIndex:2147483647,
      pointerEvents:'none', filter:'drop-shadow(0 2px 3px rgba(0,0,0,.35))', willChange:'transform'});
    const p = JSON.parse(sessionStorage.getItem('__tutPos') || '[800,450]');
    c.style.transform = `translate(${p[0]-4}px,${p[1]-2}px)`;
    root.appendChild(c);
    window.__tutMove = (x, y, ms) => {
      c.style.transition = `transform ${ms}ms cubic-bezier(.45,0,.2,1)`;
      c.style.transform = `translate(${x-4}px,${y-2}px)`;
      sessionStorage.setItem('__tutPos', JSON.stringify([x, y]));
    };
    window.__tutClick = (x, y) => {
      const r = document.createElement('div');
      Object.assign(r.style, {position:'fixed', left:(x-20)+'px', top:(y-20)+'px', width:'40px', height:'40px',
        borderRadius:'50%', background:'rgba(255,190,46,.6)', zIndex:2147483646, pointerEvents:'none',
        transition:'transform .5s ease-out, opacity .5s ease-out', transform:'scale(.25)'});
      root.appendChild(r);
      requestAnimationFrame(() => requestAnimationFrame(() => { r.style.transform = 'scale(1.5)'; r.style.opacity = '0'; }));
      setTimeout(() => r.remove(), 700);
    };
    window.__tutChapter = (num, title) => {
      document.querySelectorAll('.__tut-ch').forEach(e => e.remove());
      const b = document.createElement('div'); b.className = '__tut-ch';
      b.innerHTML = `<span style="display:block;font:700 15px/1.2 'Source Sans Pro',system-ui,sans-serif;letter-spacing:.12em;text-transform:uppercase;color:#ffbe2e">Part ${num}</span>`
                  + `<span style="display:block;font:700 30px/1.2 'Source Sans Pro',system-ui,sans-serif;color:#fff;margin-top:4px">${title}</span>`;
      Object.assign(b.style, {position:'fixed', left:'40px', bottom:'60px', zIndex:2147483645, pointerEvents:'none',
        background:'rgba(0,81,59,.94)', padding:'16px 26px 18px', borderRadius:'14px', borderLeft:'6px solid #ffbe2e',
        boxShadow:'0 12px 30px rgba(0,0,0,.35)', opacity:'0', transform:'translateY(16px)', transition:'opacity .5s, transform .5s'});
      root.appendChild(b);
      requestAnimationFrame(() => requestAnimationFrame(() => { b.style.opacity = '1'; b.style.transform = 'none'; }));
      setTimeout(() => { b.style.opacity = '0'; b.style.transform = 'translateY(16px)'; }, 4800);
      setTimeout(() => b.remove(), 5600);
    };
  };
  if (document.documentElement) install(); else document.addEventListener('DOMContentLoaded', install);
})();
"""

TITLE_HTML = """<!DOCTYPE html><html><head><meta charset="utf-8"><style>
html,body{{margin:0;height:100%;font-family:'Source Sans Pro','Segoe UI',system-ui,sans-serif}}
body{{background:radial-gradient(ellipse at 30% 20%,#0b7a5a 0%,#00513b 45%,#063826 100%);color:#fff;display:flex;align-items:center}}
.w{{padding:0 120px;max-width:1300px}}
.k{{font-weight:700;letter-spacing:.16em;text-transform:uppercase;color:#ffbe2e;font-size:22px}}
h1{{font-size:74px;line-height:1.05;margin:.2em 0 .25em}}
p{{font-size:28px;line-height:1.4;color:#e3f2ec;margin:0 0 28px}}
ol{{columns:2;font-size:25px;line-height:1.6;color:#fff;padding-left:1.3em;margin:0}}
.logo{{display:inline-flex;align-items:center;gap:18px;margin-bottom:28px}}
.logo b{{width:72px;height:72px;border-radius:16px;background:#fff;color:#00513b;display:grid;place-items:center;font-size:40px}}
.logo span{{font-size:30px;font-weight:900;letter-spacing:.02em}}
</style></head><body><div class="w">
<div class="logo"><b>&#10003;</b><span>SMOG</span></div>
<div class="k">{kicker}</div><h1>{title}</h1><p>{text}</p>{extra}</div></body></html>"""


class Director:
    """Runs the scenes: narration timing, cursor movement, clicks and typing."""

    def __init__(self, page: Page, server: Server, voices: dict, dry: bool):
        self.page, self.server, self.voices, self.dry = page, server, voices, dry
        self.cues: list[tuple[str, float, float]] = []     # (line key, wall-clock start, duration)
        self.chapters: list[tuple[str, float]] = []
        self._end = 0.0
        self.state: dict = {}

    # ---- narration ------------------------------------------------------------------------------------------
    async def say(self, key: str) -> None:
        """Start a narration line now; the scene's actions run while it plays. Call wait() to let it finish."""
        await self.wait(0.25)
        if key not in scenes.LINES:
            raise KeyError(key)
        if self.dry:
            log(f'  say {key}')
            return
        dur = self.voices[key][1]
        now = time.time()
        self.cues.append((key, now, dur))
        self._end = now + dur

    async def wait(self, pad: float = 0.45) -> None:
        if self.dry:
            return
        left = self._end + pad - time.time()
        if left > 0:
            await asyncio.sleep(left)

    async def line(self, key: str, pad: float = 0.45) -> None:
        await self.say(key)
        await self.wait(pad)

    async def pause(self, seconds: float) -> None:
        await asyncio.sleep(seconds * (0.15 if self.dry else 1))

    async def chapter(self, num: int, title: str) -> None:
        await self.wait(0.3)
        self.chapters.append((f'{num}. {title}', time.time()))
        await self.page.evaluate('([n, t]) => window.__tutChapter && window.__tutChapter(n, t)', [num, title])

    async def title_card(self, kicker: str, title: str, text: str, extra: str = '') -> None:
        html = TITLE_HTML.format(kicker=kicker, title=title, text=text, extra=extra)
        self.state['title_html'] = html
        await self.page.goto(BASE + '/__tutorial/title')
        await self.page.wait_for_load_state('load')

    # ---- navigation and pointer -----------------------------------------------------------------------------
    async def goto(self, path: str) -> None:
        await self.page.goto(BASE + path)
        await self.settle()

    async def settle(self) -> None:
        await self.page.wait_for_load_state('networkidle')
        await asyncio.sleep(0.2)

    async def reveal(self, loc: Locator) -> None:
        await loc.wait_for(state='visible', timeout=15000)
        moved = await loc.evaluate("""e => { const r = e.getBoundingClientRect();
            if (r.top < 90 || r.bottom > innerHeight - 50) { e.scrollIntoView({behavior: 'smooth', block: 'center'}); return true; }
            return false; }""")
        if moved:
            await asyncio.sleep(0.9 if not self.dry else 0.3)

    async def point(self, loc: Locator, ms: int = 750) -> tuple[float, float]:
        await self.reveal(loc)
        box = await loc.bounding_box()
        x, y = box['x'] + min(box['width'] / 2, 140), box['y'] + box['height'] / 2
        await self.page.evaluate('([x, y, ms]) => window.__tutMove && window.__tutMove(x, y, ms)', [x, y, ms])
        await self.page.mouse.move(x, y, steps=6)
        await asyncio.sleep((ms / 1000 + 0.1) * (0.2 if self.dry else 1))
        return x, y

    async def click(self, loc: Locator, ms: int = 750, wait_nav: bool = False) -> None:
        x, y = await self.point(loc, ms)
        await self.page.evaluate('([x, y]) => window.__tutClick && window.__tutClick(x, y)', [x, y])
        await asyncio.sleep(0.18)
        await loc.click()
        if wait_nav:
            await self.settle()

    async def type(self, loc: Locator, text: str, delay: int = 55, clear: bool = True) -> None:
        await self.click(loc)
        if clear:
            await loc.fill('')
        await loc.press_sequentially(text, delay=8 if self.dry else delay)
        await asyncio.sleep(0.25)

    async def fill_date(self, loc: Locator, iso: str) -> None:
        await self.click(loc)
        await loc.fill(iso)
        await asyncio.sleep(0.3)

    async def choose(self, loc: Locator, **option) -> None:
        x, y = await self.point(loc)
        await self.page.evaluate('([x, y]) => window.__tutClick && window.__tutClick(x, y)', [x, y])
        await loc.select_option(**option)
        await asyncio.sleep(0.5)

    async def tick(self, input_id: str, on: bool = True) -> None:
        """USWDS hides the real checkbox; click its label, and only if the state must change."""
        box = self.page.locator(f'[id="{input_id}"]')
        label = self.page.locator(f'label[for="{input_id}"]')
        if await box.is_checked() != on:
            await self.click(label, ms=500)
        else:
            await self.point(label, ms=400)

    async def scroll_to(self, loc: Locator, block: str = 'start') -> None:
        await loc.evaluate(f"e => e.scrollIntoView({{behavior: 'smooth', block: '{block}'}})")
        await asyncio.sleep(1.0 if not self.dry else 0.3)

    async def scroll_by(self, dy: int) -> None:
        await self.page.evaluate(f"window.scrollBy({{top: {dy}, behavior: 'smooth'}})")
        await asyncio.sleep(1.0 if not self.dry else 0.3)

    # ---- accounts -------------------------------------------------------------------------------------------
    @staticmethod
    def accounts() -> dict:
        return json.loads(SIGN_INS.read_text(encoding='utf-8'))

    @staticmethod
    def save_password(user: str, password: str, role: str | None = None) -> None:
        data = json.loads(SIGN_INS.read_text(encoding='utf-8'))
        for a in data['accounts']:
            if a['userName'] == user:
                a['password'] = password
                break
        else:
            data['accounts'].append({'userName': user, 'role': role, 'password': password})
        SIGN_INS.write_text(json.dumps(data, indent=2), encoding='utf-8')

    @classmethod
    def password(cls, user: str) -> str:
        return next(a['password'] for a in cls.accounts()['accounts'] if a['userName'] == user)


# ---------------------------------------------------------------------------------------------------------------
# Recording: every frame Chrome paints, via the DevTools screencast
# ---------------------------------------------------------------------------------------------------------------
class Recorder:
    def __init__(self, page: Page, folder: pathlib.Path):
        self.page, self.folder = page, folder
        self.frames: list[tuple[float, pathlib.Path]] = []
        self.cdp = None

    async def start(self) -> None:
        if self.folder.exists():
            shutil.rmtree(self.folder)
        self.folder.mkdir(parents=True)
        self.cdp = await self.page.context.new_cdp_session(self.page)

        async def on_frame(params):
            t = time.time()
            path = self.folder / f'{len(self.frames):06d}.jpg'
            path.write_bytes(base64.b64decode(params['data']))
            self.frames.append((t, path))
            try:
                await self.cdp.send('Page.screencastFrameAck', {'sessionId': params['sessionId']})
            except Exception:
                pass

        self.cdp.on('Page.screencastFrame', on_frame)
        await self.cdp.send('Page.startScreencast', {'format': 'jpeg', 'quality': 88, 'maxWidth': 1920,
                                                    'maxHeight': 1080, 'everyNthFrame': 1})

    async def stop(self) -> None:
        await asyncio.sleep(0.5)
        try:
            await self.cdp.send('Page.stopScreencast')
        except Exception:
            pass


# ---------------------------------------------------------------------------------------------------------------
# Assembly
# ---------------------------------------------------------------------------------------------------------------
def srt_time(s: float) -> str:
    ms = int(round(s * 1000))
    return f'{ms // 3600000:02d}:{ms // 60000 % 60:02d}:{ms // 1000 % 60:02d},{ms % 1000:03d}'


def caption_cues(text: str, start: float, dur: float) -> list[tuple[float, float, str]]:
    """Split a narration line into caption cues of at most two short lines, timed by length."""
    sentences = re.split(r'(?<=[.!?])\s+', text.strip())
    chunks: list[str] = []
    for s in sentences:
        # split long sentences into evenly sized pieces, so no cue is left with one or two stray words
        words = s.split()
        pieces = max(1, -(-len(s) // 84))
        per = -(-len(words) // pieces)
        chunks += [' '.join(words[i:i + per]) for i in range(0, len(words), per)]
    total = sum(len(c) for c in chunks) or 1
    out, t = [], start
    for c in chunks:
        d = dur * len(c) / total
        out.append((t, t + d, '\n'.join(textwrap.wrap(c, 44))))
        t += d
    return out


def save_timeline(rec: Recorder, director: Director, end_time: float) -> pathlib.Path:
    path = WORK / 'timeline.json'
    path.write_text(json.dumps({'frames': [[t, str(p)] for t, p in rec.frames], 'cues': director.cues,
                                'chapters': director.chapters, 'end': end_time,
                                'outro_at': director.state.get('outro_at')}), encoding='utf-8')
    return path


def assemble_from(path: pathlib.Path, voices: dict) -> None:
    data = json.loads(path.read_text(encoding='utf-8'))
    rec = Recorder(None, WORK / 'frames')
    rec.frames = [(t, pathlib.Path(p)) for t, p in data['frames']]
    director = Director(None, None, voices, False)
    director.cues = [tuple(c) for c in data['cues']]
    director.chapters = [tuple(c) for c in data['chapters']]
    if data.get('outro_at'):
        director.state['outro_at'] = data['outro_at']
    assemble(rec, director, voices, data['end'])


def assemble(rec: Recorder, director: Director, voices: dict, end_time: float) -> None:
    frames = sorted(rec.frames)
    if not frames:
        raise SystemExit('No frames were recorded.')
    t0 = frames[0][0]
    total = end_time - t0
    work = WORK / 'assemble'
    work.mkdir(parents=True, exist_ok=True)

    # video: one entry per painted frame, held until the next one
    lst = work / 'frames.txt'
    with open(lst, 'w', encoding='utf-8') as f:
        for i, (t, p) in enumerate(frames):
            nxt = frames[i + 1][0] if i + 1 < len(frames) else end_time
            f.write(f"file '{p.as_posix()}'\nduration {max(nxt - t, 0.001):.4f}\n")
        f.write(f"file '{frames[-1][1].as_posix()}'\n")
    video = work / 'video.mp4'
    log(f'Encoding {len(frames)} frames ({total / 60:.1f} min)...')
    subprocess.run(['ffmpeg', '-y', '-v', 'error', '-f', 'concat', '-safe', '0', '-i', str(lst),
                    '-vf', 'fps=30,scale=1920:1080:flags=lanczos,format=yuv420p', '-c:v', 'libx264', '-preset', 'slow',
                    '-crf', '19', '-tune', 'stillimage', '-t', f'{total:.3f}', str(video)], check=True)

    # narration: each line placed where it was spoken
    inputs, filters = [], []
    for i, (key, t, dur) in enumerate(director.cues):
        inputs += ['-i', str(voices[key][0])]
        ms = max(int((t - t0) * 1000), 0)
        filters.append(f'[{i}:a]aresample=48000,adelay={ms}|{ms}[a{i}]')
    mix = ''.join(f'[a{i}]' for i in range(len(director.cues)))
    filters.append(f'{mix}amix=inputs={len(director.cues)}:normalize=0:dropout_transition=0,'
                   f'apad,atrim=0:{total:.3f},loudnorm=I=-16:TP=-1.5:LRA=11[out]')
    script = work / 'audio-filter.txt'
    script.write_text(';\n'.join(filters), encoding='utf-8')
    audio = work / 'narration.m4a'
    log('Mixing narration...')
    subprocess.run(['ffmpeg', '-y', '-v', 'error', *inputs, '-/filter_complex', str(script), '-map', '[out]',
                    '-c:a', 'aac', '-b:a', '160k', '-ar', '48000', str(audio)], check=True)

    # captions and chapters
    cues = []
    for key, t, dur in director.cues:
        cues += caption_cues(scenes.LINES[key], t - t0, dur)
    with open(OUT_SRT, 'w', encoding='utf-8') as f:
        for i, (a, b, text) in enumerate(cues, 1):
            f.write(f'{i}\n{srt_time(a)} --> {srt_time(b)}\n{text}\n\n')
    # Chapter times go to a text file beside the video, not into the MP4: ffmpeg 9 writes a broken chapter track
    # when an MP4 also carries a caption track, and the captions matter more.
    meta = work / 'metadata.txt'
    meta.write_text(';FFMETADATA1\ntitle=SMOG tutorial\nartist=SMOG\n', encoding='utf-8')
    marks = [('Introduction', t0)] + director.chapters + [('Summary', director.state.get('outro_at', end_time))]
    marks = sorted({m[1]: m for m in marks}.values(), key=lambda m: m[1])
    with open(OUT_DIR / 'SMOG-Tutorial-chapters.txt', 'w', encoding='utf-8') as f:
        for title, t in marks:
            sec = int(t - t0)
            f.write(f'{sec // 60}:{sec % 60:02d}  {title}\n')

    log('Writing the MP4...')
    OUT_DIR.mkdir(parents=True, exist_ok=True)
    subprocess.run(['ffmpeg', '-y', '-v', 'error', '-i', str(video), '-i', str(audio), '-i', str(OUT_SRT),
                    '-f', 'ffmetadata', '-i', str(meta), '-map', '0:v', '-map', '1:a', '-map', '2:s',
                    '-map_metadata', '3', '-map_chapters', '-1','-c:v', 'copy', '-c:a', 'copy', '-c:s', 'mov_text',
                    '-metadata:s:a:0', 'language=eng', '-metadata:s:s:0', 'language=eng',
                    '-metadata:s:s:0', 'title=English', '-disposition:s:0', 'default',
                    '-movflags', '+faststart', str(OUT_MP4)], check=True)
    log(f'Done: {OUT_MP4} ({OUT_MP4.stat().st_size / 1e6:.1f} MB, {media_duration(OUT_MP4) / 60:.1f} min)')


# ---------------------------------------------------------------------------------------------------------------
async def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument('--chapters', help='comma-separated chapter numbers to record (default: all)')
    ap.add_argument('--dry', action='store_true')
    ap.add_argument('--keep-server', action='store_true')
    ap.add_argument('--headed', action='store_true')
    ap.add_argument('--assemble-only', action='store_true', help='rebuild the MP4 from the last recording')
    args = ap.parse_args()
    only = {int(c) for c in args.chapters.split(',')} if args.chapters else None

    WORK.mkdir(parents=True, exist_ok=True)
    voices = {} if args.dry else await voice_lines(scenes.LINES)
    if voices:
        log(f'Narration ready: {len(voices)} lines, {sum(v[1] for v in voices.values()) / 60:.1f} min of speech.')

    if args.assemble_only:
        assemble_from(WORK / 'timeline.json', voices)
        return
    server = Server(args.keep_server)
    server.start()
    try:
        async with async_playwright() as p:
            browser = await p.chromium.launch(channel='chrome', headless=not args.headed,
                                              args=['--hide-scrollbars', '--force-color-profile=srgb'])
            ctx = await browser.new_context(viewport={'width': VIEW_W, 'height': VIEW_H}, device_scale_factor=SCALE,
                                            bypass_csp=True, locale='en-US', timezone_id='America/New_York')
            await ctx.add_init_script(OVERLAY_JS)
            page = await ctx.new_page()
            page.set_default_timeout(20000)
            director = Director(page, server, voices, args.dry)
            await page.route(BASE + '/__tutorial/title', lambda route: route.fulfill(
                status=200, content_type='text/html', body=director.state['title_html']))
            await page.goto(BASE + '/Account/Login')
            rec = Recorder(page, WORK / 'frames')
            if not args.dry:
                await rec.start()
            await scenes.run(director, only)
            await director.wait(1.2)
            end = time.time()
            if not args.dry:
                await rec.stop()
            await browser.close()
        if not args.dry:
            assemble_from(save_timeline(rec, director, end), voices)
    finally:
        server.stop()


if __name__ == '__main__':
    sys.path.insert(0, str(pathlib.Path(__file__).parent))
    asyncio.run(main())
