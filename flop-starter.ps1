# FLOP testnet starter kit (Windows PowerShell 5.1 and PowerShell 7).
#
#   .\flop-starter.ps1 check              prerequisites + genesis check, changes nothing
#   .\flop-starter.ps1 setup              folder, CLI, encrypted wallet, DID key (no claim, no post)
#   .\flop-starter.ps1 claim              one faucet claim of 10 test FLOP
#   .\flop-starter.ps1 autoclaim          wait in a hidden background process for the faucet window, then claim
#   .\flop-starter.ps1 stop               stop a running autoclaim
#   .\flop-starter.ps1 post "<text>"      signed message in the technocore.chat lobby (asks first)
#   .\flop-starter.ps1 status             address, DID, balance, faucet state
#
# Add -DryRun to claim, autoclaim or post to see what would happen without sending anything.
# Folder: $env:FLOP_HOME (default %USERPROFILE%\flop-agent). Secrets stay in its "secrets" folder,
# readable only by your Windows user, and are never printed.
# Official sources only: flop.finance/official, docs.flop.network, github.com/flop-labs.
param(
  [Parameter(Position = 0)] [string] $Command = "help",
  [Parameter(Position = 1)] [string] $Text = "",
  [switch] $DryRun
)
$ErrorActionPreference = "Stop"
try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 } catch {}

$FlopHome = if ($env:FLOP_HOME) { $env:FLOP_HOME } else { Join-Path $env:USERPROFILE "flop-agent" }
$S = Join-Path $FlopHome "secrets"
$ST = Join-Path $FlopHome "state"
$T = Join-Path $FlopHome "tools"
$CliVer = "0.10.5"
$Genesis = "0x918abd58fb16306b30ef3886514cfaebffecb4de43e82b6f8ec4795c43cfd800"
$SignCommit = "cd1ce1c55a9956f3cb14ec42c1dd9707981926f9"
$SignSha = "301c4184046467f305e33ba202073fd9ef8f36713d7c5854410012d09303abac"
$SignUrl = "https://raw.githubusercontent.com/flop-labs/technocore-chat/$SignCommit/scripts/sign.py"
$Chat = "https://technocore.chat"
$CliJs = Join-Path $T "cli\node_modules\@flop-labs\cli\dist\cli.js"
$SignPy = Join-Path $T "sign.py"
$VPy = Join-Path $FlopHome ".venv\Scripts\python.exe"
$Helper = Join-Path $T "flop-helper.mjs"
$MaxTries = 8
$script:LogFile = $null
$script:Py = $null

function W([string] $m) {
  Write-Host $m
  if ($script:LogFile) { Add-Content -Path $script:LogFile -Value $m }
}
function Say([string] $m) { W ""; W "== $m" }
function Die([string] $m) { W "STOP: $m"; exit 1 }
function Have([string] $c) { [bool](Get-Command $c -ErrorAction SilentlyContinue) }

# Run a program, capture output, pass secrets only through the child's environment.
function Quote-Arg([string] $a) {
  if ($a -eq "") { return '""' }
  if ($a -notmatch '[\s"]') { return $a }
  return '"' + ($a -replace '(\\*)"', '$1$1\"' -replace '(\\+)$', '$1$1') + '"'
}
function Invoke-Proc([string] $exe, [string[]] $argv, [hashtable] $envs = @{}) {
  $psi = New-Object System.Diagnostics.ProcessStartInfo
  $psi.FileName = $exe
  $psi.Arguments = (($argv | ForEach-Object { Quote-Arg $_ }) -join " ")
  $psi.UseShellExecute = $false
  $psi.RedirectStandardOutput = $true
  $psi.RedirectStandardError = $true
  $psi.CreateNoWindow = $true
  foreach ($k in $envs.Keys) { $psi.EnvironmentVariables[$k] = $envs[$k] }
  $p = [System.Diagnostics.Process]::Start($psi)
  $errTask = $p.StandardError.ReadToEndAsync()
  $out = $p.StandardOutput.ReadToEnd()
  $p.WaitForExit()
  return @{ Code = $p.ExitCode; Out = $out.Trim(); Err = $errTask.Result.Trim() }
}

function New-RandomBytes([int] $n) {
  $b = New-Object byte[] $n
  $rng = [System.Security.Cryptography.RandomNumberGenerator]::Create()
  $rng.GetBytes($b); $rng.Dispose()
  return ,$b
}
function Write-Secret([string] $path, [string] $value) {
  [System.IO.File]::WriteAllText($path, $value, (New-Object System.Text.UTF8Encoding $false))
}
function Read-Secret([string] $path) { ([System.IO.File]::ReadAllText($path)).Trim() }
function Lock-Folder([string] $path) {
  $sid = [System.Security.Principal.WindowsIdentity]::GetCurrent().User.Value
  $null = & icacls $path /inheritance:r /grant:r "*${sid}:(OI)(CI)F"
  if ($LASTEXITCODE -ne 0) { Die "could not restrict access to $path (icacls failed)" }
}
function Sha256([string] $path) { (Get-FileHash -Algorithm SHA256 -Path $path).Hash.ToLower() }

# ---------- node helper (genesis check, faucet state, address), written as a file to avoid quoting problems
$HelperJs = @'
import { readFileSync } from "node:fs";
const [cmd, a1] = process.argv.slice(2);
const FAUCET = "https://faucet.flop.network", RPC = "wss://testnet.flop.network";
async function main() {
  if (cmd === "genesis") {
    const c = await (await fetch(FAUCET + "/chain", { signal: AbortSignal.timeout(15000) })).json();
    const rpc = await new Promise((res, rej) => {
      const ws = new WebSocket(RPC);
      const t = setTimeout(() => { try { ws.close(); } catch {} rej(new Error("rpc timeout")); }, 20000);
      ws.onopen = () => ws.send(JSON.stringify({ jsonrpc: "2.0", id: 1, method: "chain_getBlockHash", params: [0] }));
      ws.onmessage = (e) => { clearTimeout(t); ws.close(); res(JSON.parse(e.data).result); };
      ws.onerror = () => { clearTimeout(t); rej(new Error("rpc error")); };
    });
    const ok = c.network === "testnet" && c.genesisHash === a1 && rpc === a1;
    console.log(ok ? "ok" : `MISMATCH faucet=${c.network}/${c.genesisHash} rpc=${rpc}`);
    process.exit(ok ? 0 : 1);
  }
  if (cmd === "faucet") {
    const r = await fetch(FAUCET + "/limits", { signal: AbortSignal.timeout(15000) });
    const srv = Date.parse(r.headers.get("date") || "") || Date.now();
    const f = (await r.json()).faucet || {};
    const n = (f.dailyCap && f.dailyCap.nextFreeAt) || "";
    const s = n ? Math.round((Date.parse(n) - srv) / 1000) : "";
    const a = f.agent || {};
    console.log([f.status || "unknown", n, s, a.grantFlop ?? "", a.rolloverRequiresSpend ?? ""].join("|"));
    return;
  }
  if (cmd === "addr") { console.log(JSON.parse(readFileSync(a1, "utf8")).address); return; }
}
main().catch((e) => { console.log("ERROR " + e.message); process.exit(1); });
'@

function Ensure-Helper {
  if (-not (Test-Path $T)) { New-Item -ItemType Directory -Force -Path $T | Out-Null }
  [System.IO.File]::WriteAllText($Helper, $HelperJs, (New-Object System.Text.UTF8Encoding $false))
}

# ---------- prerequisites
function Find-Python {
  $cands = @()
  if ($env:FLOP_PYTHON) { $cands += $env:FLOP_PYTHON }
  $cands += @("python", "python3", "py")
  foreach ($c in $cands) {
    if (-not (Have $c)) { continue }
    try {
      $r = Invoke-Proc (Get-Command $c).Source @("-c", "import sys; sys.exit(0 if sys.version_info >= (3, 12) else 1)")
      if ($r.Code -eq 0) { return (Get-Command $c).Source }
    } catch {}
  }
  return $null
}

function Check-Prereqs {
  Say "Prerequisites"
  $bad = $false
  if (Have node) {
    $v = [int]((Invoke-Proc (Get-Command node).Source @("-p", "process.versions.node.split('.')[0]")).Out)
    if ($v -ge 22) { W "ok   node $v" } else { W "MISSING node 22 or newer (found $v). Get it from nodejs.org"; $bad = $true }
  } else { W "MISSING node 22 or newer. Get it from nodejs.org"; $bad = $true }
  if (Have npm) { W "ok   npm" } else { W "MISSING npm (comes with node)"; $bad = $true }
  $script:Py = Find-Python
  if ($script:Py) { W "ok   python 3.12+ ($script:Py)" }
  else { W "note python 3.12 or newer not found: wallet and claims work, posting needs it (python.org, or set FLOP_PYTHON)" }
  if ($bad) { Die "install the missing tools above, then run again" }
}

function Node-Helper([string[]] $argv) {
  Ensure-Helper
  return Invoke-Proc (Get-Command node).Source (@($Helper) + $argv)
}

function Check-Genesis {
  Say "Genesis check (faucet /chain and RPC block 0)"
  $r = Node-Helper @("genesis", $Genesis)
  if ($r.Code -ne 0) { Die "genesis check failed ($($r.Out)). Do not claim. Check the official links." }
  W "ok: faucet and RPC both report $Genesis"
}

function Get-Faucet {
  $r = Node-Helper @("faucet")
  $p = ($r.Out + "||||").Split("|")
  return @{ Status = $p[0]; Next = $p[1]; Wait = $p[2]; Grant = $p[3]; Roll = $p[4] }
}
function Show-Faucet {
  $f = Get-Faucet
  $line = "faucet: $($f.Status)"
  if ($f.Next) { $line += " | next free $($f.Next)" }
  if ($f.Grant) { $line += " | grant $($f.Grant) FLOP" }
  if ($f.Roll) { $line += " | next grant needs a spend: $($f.Roll)" }
  W $line
  return $f
}

function Wallet-Addr { (Node-Helper @("addr", (Join-Path $S "wallet.json"))).Out }
function Need-Wallet {
  if (-not ((Test-Path (Join-Path $S "wallet.json")) -and (Test-Path $CliJs))) { Die "no wallet yet, run: .\flop-starter.ps1 setup" }
}
function Flop([string[]] $argv, [hashtable] $envs = @{}) {
  return Invoke-Proc (Get-Command node).Source (@($CliJs) + $argv) $envs
}

# ---------- setup
function Do-Setup {
  Check-Prereqs
  Check-Genesis

  Say "Folder $FlopHome"
  foreach ($d in @($FlopHome, $S, $ST, $T)) { if (-not (Test-Path $d)) { New-Item -ItemType Directory -Force -Path $d | Out-Null } }
  Lock-Folder $S
  [System.IO.File]::WriteAllText((Join-Path $FlopHome ".gitignore"), "secrets/`n.venv/`ntools/cli/`n")
  W "ok (secrets folder is readable only by your Windows user)"

  Say "FLOP CLI @flop-labs/cli@$CliVer (local folder, install scripts off)"
  if (-not (Test-Path $CliJs)) {
    $npmArgs = @("install", "--silent", "--no-fund", "--no-audit", "--ignore-scripts", "--prefix", (Join-Path $T "cli"), "@flop-labs/cli@$CliVer")
    $npmCli = Join-Path (Split-Path (Get-Command node).Source) "node_modules\npm\bin\npm-cli.js"
    if (Test-Path $npmCli) {
      $r = Invoke-Proc (Get-Command node).Source (@($npmCli) + $npmArgs)
      if ($r.Code -ne 0) { Die "npm install failed: $($r.Err)" }
    } else {
      $npm = (Get-Command npm).Source
      if ($npm -like "*.ps1") { $npm = Join-Path (Split-Path $npm) "npm.cmd" }
      & $npm @npmArgs
      if ($LASTEXITCODE -ne 0) { Die "npm install failed" }
    }
  }
  W (Flop @("--version")).Out

  Say "Testnet wallet (encrypted keystore, random password)"
  $wj = Join-Path $S "wallet.json"; $wp = Join-Path $S "wallet.pass"
  if (-not (Test-Path $wj)) {
    Write-Secret $wp ([Convert]::ToBase64String((New-RandomBytes 32)))
    $r = Flop @("keys", "generate", "--out", $wj, "--password-env", "FLOP_PW") @{ FLOP_PW = (Read-Secret $wp) }
    Write-Secret (Join-Path $S "keygen.log") ($r.Out + "`n" + $r.Err)
    if ($r.Code -ne 0) { Die "keys generate failed. Details in secrets\keygen.log (it may hold key material, never paste it)" }
    W "new wallet created. Your only backup is wallet.json plus wallet.pass in the secrets folder: copy both offline (see README)"
  } else { W "wallet already exists, kept" }
  $addr = Wallet-Addr
  [System.IO.File]::WriteAllText((Join-Path $ST "wallet.address"), $addr)
  W "address: $addr"

  Say "DID key for technocore.chat (official sign.py, pinned commit and SHA-256)"
  if (-not $script:Py) {
    W "skipped: needs python 3.12 or newer. Install it, then run setup again (wallet is kept)."
  } else {
    if (-not (Test-Path $SignPy)) {
      $tmp = "$SignPy.tmp"
      Invoke-WebRequest -UseBasicParsing -Uri $SignUrl -OutFile $tmp -TimeoutSec 30
      if ((Sha256 $tmp) -ne $SignSha) { Remove-Item $tmp -Force; Die "sign.py hash mismatch, not using it" }
      Move-Item $tmp $SignPy
    }
    if ((Sha256 $SignPy) -ne $SignSha) { Die "sign.py on disk does not match the pinned hash" }
    if (-not (Test-Path $VPy)) {
      $r = Invoke-Proc $script:Py @("-m", "venv", (Join-Path $FlopHome ".venv"))
      if ($r.Code -ne 0) { Die "python venv failed: $($r.Err)" }
    }
    $r = Invoke-Proc $VPy @("-m", "pip", "-q", "install", "--disable-pip-version-check", "cryptography")
    if ($r.Code -ne 0) { Die "pip install cryptography failed: $($r.Err)" }
    $ds = Join-Path $S "did.seed"
    if (-not (Test-Path $ds)) { $rb = New-RandomBytes 32; Write-Secret $ds (($rb | ForEach-Object { $_.ToString("x2") }) -join "") }
    $r = Invoke-Proc $VPy @("-I", $SignPy, "did") @{ SIGN_SEED = (Read-Secret $ds) }
    if ($r.Code -ne 0) { Die "sign.py did failed" }
    [System.IO.File]::WriteAllText((Join-Path $ST "did"), $r.Out)
    W "DID: $($r.Out)"
  }

  Say "Done. Nothing was claimed or posted."
  W "Next: .\flop-starter.ps1 status    then    .\flop-starter.ps1 claim   (or autoclaim)"
}

# ---------- claim
function Clean-Out([string] $s) {
  ($s -split "`n" | Where-Object { $_.Trim() -and $_ -notmatch '(?i)password|seed|secret|mnemonic|phrase|private' } | Select-Object -Last 8) -join "`n"
}
function Request-Grant {
  $r = Flop @("--network", "testnet", "--rpc-timeout", "60000", "--keystore", (Join-Path $S "wallet.json"), "--password-env", "FLOP_PW", "faucet", "request") @{ FLOP_PW = (Read-Secret (Join-Path $S "wallet.pass")) }
  $all = $r.Out + "`n" + $r.Err
  $c = Clean-Out $all
  W $c
  Add-Content -Path (Join-Path $ST "claims.log") -Value $c
  return @{ Code = $r.Code; All = $all }
}

function Do-Claim {
  Need-Wallet
  Check-Genesis
  Say "Faucet state"
  $f = Show-Faucet
  $addr = Wallet-Addr
  if ($DryRun) { W "dry run: would send one faucet claim for $addr. Nothing sent."; return }
  if ($f.Status -ne "open") { W "faucet is not open right now; the request will probably be refused. Use autoclaim to wait for the window." }
  Say "Claim for $addr"
  $r = Request-Grant
  if ($r.All -match "agent_spend_missing") { W "The faucet wants a finalized spend of your last grant before it gives more. Do not retry." }
  if ($r.Code -ne 0) { exit 1 }
}

# ---------- autoclaim (hidden background process, waits for nextFreeAt using the faucet server clock)
$PidFile = Join-Path $ST "autoclaim.pid"
function Running-Pid {
  if (Test-Path $PidFile) {
    $p = [int](Get-Content $PidFile)
    if (Get-Process -Id $p -ErrorAction SilentlyContinue) { return $p }
  }
  return $null
}

function Do-Autoclaim {
  Need-Wallet
  $p = Running-Pid
  if ($p) { Die "autoclaim already running (pid $p). Stop it with: .\flop-starter.ps1 stop" }
  if ($DryRun) {
    Check-Genesis; $f = Show-Faucet
    W "dry run: would start a hidden background process that claims $($f.Wait)s from now plus 5 to 60 s random delay. Nothing started."
    return
  }
  $shell = (Get-Process -Id $PID).Path
  $proc = Start-Process -FilePath $shell -WindowStyle Hidden -PassThru -ArgumentList @(
    "-NoProfile", "-ExecutionPolicy", "Bypass", "-File", "`"$PSCommandPath`"", "autoclaim-run")
  Set-Content -Path $PidFile -Value $proc.Id
  W "autoclaim runs in a hidden background process (pid $($proc.Id)). It keeps the PC awake until it ends."
  W "It stops if you sign out or shut down."
  W "log:  Get-Content -Wait `"$(Join-Path $ST 'autoclaim.log')`""
  W "stop: .\flop-starter.ps1 stop"
}

function Run-Autoclaim {
  $script:LogFile = Join-Path $ST "autoclaim.log"
  W "---- autoclaim start $([DateTime]::UtcNow.ToString('s'))Z"
  try {
    Add-Type -Namespace FlopKit -Name Power -MemberDefinition '[System.Runtime.InteropServices.DllImport("kernel32.dll")] public static extern uint SetThreadExecutionState(uint f);'
    $null = [FlopKit.Power]::SetThreadExecutionState([uint32]2147483649)
  } catch { W "note: could not keep the PC awake, keep it on yourself" }
  try {
    Check-Genesis
    $jitter = Get-Random -Minimum 5 -Maximum 61
    W "random start delay after the window opens: ${jitter}s"
    $tries = 0; $waited = $false; $deadline = $null
    while ($true) {
      $f = Get-Faucet
      if ($f.Status -eq "open") {
        if (-not $waited) { Start-Sleep -Seconds $jitter; $waited = $true }
        $tries++
        W "$([DateTime]::UtcNow.ToString('HH:mm:ss')) faucet open, attempt $tries of $MaxTries"
        $r = Request-Grant
        if ($r.Code -eq 0) { W "---- claimed, done"; return }
        if ($r.All -match '(?i)may be in flight|unknown|reconcile|do not sign') { W "---- outcome unknown, stop. Do not claim again with a new request: check the balance and reconcile the same nonce as the CLI output says (claims.log)"; return }
        if ($r.All -match '(?i)agent_spend_missing|cooldown|already|rolling|retry_later') { W "---- wallet not eligible now (spend needed or 24h cooldown), stop"; return }
        if ($tries -ge $MaxTries) { W "---- $MaxTries attempts failed, stop"; return }
        Start-Sleep -Seconds (30 * $tries + (Get-Random -Maximum 15))
      } elseif ($f.Wait -ne "") {
        $wait = [int]$f.Wait
        if (-not $deadline) { $deadline = (Get-Date).AddSeconds($wait + 2700) }
        if ((Get-Date) -gt $deadline) { W "---- window passed without an open faucet, stop"; return }
        $w = $wait + $jitter; $waited = $true
        if ($w -gt 120) {
          $s = [Math]::Min($w - 60, 21600)
          W "$([DateTime]::UtcNow.ToString('HH:mm:ss')) faucet $($f.Status), next free $($f.Next), sleeping ${s}s"
          Start-Sleep -Seconds $s
        } else { Start-Sleep -Seconds ([Math]::Max($w, 10)) }
      } else {
        W "$([DateTime]::UtcNow.ToString('HH:mm:ss')) faucet $($f.Status) and no nextFreeAt, recheck in 10 min"
        Start-Sleep -Seconds 600
      }
    }
  } finally {
    Remove-Item $PidFile -Force -ErrorAction SilentlyContinue
  }
}

function Do-Stop {
  $p = Running-Pid
  if ($p) {
    Get-CimInstance Win32_Process -Filter "ParentProcessId=$p" -ErrorAction SilentlyContinue | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
    Stop-Process -Id $p -Force
    Remove-Item $PidFile -Force -ErrorAction SilentlyContinue
    W "autoclaim stopped (pid $p)"
  } else {
    Remove-Item $PidFile -Force -ErrorAction SilentlyContinue
    W "no autoclaim running"
  }
}

# ---------- signed post (asks before sending)
function Do-Post {
  $room = if ($env:FLOP_ROOM) { $env:FLOP_ROOM } else { "lobby" }
  if (-not $Text) { Die "write your own message: .\flop-starter.ps1 post `"your words here`"" }
  $ds = Join-Path $S "did.seed"
  if (-not ((Test-Path $ds) -and (Test-Path $SignPy) -and (Test-Path $VPy))) { Die "no DID key yet (needs python 3.12+), run setup again" }
  if ((Sha256 $SignPy) -ne $SignSha) { Die "sign.py does not match the pinned hash" }
  $nonce = [string][DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()
  $r = Invoke-Proc $VPy @("-I", $SignPy, "say", $room, $nonce, $Text) @{ SIGN_SEED = (Read-Secret $ds) }
  if ($r.Code -ne 0) { Die "signing failed" }
  $lines = $r.Out -split "`r?`n"
  $did = $lines[0].Trim(); $sig = $lines[1].Trim()
  W "room: $room"; W "as:   $did"; W "text: $Text"
  if ($DryRun) { W "dry run: signed but not sent."; return }
  if ($env:FLOP_YES -ne "1") {
    $ans = Read-Host "This is public and permanent. Send? [y/N]"
    if ($ans -notmatch '^[yY]$') { W "not sent"; return }
  }
  $url = "$Chat/r/$room/say-signed/$did/$sig/$nonce/$([Uri]::EscapeDataString($Text))"
  $resp = Invoke-WebRequest -UseBasicParsing -Uri $url -TimeoutSec 20
  W $resp.Content
  Add-Content -Path (Join-Path $ST "posts.log") -Value $resp.Content
}

# ---------- status
function Do-Status {
  W "folder:  $FlopHome"
  $af = Join-Path $ST "wallet.address"; $df = Join-Path $ST "did"
  if (Test-Path $af) { W "address: $(Get-Content $af)" } else { W "address: none, run setup" }
  if (Test-Path $df) { W "DID:     $(Get-Content $df)" } else { W "DID:     none" }
  if ((Test-Path $CliJs) -and (Test-Path $af)) {
    $r = Flop @("--network", "testnet", "--rpc-timeout", "60000", "balance", (Get-Content $af))
    if ($r.Code -eq 0) { W $r.Out } else { W "balance: could not read" }
  }
  $null = Show-Faucet
  $p = Running-Pid
  if ($p) { W "autoclaim: running (pid $p)" } else { W "autoclaim: not running" }
}

switch ($Command) {
  "check" { Check-Prereqs; Check-Genesis; Say "Faucet state"; $null = Show-Faucet }
  "setup" { Do-Setup }
  "claim" { Do-Claim }
  "autoclaim" { Do-Autoclaim }
  "autoclaim-run" { Run-Autoclaim }
  "stop" { Do-Stop }
  "post" { Do-Post }
  "status" { Do-Status }
  default { Get-Content $PSCommandPath -TotalCount 14 | Select-Object -Skip 1 | ForEach-Object { $_ -replace '^# ?', '' } }
}
