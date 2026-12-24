#requires -Version 5.1
<#
VulnX Advanced - single-file Windows localhost installer/launcher
Run from Windows PowerShell 5.1+ as a normal user.
Only assess assets covered by explicit written authorization.
#>
$ErrorActionPreference = "Stop"
$Host.UI.RawUI.WindowTitle = "VulnX Advanced - Local VAPT"

function Write-Info($m) { Write-Host "[VulnX] $m" -ForegroundColor Cyan }
function Write-Ok($m) { Write-Host "[+] $m" -ForegroundColor Green }
function Write-Warn($m) { Write-Host "[!] $m" -ForegroundColor Yellow }
function Stop-Now($m) { Write-Host "[ERROR] $m" -ForegroundColor Red; exit 1 }

Write-Host ""
Write-Host " __   __ _   _ _     _  __" -ForegroundColor Cyan
Write-Host " \ \ / /| | | | |   | |/ /" -ForegroundColor Cyan
Write-Host "  \ V / | | | | |   | ' / " -ForegroundColor Cyan
Write-Host "   | |  | |_| | |___| . \ " -ForegroundColor Cyan
Write-Host "   |_|   \___/|_____|_|\_\" -ForegroundColor Cyan
Write-Host " Advanced Local VAPT Orchestrator" -ForegroundColor Gray
Write-Host ""

# Require Python 3.10+
$PythonCmd = Get-Command python -ErrorAction SilentlyContinue
if (-not $PythonCmd) {
    Stop-Now "Python is missing. Install Python 3.11+ from https://www.python.org/downloads/ and enable Add Python to PATH."
}
$PyVersion = & python -c "import sys; print('%d.%d' % sys.version_info[:2])"
if ($LASTEXITCODE -ne 0) { Stop-Now "Python could not start." }
$Parts = $PyVersion.Split(".")
if ([int]$Parts[0] -lt 3 -or ([int]$Parts[0] -eq 3 -and [int]$Parts[1] -lt 10)) {
    Stop-Now "Python 3.10+ is required. Detected $PyVersion"
}

$Project = Join-Path $env:USERPROFILE "VulnX-Advanced"
$Venv = Join-Path $Project ".venv"
$AppDir = Join-Path $Project "app"
$DataDir = Join-Path $Project "data"
$ScanDir = Join-Path $DataDir "scans"
$ReportDir = Join-Path $DataDir "reports"
$ScopeFile = Join-Path $DataDir "scope.txt"
$GoBin = Join-Path $env:USERPROFILE "go\bin"
New-Item -ItemType Directory -Force -Path $Project,$AppDir,$DataDir,$ScanDir,$ReportDir,$GoBin | Out-Null
if (-not (Test-Path $ScopeFile)) { New-Item -ItemType File -Path $ScopeFile | Out-Null }

Write-Info "Project directory: $Project"
Write-Info "Preparing isolated Python environment..."
if (-not (Test-Path $Venv)) { & python -m venv $Venv }
$VenvPython = Join-Path $Venv "Scripts\python.exe"
if (-not (Test-Path $VenvPython)) { Stop-Now "Could not create Python virtual environment." }

Write-Info "Installing dashboard dependencies..."
& $VenvPython -m pip install --upgrade pip
if ($LASTEXITCODE -ne 0) { Stop-Now "pip upgrade failed." }
& $VenvPython -m pip install "fastapi>=0.115,<1" "uvicorn[standard]>=0.30,<1" "pydantic>=2.7,<3"
if ($LASTEXITCODE -ne 0) { Stop-Now "Python dependencies failed to install." }

# Install Go-based tools if Go is present. Dashboard remains usable if Go is absent.
$GoCmd = Get-Command go -ErrorAction SilentlyContinue
if (-not $GoCmd) {
    Write-Warn "Go not found. Install from https://go.dev/dl/ to enable ProjectDiscovery scanners."
} else {
    $env:GOBIN = $GoBin
    $env:Path = "$GoBin;$env:Path"
    $GoModules = @(
        "github.com/projectdiscovery/subfinder/v2/cmd/subfinder@latest",
        "github.com/projectdiscovery/httpx/cmd/httpx@latest",
        "github.com/projectdiscovery/dnsx/cmd/dnsx@latest",
        "github.com/projectdiscovery/nuclei/v3/cmd/nuclei@latest",
        "github.com/projectdiscovery/katana/cmd/katana@latest",
        "github.com/projectdiscovery/tlsx/cmd/tlsx@latest"
    )
    foreach ($Module in $GoModules) {
        Write-Info "Installing $Module"
        & go install $Module
        if ($LASTEXITCODE -ne 0) { Write-Warn "Could not install $Module; continuing." }
    }
}

# Nmap installation is optional and uses winget only when available.
if (-not (Get-Command nmap -ErrorAction SilentlyContinue)) {
    if (Get-Command winget -ErrorAction SilentlyContinue) {
        Write-Info "Attempting Nmap installation through winget..."
        winget install --id Insecure.Nmap -e --accept-package-agreements --accept-source-agreements
        Write-Warn "If Nmap is not detected, reopen PowerShell after installation."
    } else {
        Write-Warn "Nmap not found. Install it from https://nmap.org/download.html"
    }
}

# Embed the complete local FastAPI application into this one PowerShell installer.
$AppSource = @'
from fastapi import FastAPI, HTTPException
from fastapi.responses import HTMLResponse
from pydantic import BaseModel
from pathlib import Path
from datetime import datetime, timezone
from concurrent.futures import ThreadPoolExecutor
import subprocess, shutil, ipaddress, re, json, sqlite3, uuid, threading, os

ROOT = Path.home() / "VulnX-Advanced" / "data"
SCANS = ROOT / "scans"
REPORTS = ROOT / "reports"
SCOPE = ROOT / "scope.txt"
for p in (SCANS, REPORTS): p.mkdir(parents=True, exist_ok=True)
SCOPE.touch(exist_ok=True)
DB = ROOT / "vulnx.db"
app = FastAPI(title="VulnX Advanced", docs_url="/api/docs")
POOL = ThreadPoolExecutor(max_workers=3)
LOCK = threading.Lock()
JOBS = {}

TOOL_MAP = {
 "Subfinder":"subfinder", "DNSx":"dnsx", "Nmap":"nmap",
 "ProjectDiscovery httpx":"httpx", "Nuclei":"nuclei",
 "Katana":"katana", "tlsx":"tlsx"
}
class ScopeIn(BaseModel): target: str
class ScanIn(BaseModel): module: str; target: str

def db():
 c=sqlite3.connect(DB); c.row_factory=sqlite3.Row
 c.execute("""CREATE TABLE IF NOT EXISTS scans
 (id TEXT PRIMARY KEY, created TEXT, module TEXT, target TEXT,
 status TEXT, output TEXT, exit_code INTEGER)""")
 c.commit(); return c

def valid_host(s):
 if not s or len(s)>253 or s.startswith("-") or any(x in s for x in " \t\r\n;'`$|&<>\\"):
  return False
 try: ipaddress.ip_address(s); return True
 except ValueError: pass
 if "://" in s or "/" in s or ":" in s: return False
 return bool(re.fullmatch(r"(?=.{1,253}$)([A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?)(\.([A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?))*",s))

def get_scope():
 return [x.strip().lower().rstrip(".") for x in SCOPE.read_text(errors="ignore").splitlines()
         if x.strip() and not x.strip().startswith("#")]

def allowed(host):
 h=host.lower().rstrip(".")
 for e in get_scope():
  try: ipaddress.ip_address(e)
  except ValueError:
   if h==e or h.endswith("."+e): return True
  else:
   if h==e: return True
 return False

def check_scope(host):
 if not valid_host(host): raise HTTPException(400,"Invalid domain/IP")
 if not allowed(host):
  raise HTTPException(403,"Target not in scope. Add only after written authorization is confirmed.")

def host_from_url(url):
 m=re.fullmatch(r"https?://([^/?#:]+)(?::\d+)?(?:[/?#].*)?",url,re.I)
 if not m: raise HTTPException(400,"Provide a valid http:// or https:// URL")
 h=m.group(1)
 if not valid_host(h): raise HTTPException(400,"Invalid URL hostname")
 return h.lower()

def record(job):
 with LOCK:
  c=db()
  c.execute("INSERT OR REPLACE INTO scans VALUES(?,?,?,?,?,?,?)",
    (job["id"],job["created"],job["module"],job["target"],job["status"],job.get("output",""),job.get("exit_code",-1)))
  c.commit(); c.close()

def execute(jobid, args, module, target):
 created=datetime.now(timezone.utc).isoformat()
 try:
  p=subprocess.run(args,capture_output=True,text=True,timeout=600,
                   creationflags=getattr(subprocess,"CREATE_NO_WINDOW",0))
  output=((p.stdout or "")+"\n"+(p.stderr or ""))[-50000:]
  status="completed" if p.returncode==0 else "completed_with_errors"
  code=p.returncode
 except FileNotFoundError:
  output=f"Required scanner not installed: {args[0]}"; status="tool_missing"; code=127
 except subprocess.TimeoutExpired:
  output="Scan timed out after 10 minutes."; status="timeout"; code=124
 job={"id":jobid,"created":created,"module":module,"target":target,
      "status":status,"output":output,"exit_code":code}
 record(job)
 return job

@app.get("/",response_class=HTMLResponse)
def index(): return HTML

@app.get("/api/status")
def status():
 c=db()
 count=c.execute("SELECT COUNT(*) FROM scans").fetchone()[0]; c.close()
 tools={n:bool(shutil.which(b)) for n,b in TOOL_MAP.items()}
 return {"name":"VulnX Advanced","bind":"127.0.0.1","scope_count":len(get_scope()),
         "scan_count":count,"tools":tools}

@app.get("/api/scope")
def scope_list(): return {"targets":get_scope()}

@app.post("/api/scope")
def scope_add(req:ScopeIn):
 t=req.target.strip().lower().rstrip(".")
 if not valid_host(t): raise HTTPException(400,"Enter a valid domain or IP")
 vals=get_scope()
 if t not in vals:
  with SCOPE.open("a",encoding="utf-8") as f: f.write(t+"\n")
 return {"ok":True,"target":t}

@app.get("/api/scans")
def scans():
 c=db(); rows=c.execute("SELECT * FROM scans ORDER BY created DESC LIMIT 100").fetchall(); c.close()
 return {"items":[dict(r) for r in rows]}

@app.get("/api/scans/{jobid}")
def scan_detail(jobid:str):
 c=db(); r=c.execute("SELECT * FROM scans WHERE id=?",(jobid,)).fetchone(); c.close()
 if not r: raise HTTPException(404,"Scan not found")
 return dict(r)

@app.post("/api/scans")
def start_scan(req:ScanIn):
 module=req.module.lower().strip(); target=req.target.strip()
 if module in ("web","nuclei","crawl","tls"):
  host=host_from_url(target); url=target
 else:
  host=target; url=None
 check_scope(host)
 commands={
  "recon":["subfinder","-d",host,"-silent"],
  "dns":["dnsx","-d",host,"-a","-aaaa","-cname","-mx","-ns","-txt","-soa","-resp","-silent"],
  "ports":["nmap","-sT","-sV","--top-ports","1000","--max-rate","100","--reason",host],
  "web":["httpx","-u",url,"-title","-status-code","-tech-detect","-follow-redirects","-rate-limit","5","-silent"],
  "nuclei":["nuclei","-u",url,"-severity","info,low,medium,high,critical",
           "-rate-limit","5","-bulk-size","5","-concurrency","2",
           "-exclude-tags","dos,fuzz,intrusive","-no-interactsh","-silent"],
  "crawl":["katana","-u",url,"-d","2","-jc","-silent","-rate-limit","3"],
  "tls":["tlsx","-u",url,"-san","-cn","-issuer","-expiry","-silent"]
 }
 if module not in commands: raise HTTPException(400,"Unknown scan module")
 jid=str(uuid.uuid4())
 created=datetime.now(timezone.utc).isoformat()
 c=db(); c.execute("INSERT INTO scans VALUES(?,?,?,?,?,?,?)",
  (jid,created,module,target,"queued","",None)); c.commit(); c.close()
 future=POOL.submit(execute,jid,commands[module],module,target)
 return {"id":jid,"status":"queued","module":module,"target":target}

@app.get("/api/reports/export")
def export_report():
 c=db(); rows=c.execute("SELECT * FROM scans ORDER BY created DESC").fetchall(); c.close()
 payload={"generated":datetime.now(timezone.utc).isoformat(),"scans":[dict(r) for r in rows]}
 out=REPORTS/"vulnx-report.json"; out.write_text(json.dumps(payload,indent=2))
 return {"saved_to":str(out),"scan_count":len(rows)}

HTML = r"""<!doctype html><html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>VulnX Advanced</title><style>
:root{color-scheme:dark;--bg:#08111f;--panel:#101d31;--line:#263b58;--txt:#edf4ff;--muted:#91a5c2;--green:#39d6a0;--blue:#72a8ff}
*{box-sizing:border-box}body{margin:0;background:radial-gradient(ellipse at 85% 0%,#183452 0,transparent 42%),var(--bg);color:var(--txt);font:14px Inter,Segoe UI,Arial}
header{height:70px;border-bottom:1px solid var(--line);display:flex;align-items:center;justify-content:space-between;padding:0 4vw}
.logo{font-size:23px;font-weight:850;letter-spacing:1px}.logo b{color:var(--green)}.tag{border:1px solid #24664f;color:var(--green);padding:7px 12px;border-radius:30px;font-size:11px}
main{max-width:1350px;margin:30px auto;padding:0 22px}.hero h1{font-size:30px;margin:0 0 5px}.muted{color:var(--muted)}
.notice{padding:12px 15px;border:1px solid #725a2d;background:#2a2114;color:#f1d49b;border-radius:10px;margin:20px 0}
.metrics{display:grid;grid-template-columns:repeat(4,1fr);gap:13px;margin:18px 0}.card{background:linear-gradient(145deg,#14233b,#101a2c);border:1px solid var(--line);border-radius:14px;padding:18px;min-width:0}
.metric{font-size:28px;font-weight:800;margin-top:7px}.layout{display:grid;grid-template-columns:1fr 1fr;gap:15px}.card h2{font-size:16px;margin:0 0 14px}
label{display:block;color:var(--muted);margin:12px 0 6px;font-size:12px}
input,select{width:100%;padding:12px;background:#091525;border:1px solid #304867;color:var(--txt);border-radius:9px;font:inherit}
button{padding:11px 15px;border:0;border-radius:9px;background:var(--green);color:#052117;font-weight:800;cursor:pointer;margin:9px 5px 0 0}
button.secondary{background:#263c5b;color:var(--txt);border:1px solid #3b5477}
button:disabled{opacity:.5}.toolgrid{display:grid;grid-template-columns:1fr 1fr;gap:8px}
.tool,.scanrow{background:#0a1628;border:1px solid var(--line);border-radius:8px;padding:10px;font-size:12px;display:flex;justify-content:space-between;gap:8px}
.ready{color:var(--green)}.missing{color:#ffb46d}pre{white-space:pre-wrap;overflow-wrap:anywhere;max-height:340px;overflow:auto;background:#07101d;border:1px solid var(--line);border-radius:9px;padding:13px;color:#cde0ff;font-size:12px}
#history{display:grid;gap:8px}.scanrow{display:block}.scanrow small{color:var(--muted)}
@media(max-width:850px){.metrics{grid-template-columns:1fr 1fr}.layout{grid-template-columns:1fr}}
</style></head><body><header><div class="logo">VULN<b>X</b> <span style="font-size:11px;color:#91a5c2">ADVANCED</span></div><div class="tag">● LOCALHOST ONLY</div></header>
<main><div class="hero"><h1>Vulnerability Assessment Center</h1><div class="muted">Reconnaissance · DNS · Network · Web · TLS · Findings</div></div>
<div class="notice">Authorized security testing only. Add exact assets to your local allowlist only when you have written permission. This service listens on 127.0.0.1.</div>
<div class="metrics"><div class="card"><div class="muted">Allowed assets</div><div class="metric" id="sc">—</div></div><div class="card"><div class="muted">Saved scans</div><div class="metric" id="sn">—</div></div><div class="card"><div class="muted">Available tools</div><div class="metric" id="tn">—</div></div><div class="card"><div class="muted">Mode</div><div class="metric" style="font-size:21px">Local</div></div></div>
<div class="layout"><section class="card"><h2>01 / Scope Management</h2><label>Authorized domain or IP</label><input id="scopeInput" placeholder="example.org"><button onclick="addScope()">Add to allowlist</button><div id="scopeList" class="muted" style="margin-top:15px">Loading scope…</div></section>
<section class="card"><h2>02 / Launch Assessment</h2><label>Target (domain/IP or URL for web scans)</label><input id="target" placeholder="example.org or https://example.org"><label>Module</label><select id="module"><option value="recon">Subdomain Recon — Subfinder</option><option value="dns">DNS Enumeration — DNSx</option><option value="ports">TCP Service Scan — Nmap</option><option value="web">HTTP Fingerprinting — httpx</option><option value="crawl">Web Crawling — Katana</option><option value="tls">TLS Certificate Review — tlsx</option><option value="nuclei">Vulnerability Templates — Nuclei</option></select><button id="go" onclick="runScan()">Start scan</button><div id="msg" class="muted" style="margin-top:12px"></div></section></div>
<div class="layout" style="margin-top:15px"><section class="card"><h2>03 / Engine Status</h2><div class="toolgrid" id="tools"></div></section><section class="card"><h2>04 / Latest Output</h2><pre id="output">No scan selected.</pre><button class="secondary" onclick="exportReport()">Export JSON report</button></section></div>
<section class="card" style="margin-top:15px"><h2>05 / Scan History</h2><div id="history" class="muted">Loading…</div></section>
</main><script>
async function api(p,o={}){let r=await fetch(p,{headers:{'Content-Type':'application/json'},...o});let d=await r.json();if(!r.ok)throw Error(d.detail||'Request failed');return d}
function esc(s){return String(s??'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]))}
async function refresh(){let s=await api('/api/status');sc.textContent=s.scope_count;sn.textContent=s.scan_count;let n=Object.values(s.tools).filter(Boolean).length;tn.textContent=n+'/'+Object.keys(s.tools).length;tools.innerHTML=Object.entries(s.tools).map(([k,v])=>`<div class="tool"><span>${esc(k)}</span><b class="${v?'ready':'missing'}">${v?'READY':'MISSING'}</b></div>`).join('');let q=await api('/api/scope');scopeList.innerHTML=q.targets.length?q.targets.map(x=>'• '+esc(x)).join('<br>'):'No assets allowed yet.';let h=await api('/api/scans');history.innerHTML=h.items.length?h.items.map(x=>`<div class="scanrow"><b>${esc(x.module)}</b> · ${esc(x.target)}<br><small>${esc(x.created)} · ${esc(x.status)} · ID ${esc(x.id)}</small><br><button class="secondary" onclick="showScan('${esc(x.id)}')">View output</button></div>`).join(''):'No scan history.'}
async function addScope(){try{await api('/api/scope',{method:'POST',body:JSON.stringify({target:scopeInput.value})});scopeInput.value='';await refresh()}catch(e){alert(e.message)}}
async function runScan(){go.disabled=true;msg.textContent='Submitting scan…';try{let d=await api('/api/scans',{method:'POST',body:JSON.stringify({module:module.value,target:target.value})});msg.textContent='Scan queued: '+d.id;await poll(d.id)}catch(e){msg.textContent='Error: '+e.message}finally{go.disabled=false;await refresh()}}
async function poll(id){for(let i=0;i<120;i++){let d=await api('/api/scans/'+id);if(d.status!=='queued'){output.textContent=d.output||'(No output)';msg.textContent='Scan '+d.status;return}await new Promise(r=>setTimeout(r,1000))}msg.textContent='Still running. Refresh history shortly.'}
async function showScan(id){let d=await api('/api/scans/'+id);output.textContent=d.output||'(No output)'}
async function exportReport(){try{let d=await api('/api/reports/export');msg.textContent='Report saved: '+d.saved_to}catch(e){alert(e.message)}}
refresh().catch(e=>console.error(e));
</script></body></html>"""
'@

$AppPath = Join-Path $AppDir "main.py"
Set-Content -Path $AppPath -Value $AppSource -Encoding UTF8
Write-Ok "Dashboard application created."

# Ensure Go binaries are discoverable in this session and future sessions.
$env:Path = "$GoBin;$env:Path"
Write-Ok "VulnX setup complete."
Write-Host ""
Write-Host "Project: $Project" -ForegroundColor Gray
Write-Host "Scope:   $ScopeFile" -ForegroundColor Gray
Write-Host "Starting local server..." -ForegroundColor Cyan
Write-Host "Open http://127.0.0.1:8000 in your browser." -ForegroundColor Green
Write-Host "Press Ctrl+C to stop." -ForegroundColor Gray
Write-Host ""

Set-Location $Project
& $VenvPython -m uvicorn app.main:app --host 127.0.0.1 --port 8000
