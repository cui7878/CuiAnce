#!/usr/bin/env python3
"""LinkParse backend — parse/download API for the LinkParse iOS app and future NAS.

Endpoints (all require header X-API-Token except /health):
  GET  /health                 -> {"ok": true, "version": ...}
  POST /parse   {url}          -> title, thumbnail, platform, formats[{id,label,url,height,watermark}]
  POST /download {url, format_id?, target?}  -> task created (target: sentinel|pc|nas_webdav|nas_smb)
  GET  /tasks                  -> task list
  GET  /tasks/{id}             -> task detail
  GET  /openapi.json           -> OpenAPI 3 spec
Config: /opt/linkparse/config.json (token, listen, targets, webhook_url)
"""
import json, os, re, subprocess, threading, time, uuid, urllib.request, urllib.parse, urllib.error
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

BASE = os.path.dirname(os.path.abspath(__file__))
CFG_PATH = os.path.join(BASE, "config.json")
TASKS_PATH = os.path.join(BASE, "tasks.json")
DL_DIR = os.environ.get("LINKPARSE_DL", "/var/www/sr/dl")
import shutil, sys
YTDLP = shutil.which("yt-dlp") or os.path.expanduser("~/.local/bin/yt-dlp")
if not os.path.exists(YTDLP) and not shutil.which(YTDLP):
    YTDLP = sys.executable  # fallback: run as module (handled in run_ytdlp_json)
ARIA2 = "aria2c"
VERSION = "1.0.0"

def load_cfg():
    with open(CFG_PATH) as f: return json.load(f)

CFG = load_cfg()
TASKS = {}
LOCK = threading.Lock()

def save_tasks():
    with open(TASKS_PATH, "w") as f: json.dump(TASKS, f, ensure_ascii=False, indent=1)

def load_tasks():
    global TASKS
    if os.path.exists(TASKS_PATH):
        try: TASKS = json.load(open(TASKS_PATH))
        except Exception: TASKS = {}

# ---------- platform / watermark logic ----------
WM_HINTS = ["playwm", "watermark", "wm=", "logo", "水印"]
def classify_watermark(fmt_url, fmt_note, platform):
    u = (fmt_url or "").lower()
    note = (fmt_note or "").lower()
    if any(h in u for h in WM_HINTS) or "watermark" in note: return "watermarked"
    return "clean"

def douyin_clean_url(u):
    # Douyin watermarked playback host path uses playwm; clean is play.
    return u.replace("playwm", "play") if u else u

def run_ytdlp_json(url):
    base = [YTDLP, "-m", "yt_dlp"] if YTDLP == sys.executable else [YTDLP]
    cmd = base + ["-J", "--no-warnings", "--no-playlist"]
    ck = CFG.get("cookies_file")
    if ck and os.path.exists(ck): cmd += ["--cookies", ck]
    cmd.append(url)
    p = subprocess.run(cmd, capture_output=True, text=True, timeout=120)
    if p.returncode != 0:
        raise RuntimeError((p.stderr or p.stdout)[-500:])
    return json.loads(p.stdout)

MOBILE_UA = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1"

def douyin_via_iesdouyin(url):
    """Resolve Douyin share/short links via iesdouyin SSR page; returns clean (play) + watermarked (playwm) formats."""
    # resolve short link to video id
    req = urllib.request.Request(url, headers={"User-Agent": MOBILE_UA})
    try:
        with urllib.request.urlopen(req, timeout=30) as r:
            final = r.geturl()
    except urllib.error.HTTPError as e:
        final = e.geturl() or url
    m = re.search(r"/video/(\d+)", final) or re.search(r"/video/(\d+)", url)
    if not m: return None
    vid = m.group(1)
    page = f"https://www.iesdouyin.com/share/video/{vid}/"
    req = urllib.request.Request(page, headers={"User-Agent": MOBILE_UA})
    html = urllib.request.urlopen(req, timeout=30).read().decode("utf-8", "ignore")
    mm = re.search(r"window\._ROUTER_DATA\s*=\s*(\{.*?\})\s*</script>", html, re.S)
    if not mm: return None
    data = json.loads(mm.group(1))
    s = json.dumps(data)
    if '"filter_list"' in s and '"play_addr"' not in s:
        raise RuntimeError("该抖音视频不可见（作者限制/审核中/已删除），无法解析")
    found = {}
    def walk(o):
        if isinstance(o, dict):
            for k, v in o.items():
                if k in ("play_addr", "desc", "cover", "duration", "nickname") and k not in found:
                    found[k] = v
                walk(v)
        elif isinstance(o, list):
            for v in o: walk(v)
    walk(data)
    pa = found.get("play_addr")
    if not pa or not pa.get("url_list"): return None
    wm_url = pa["url_list"][0]
    clean_url = douyin_clean_url(wm_url)
    fmts = [{"id": "clean", "label": "MP4 · 无水印", "url": clean_url, "height": None,
             "watermark": "clean", "filesize": None, "ext": "mp4"}]
    if wm_url != clean_url:
        fmts.append({"id": "wm", "label": "MP4 · 带水印", "url": wm_url, "height": None,
                     "watermark": "watermarked", "filesize": None, "ext": "mp4"})
    cover = None
    cov = found.get("cover")
    if isinstance(cov, dict) and cov.get("url_list"): cover = cov["url_list"][0]
    return {"title": found.get("desc") or f"抖音视频 {vid}", "thumbnail": cover, "platform": "Douyin",
            "duration": (found.get("duration") or 0) / 1000 if found.get("duration") else None,
            "formats": fmts, "webpage_url": page}

def github_release(url):
    m = re.match(r"https?://github\.com/([^/]+)/([^/]+)/releases(?:/tag/([^/?#]+))?", url)
    if not m: return None
    owner, repo, tag = m.group(1), m.group(2), m.group(3)
    api = f"https://api.github.com/repos/{owner}/{repo}/releases" + (f"/tags/{tag}" if tag else "/latest")
    req = urllib.request.Request(api, headers={"User-Agent": "LinkParse/1.0"})
    data = json.load(urllib.request.urlopen(req, timeout=30))
    fmts = [{"id": a["name"], "label": f"{a['name']} ({a['size']//1024} KB)",
             "url": a["browser_download_url"], "height": None, "watermark": "clean",
             "filesize": a["size"], "ext": a["name"].rsplit(".",1)[-1]} for a in data.get("assets", [])]
    return {"title": f"{owner}/{repo} {data.get('tag_name','')}", "thumbnail": None,
            "platform": "GitHub", "duration": None, "formats": fmts, "webpage_url": url}

def parse_url(url):
    url = url.strip()
    if url.startswith("magnet:"):
        return {"title": "磁力链接", "thumbnail": None, "platform": "Magnet", "duration": None,
                "formats": [{"id": "magnet", "label": "磁力下载 (aria2)", "url": url, "height": None,
                             "watermark": "clean", "filesize": None, "ext": None}], "webpage_url": url}
    gh = github_release(url)
    if gh: return gh
    if "douyin.com" in url or "iesdouyin.com" in url:
        dy = douyin_via_iesdouyin(url)  # raises with a clear message for invisible videos
        if dy: return dy
    try:
        info = run_ytdlp_json(url)
    except Exception as e:
        relay = CFG.get("pc_relay_url")
        if relay:
            return relay_parse(relay, url, e)
        raise
    platform = info.get("extractor_key") or info.get("extractor") or "Web"
    fmts = []
    for f in info.get("formats", []):
        fu = f.get("url")
        if not fu: continue
        wm = classify_watermark(fu, f.get("format_note"), platform)
        if platform.lower().startswith("douyin") or "douyin" in url:
            clean = douyin_clean_url(fu)
            if clean != fu:
                fmts.append({"id": str(f.get("format_id"))+"-clean", "label": fmt_label(f)+" · 无水印",
                             "url": clean, "height": f.get("height"), "watermark": "clean",
                             "filesize": f.get("filesize") or f.get("filesize_approx"), "ext": f.get("ext")})
                wm = "watermarked"
        fmts.append({"id": str(f.get("format_id")), "label": fmt_label(f) + (" · 带水印" if wm=="watermarked" else " · 无水印"),
                     "url": fu, "height": f.get("height"), "watermark": wm,
                     "filesize": f.get("filesize") or f.get("filesize_approx"), "ext": f.get("ext")})
    # sort: clean first, then height desc
    fmts.sort(key=lambda x: (0 if x["watermark"]=="clean" else 1, -(x["height"] or 0)))
    if not fmts and info.get("url"):
        fmts = [{"id": "direct", "label": "直链", "url": info["url"], "height": info.get("height"),
                 "watermark": "clean", "filesize": None, "ext": info.get("ext")}]
    return {"title": info.get("title"), "thumbnail": info.get("thumbnail"), "platform": platform,
            "duration": info.get("duration"), "formats": fmts, "webpage_url": info.get("webpage_url") or url}


def relay_parse(relay, url, orig_err):
    """Fallback: ask the PC relay (China IP) to parse; used for Bilibili/Xiaohongshu region blocks."""
    try:
        req = urllib.request.Request(relay.rstrip("/") + "/parse",
            data=json.dumps({"url": url}).encode(),
            headers={"Content-Type": "application/json", "X-API-Token": CFG.get("pc_relay_token", CFG["token"])})
        return json.load(urllib.request.urlopen(req, timeout=150))
    except Exception:
        raise orig_err

def fmt_label(f):
    h = f.get("height"); ext = f.get("ext") or ""
    note = f.get("format_note") or ""
    return f"{h}p {ext} {note}".strip() if h else f"{ext} {note}".strip() or str(f.get("format_id"))

# ---------- download tasks ----------
def webhook(task):
    wh = CFG.get("webhook_url")
    if not wh: return
    try:
        req = urllib.request.Request(wh, data=json.dumps(task).encode(),
            headers={"Content-Type": "application/json", "User-Agent": "LinkParse/1.0"})
        urllib.request.urlopen(req, timeout=10)
    except Exception: pass

def run_download(tid):
    with LOCK: t = TASKS[tid]
    t["status"] = "downloading"; save_tasks()
    try:
        os.makedirs(DL_DIR, exist_ok=True)
        out = os.path.join(DL_DIR, tid)
        os.makedirs(out, exist_ok=True)
        url, fmt_url = t["url"], t.get("format_url")
        if url.startswith("magnet:") or (fmt_url and fmt_url.startswith("magnet:")):
            cmd = [ARIA2, "--seed-time=0", "-d", out, url]
        elif fmt_url:
            path_ext = urllib.parse.urlparse(fmt_url).path.rsplit(".", 1)[-1].lower()
            if len(path_ext) <= 5 and path_ext.isalnum() and "/" not in path_ext and path_ext not in ("", "html"):
                cmd = [ARIA2, "-x", "8", "-s", "8", "-d", out, fmt_url]
            else:
                ext = (t.get("format_ext") or "mp4").lstrip(".")
                cmd = [ARIA2, "-x", "8", "-s", "8", "-d", out, "-o", f"video-{tid}.{ext}", fmt_url]
        else:
            cmd = [YTDLP, "--no-warnings", "-o", os.path.join(out, "%(title)s.%(ext)s"), url]
        p = subprocess.run(cmd, capture_output=True, text=True, timeout=3600)
        files = []
        for root, _, fs in os.walk(out):
            for fn in fs:
                fp = os.path.join(root, fn)
                files.append({"name": fn, "size": os.path.getsize(fp),
                              "url": f"https://sr.xolny.com/dl/{tid}/{urllib.parse.quote(fn)}"})
        t["files"] = files
        t["status"] = "done" if p.returncode == 0 and files else "failed"
        t["error"] = None if t["status"] == "done" else (p.stderr or p.stdout)[-400:]
        # NAS forward
        tgt = t.get("target", "sentinel")
        if t["status"] == "done" and tgt.startswith("nas_"):
            t["nas_result"] = forward_nas(tgt, out, files)
    except Exception as e:
        t["status"] = "failed"; t["error"] = str(e)[:400]
    t["finished_at"] = int(time.time()); save_tasks(); webhook(t)

def forward_nas(tgt, outdir, files):
    conf = CFG.get("targets", {}).get(tgt)
    if not conf or not conf.get("enabled"):
        return "target not configured"
    try:
        if tgt == "nas_webdav":
            import base64
            auth = base64.b64encode(f"{conf['username']}:{conf['password']}".encode()).decode()
            for f in files:
                data = open(os.path.join(outdir, f["name"]), "rb").read()
                req = urllib.request.Request(conf["url"].rstrip("/") + "/" + urllib.parse.quote(f["name"]),
                    data=data, method="PUT", headers={"Authorization": "Basic " + auth})
                urllib.request.urlopen(req, timeout=300)
            return "uploaded"
        if tgt == "nas_smb":
            dest = conf["mount_path"]
            os.makedirs(dest, exist_ok=True)
            for f in files:
                subprocess.run(["cp", os.path.join(outdir, f["name"]), dest], check=True)
            return "copied"
    except Exception as e:
        return f"failed: {e}"[:200]
    return "unknown target"

def friendly_error(msg):
    if "XiaoHongShu" in msg and "No video formats" in msg:
        return "小红书该笔记未取到视频流（图文笔记或需带 xsec_token 的分享链接）；请用 App「分享→复制链接」的完整链接重试"
    if "Fresh cookies" in msg:
        return "该平台需要登录 Cookie 才能解析，请稍后再试或换分享短链"
    if "412" in msg:
        return "平台风控拦截（412），请稍后再试"
    if "Unsupported URL" in msg:
        return "暂不支持该链接类型"
    return msg[:500]

# ---------- HTTP ----------
OPENAPI = {"openapi": "3.0.0", "info": {"title": "LinkParse API", "version": VERSION},
 "paths": {"/health": {"get": {"summary": "health check"}},
  "/parse": {"post": {"summary": "parse a link", "requestBody": {"content": {"application/json": {"schema": {"type": "object", "properties": {"url": {"type": "string"}}}}}}}},
  "/download": {"post": {"summary": "create download task", "requestBody": {"content": {"application/json": {"schema": {"type": "object", "properties": {"url": {"type": "string"}, "format_id": {"type": "string"}, "target": {"type": "string", "enum": ["sentinel", "pc", "nas_webdav", "nas_smb"]}}}}}}}},
  "/tasks": {"get": {"summary": "list tasks"}}, "/tasks/{id}": {"get": {"summary": "task detail"}}}}

class H(BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def send_json(self, code, obj):
        body = json.dumps(obj, ensure_ascii=False).encode()
        self.send_response(code); self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body))); self.end_headers(); self.wfile.write(body)
    def authed(self):
        return self.headers.get("X-API-Token") == CFG["token"]
    def do_GET(self):
        p = urllib.parse.urlparse(self.path).path
        if p == "/health": return self.send_json(200, {"ok": True, "version": VERSION})
        if p == "/openapi.json": return self.send_json(200, OPENAPI)
        if not self.authed(): return self.send_json(401, {"error": "bad token"})
        if p == "/tasks":
            with LOCK: return self.send_json(200, {"tasks": list(TASKS.values())})
        m = re.match(r"/tasks/([\w-]+)$", p)
        if m:
            with LOCK: t = TASKS.get(m.group(1))
            return self.send_json(200 if t else 404, t or {"error": "not found"})
        return self.send_json(404, {"error": "not found"})
    def do_POST(self):
        p = urllib.parse.urlparse(self.path).path
        if not self.authed(): return self.send_json(401, {"error": "bad token"})
        try: body = json.loads(self.rfile.read(int(self.headers.get("Content-Length", 0))) or b"{}")
        except Exception: return self.send_json(400, {"error": "bad json"})
        url = (body.get("url") or "").strip()
        if not url: return self.send_json(400, {"error": "url required"})
        if p == "/parse":
            try: return self.send_json(200, parse_url(url))
            except Exception as e: return self.send_json(502, {"error": friendly_error(str(e))})
        if p == "/download":
            fmt_url = body.get("format_url")
            fmt_ext = body.get("format_ext")
            if not fmt_url:
                try:
                    r = parse_url(url)
                    fid = body.get("format_id")
                    pick = next((f for f in r["formats"] if f["id"] == fid), r["formats"][0] if r["formats"] else None)
                    fmt_url = pick["url"] if pick else None
                    fmt_ext = pick["ext"] if pick else None
                except Exception as e: return self.send_json(502, {"error": str(e)[:500]})
            tid = uuid.uuid4().hex[:12]
            t = {"id": tid, "url": url, "format_url": fmt_url, "format_ext": fmt_ext, "target": body.get("target", "sentinel"),
                 "status": "queued", "created_at": int(time.time()), "files": []}
            with LOCK: TASKS[tid] = t; save_tasks()
            threading.Thread(target=run_download, args=(tid,), daemon=True).start()
            return self.send_json(201, t)
        return self.send_json(404, {"error": "not found"})

if __name__ == "__main__":
    load_tasks()
    addr = (CFG.get("listen_host", "127.0.0.1"), int(CFG.get("listen_port", 8710)))
    print(f"LinkParse {VERSION} on {addr}")
    ThreadingHTTPServer(addr, H).serve_forever()
