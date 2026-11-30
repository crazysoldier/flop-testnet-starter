#!/usr/bin/env bash
# FLOP testnet starter kit (macOS + Linux).
#
#   bash flop-starter.sh check              prerequisites + genesis check, changes nothing
#   bash flop-starter.sh setup              folder, CLI, encrypted wallet, DID key (no claim, no post)
#   bash flop-starter.sh claim              one faucet claim of 10 test FLOP
#   bash flop-starter.sh autoclaim          wait in the background for the faucet window, then claim
#   bash flop-starter.sh stop               stop a running autoclaim
#   bash flop-starter.sh post "<text>"      signed message in the technocore.chat lobby (asks first)
#   bash flop-starter.sh status             address, DID, balance, faucet state
#
# Add --dry-run to claim, autoclaim or post to see what would happen without sending anything.
# Folder: $FLOP_HOME (default ~/flop-agent). Secrets stay in $FLOP_HOME/secrets and are never printed.
# Official sources only: flop.finance/official, docs.flop.network, github.com/flop-labs.
set -euo pipefail

FLOP_HOME="${FLOP_HOME:-$HOME/flop-agent}"
S="$FLOP_HOME/secrets"
ST="$FLOP_HOME/state"
T="$FLOP_HOME/tools"
CLI_VER="0.10.5"
GENESIS="0x918abd58fb16306b30ef3886514cfaebffecb4de43e82b6f8ec4795c43cfd800"
FAUCET="https://faucet.flop.network"
RPC="wss://testnet.flop.network"
SIGN_COMMIT="cd1ce1c55a9956f3cb14ec42c1dd9707981926f9"
SIGN_SHA="301c4184046467f305e33ba202073fd9ef8f36713d7c5854410012d09303abac"
SIGN_URL="https://raw.githubusercontent.com/flop-labs/technocore-chat/$SIGN_COMMIT/scripts/sign.py"
CHAT="https://technocore.chat"
FLOP="$T/cli/node_modules/.bin/flop"
VPY="$FLOP_HOME/.venv/bin/python"
MAX_TRIES=8

DRY=0
ARGS=()
for a in "$@"; do
  if [ "$a" = "--dry-run" ]; then DRY=1; else ARGS+=("$a"); fi
done
set -- "${ARGS[@]+"${ARGS[@]}"}"

say() { printf '\n== %s\n' "$*"; }
die() { printf 'STOP: %s\n' "$*" >&2; exit 1; }
have() { command -v "$1" >/dev/null 2>&1; }

# ---------- prerequisites
find_python() {
  local c
  for c in "${FLOP_PYTHON:-}" python3.14 python3.13 python3.12 python3; do
    [ -n "$c" ] && have "$c" || continue
    if "$c" -c 'import sys; sys.exit(0 if sys.version_info >= (3, 12) else 1)' 2>/dev/null; then
      echo "$c"; return 0
    fi
  done
  return 1
}

check_prereqs() {
  say "Prerequisites"
  local bad=0 v
  if have node; then
    v=$(node -p 'process.versions.node.split(".")[0]')
    if [ "$v" -ge 22 ]; then echo "ok   node $(node -v)"; else echo "MISSING node 22 or newer (found $(node -v)). Get it from nodejs.org"; bad=1; fi
  else echo "MISSING node 22 or newer. Get it from nodejs.org"; bad=1; fi
  have npm && echo "ok   npm $(npm -v)" || { echo "MISSING npm (comes with node)"; bad=1; }
  have curl && echo "ok   curl" || { echo "MISSING curl"; bad=1; }
  if PY=$(find_python); then echo "ok   python $("$PY" -c 'import platform;print(platform.python_version())') ($PY)"
  else PY=""; echo "note python 3.12 or newer not found: wallet and claims work, posting needs it (python.org, or set FLOP_PYTHON)"; fi
  have openssl && echo "ok   openssl" || echo "note openssl not found, using node for random bytes"
  [ $bad -eq 0 ] || die "install the missing tools above, then run again"
}

rand_hex32() { if have openssl; then openssl rand -hex 32; else node -e 'process.stdout.write(require("crypto").randomBytes(32).toString("hex")+"\n")'; fi; }
rand_b64_32() { if have openssl; then openssl rand -base64 32; else node -e 'process.stdout.write(require("crypto").randomBytes(32).toString("base64")+"\n")'; fi; }
sha256() {
  if have sha256sum; then sha256sum "$1" | awk '{print $1}'
  elif have shasum; then shasum -a 256 "$1" | awk '{print $1}'
  else node -e 'const c=require("crypto");process.stdout.write(c.createHash("sha256").update(require("fs").readFileSync(process.argv[1])).digest("hex")+"\n")' "$1"; fi
}

# ---------- genesis check: faucet /chain and RPC block 0 must both match the known testnet genesis
check_genesis() {
  say "Genesis check (faucet /chain and RPC block 0)"
  local out
  out=$(GENESIS="$GENESIS" FAUCET="$FAUCET" RPC="$RPC" node -e '
    const G=process.env.GENESIS;
    (async()=>{
      const r=await fetch(process.env.FAUCET+"/chain",{signal:AbortSignal.timeout(15000)});
      const c=await r.json();
      const rpc=await new Promise((res,rej)=>{
        const ws=new WebSocket(process.env.RPC);
        const t=setTimeout(()=>{try{ws.close()}catch{};rej(new Error("rpc timeout"))},20000);
        ws.onopen=()=>ws.send(JSON.stringify({jsonrpc:"2.0",id:1,method:"chain_getBlockHash",params:[0]}));
        ws.onmessage=e=>{clearTimeout(t);ws.close();res(JSON.parse(e.data).result)};
        ws.onerror=()=>{clearTimeout(t);rej(new Error("rpc error"))};
      });
      const ok=c.network==="testnet"&&c.genesisHash===G&&rpc===G;
      console.log(ok?"ok":"MISMATCH faucet="+c.network+"/"+c.genesisHash+" rpc="+rpc);
      process.exit(ok?0:1);
    })().catch(e=>{console.log("ERROR "+e.message);process.exit(1)});') || die "genesis check failed ($out). Do not claim. Check the official links."
  echo "ok: faucet and RPC both report $GENESIS"
}

# prints: status|nextFreeAt|secondsUntilNextFree (server clock)|grant|rolloverRequiresSpend
faucet_state() {
  FAUCET="$FAUCET" node -e '
    (async()=>{
      const r=await fetch(process.env.FAUCET+"/limits",{signal:AbortSignal.timeout(15000)});
      const srv=Date.parse(r.headers.get("date")||"")||Date.now();
      const f=(await r.json()).faucet||{};
      const n=f.dailyCap&&f.dailyCap.nextFreeAt||"";
      const s=n?Math.round((Date.parse(n)-srv)/1000):"";
      const a=f.agent||{};
      console.log([f.status||"unknown",n,s,a.grantFlop??"",a.rolloverRequiresSpend??""].join("|"));
    })().catch(e=>{console.log("error|||");});'
}

wallet_addr() { node -p 'JSON.parse(require("fs").readFileSync(process.argv[1],"utf8")).address' "$S/wallet.json"; }
need_wallet() { [ -f "$S/wallet.json" ] && [ -x "$FLOP" ] || die "no wallet yet, run: bash $0 setup"; }

# ---------- setup
setup() {
  check_prereqs
  check_genesis

  say "Folder $FLOP_HOME"
  umask 077
  mkdir -p "$S" "$ST" "$T"
  chmod 700 "$FLOP_HOME" "$S"
  printf 'secrets/\n.venv/\ntools/cli/\n' > "$FLOP_HOME/.gitignore"
  echo "ok (secrets folder is private to your user)"

  say "FLOP CLI @flop-labs/cli@$CLI_VER (local folder, install scripts off)"
  [ -x "$FLOP" ] || npm install --silent --no-fund --no-audit --ignore-scripts --prefix "$T/cli" "@flop-labs/cli@$CLI_VER"
  "$FLOP" --version

  say "Testnet wallet (encrypted keystore, random password)"
  if [ ! -f "$S/wallet.json" ]; then
    rand_b64_32 > "$S/wallet.pass"
    chmod 600 "$S/wallet.pass"
    FLOP_PW="$(cat "$S/wallet.pass")" "$FLOP" keys generate --out "$S/wallet.json" --password-env FLOP_PW > "$S/keygen.log" 2>&1 \
      || die "keys generate failed. Details in secrets/keygen.log (it may hold key material, never paste it)"
    chmod 600 "$S/wallet.json" "$S/keygen.log"
    echo "new wallet created. Your only backup is wallet.json plus wallet.pass in the secrets folder: copy both offline (see README)"
  else
    echo "wallet already exists, kept"
  fi
  wallet_addr > "$ST/wallet.address"
  echo "address: $(cat "$ST/wallet.address")"

  say "DID key for technocore.chat (official sign.py, pinned commit and SHA-256)"
  if [ -z "$PY" ]; then
    echo "skipped: needs python 3.12 or newer. Install it, then run setup again (wallet is kept)."
  else
    if [ ! -f "$T/sign.py" ]; then
      curl -fsS --max-time 30 -o "$T/sign.py.tmp" "$SIGN_URL"
      [ "$(sha256 "$T/sign.py.tmp")" = "$SIGN_SHA" ] || { rm -f "$T/sign.py.tmp"; die "sign.py hash mismatch, not using it"; }
      mv "$T/sign.py.tmp" "$T/sign.py"
    fi
    [ "$(sha256 "$T/sign.py")" = "$SIGN_SHA" ] || die "sign.py on disk does not match the pinned hash"
    [ -x "$VPY" ] || "$PY" -m venv "$FLOP_HOME/.venv"
    "$VPY" -m pip -q install --disable-pip-version-check cryptography >/dev/null
    [ -f "$S/did.seed" ] || { rand_hex32 > "$S/did.seed"; chmod 600 "$S/did.seed"; }
    SIGN_SEED="$(cat "$S/did.seed")" "$VPY" -I "$T/sign.py" did > "$ST/did"
    echo "DID: $(cat "$ST/did")"
  fi
  umask 022

  say "Done. Nothing was claimed or posted."
  echo "Next: bash $0 status    then    bash $0 claim   (or autoclaim)"
}

# ---------- claim
show_faucet() {
  local st; st=$(faucet_state)
  IFS='|' read -r F_STATUS F_NEXT F_WAIT F_GRANT F_ROLL <<< "$st"
  echo "faucet: $F_STATUS${F_NEXT:+ | next free $F_NEXT}${F_GRANT:+ | grant $F_GRANT FLOP}${F_ROLL:+ | next grant needs a spend: $F_ROLL}"
}

do_claim() {
  FLOP_PW="$(cat "$S/wallet.pass")" "$FLOP" --network testnet --rpc-timeout 60000 --keystore "$S/wallet.json" --password-env FLOP_PW faucet request
}

clean_out() { { grep -v -i -E 'password|seed|secret|mnemonic|phrase|private' || true; } | tail -8; }

claim() {
  need_wallet
  check_genesis
  say "Faucet state"
  show_faucet
  if [ $DRY -eq 1 ]; then echo "dry run: would send one faucet claim for $(wallet_addr). Nothing sent."; return; fi
  [ "$F_STATUS" = "open" ] || echo "faucet is not open right now; the request will probably be refused. Use autoclaim to wait for the window."
  say "Claim for $(wallet_addr)"
  local out rc
  set +e; out=$(do_claim 2>&1); rc=$?; set -e
  printf '%s\n' "$out" | clean_out | tee -a "$ST/claims.log"
  if printf '%s' "$out" | grep -q agent_spend_missing; then
    echo "The faucet wants a finalized spend of your last grant before it gives more. Do not retry."
  fi
  return $rc
}

# ---------- autoclaim (background, waits for nextFreeAt using the faucet server clock)
autoclaim() {
  need_wallet
  if [ -z "${FLOP_AUTOCLAIM_CHILD:-}" ]; then
    if [ -f "$ST/autoclaim.pid" ] && kill -0 "$(cat "$ST/autoclaim.pid")" 2>/dev/null; then
      die "autoclaim already running (pid $(cat "$ST/autoclaim.pid")). Stop it with: bash $0 stop"
    fi
    if [ $DRY -eq 1 ]; then
      check_genesis; show_faucet
      echo "dry run: would start a background waiter that claims ${F_WAIT:-?}s from now plus 5 to 60 s random delay. Nothing started."
      return
    fi
    local wrap=()
    [ "$(uname)" = "Darwin" ] && have caffeinate && wrap=(caffeinate -i)
    FLOP_AUTOCLAIM_CHILD=1 FLOP_HOME="$FLOP_HOME" nohup "${wrap[@]+"${wrap[@]}"}" bash "$0" autoclaim >> "$ST/autoclaim.log" 2>&1 &
    echo $! > "$ST/autoclaim.pid"
    echo "autoclaim runs in the background (pid $!)${wrap[0]:+, computer kept awake until it ends}"
    echo "log:  tail -f $ST/autoclaim.log"
    echo "stop: bash $0 stop"
    return
  fi

  echo "---- autoclaim start $(date -u +%FT%TZ)"
  trap 'rm -f "$ST/autoclaim.pid"' EXIT
  check_genesis
  local jitter=$(( 5 + RANDOM % 56 )) tries=0 out rc deadline=0 waited=0
  echo "random start delay after the window opens: ${jitter}s"
  while :; do
    IFS='|' read -r F_STATUS F_NEXT F_WAIT _ _ <<< "$(faucet_state)"
    if [ "$F_STATUS" = "open" ]; then
      [ $tries -eq 0 ] && [ $waited -eq 0 ] && { sleep "$jitter"; waited=1; }
      tries=$((tries + 1))
      echo "$(date -u +%T) faucet open, attempt $tries of $MAX_TRIES"
      set +e; out=$(do_claim 2>&1); rc=$?; set -e
      printf '%s\n' "$out" | clean_out | tee -a "$ST/claims.log"
      [ $rc -eq 0 ] && { echo "---- claimed, done"; return; }
      if printf '%s' "$out" | grep -q -i -E 'may be in flight|unknown|reconcile|do not sign'; then
        echo "---- outcome unknown, stop. Do not claim again with a new request: check the balance and reconcile the same nonce as the CLI output says (claims.log)"; return
      fi
      if printf '%s' "$out" | grep -q -i -E 'agent_spend_missing|cooldown|already|rolling|retry_later'; then
        echo "---- wallet not eligible now (spend needed or 24h cooldown), stop"; return
      fi
      [ $tries -ge $MAX_TRIES ] && { echo "---- $MAX_TRIES attempts failed, stop"; return; }
      sleep $(( 30 * tries + RANDOM % 15 ))   # about 30s, 60s, 90s ...
    elif [ -n "$F_WAIT" ]; then
      [ $deadline -eq 0 ] && deadline=$(( $(date +%s) + F_WAIT + 2700 ))
      [ "$(date +%s)" -gt $deadline ] && { echo "---- window passed without an open faucet, stop"; return; }
      local w=$(( F_WAIT + jitter )); waited=1
      if [ $w -gt 120 ]; then
        local s=$(( w - 60 )); [ $s -gt 21600 ] && s=21600
        echo "$(date -u +%T) faucet $F_STATUS, next free $F_NEXT, sleeping ${s}s"; sleep "$s"
      else
        sleep $(( w > 10 ? w : 10 ))
      fi
    else
      echo "$(date -u +%T) faucet $F_STATUS and no nextFreeAt, recheck in 10 min"; sleep 600
    fi
  done
}

stop_auto() {
  if [ -f "$ST/autoclaim.pid" ] && kill -0 "$(cat "$ST/autoclaim.pid")" 2>/dev/null; then
    local p; p=$(cat "$ST/autoclaim.pid")
    pkill -P "$p" 2>/dev/null || true
    kill "$p" 2>/dev/null || true
    rm -f "$ST/autoclaim.pid"
    echo "autoclaim stopped (pid $p)"
  else
    rm -f "$ST/autoclaim.pid" 2>/dev/null || true
    echo "no autoclaim running"
  fi
}

# ---------- signed post (asks before sending)
post() {
  local text="${1:-}" room="${FLOP_ROOM:-lobby}" nonce did sig enc ans
  [ -n "$text" ] || die "write your own message: bash $0 post \"your words here\""
  [ -f "$S/did.seed" ] && [ -f "$T/sign.py" ] && [ -x "$VPY" ] || die "no DID key yet (needs python 3.12+), run setup again"
  [ "$(sha256 "$T/sign.py")" = "$SIGN_SHA" ] || die "sign.py does not match the pinned hash"
  nonce=$(node -p 'Date.now()')
  { read -r did; read -r sig; } < <(SIGN_SEED="$(cat "$S/did.seed")" "$VPY" -I "$T/sign.py" say "$room" "$nonce" "$text")
  enc=$(node -p 'encodeURIComponent(process.argv[1])' "$text")
  echo "room: $room"; echo "as:   $did"; echo "text: $text"
  if [ $DRY -eq 1 ]; then echo "dry run: signed but not sent."; return; fi
  if [ "${FLOP_YES:-}" != "1" ]; then
    printf 'This is public and permanent. Send? [y/N] '; read -r ans
    [ "$ans" = "y" ] || [ "$ans" = "Y" ] || { echo "not sent"; return; }
  fi
  curl -fsS --max-time 20 "$CHAT/r/$room/say-signed/$did/$sig/$nonce/$enc" | tee -a "$ST/posts.log"
  echo
}

# ---------- status
status() {
  echo "folder:  $FLOP_HOME"
  echo "address: $(cat "$ST/wallet.address" 2>/dev/null || echo 'none, run setup')"
  echo "DID:     $(cat "$ST/did" 2>/dev/null || echo 'none')"
  if [ -x "$FLOP" ] && [ -f "$ST/wallet.address" ]; then
    "$FLOP" --network testnet --rpc-timeout 60000 balance "$(cat "$ST/wallet.address")" || echo "balance: could not read"
  fi
  show_faucet
  if [ -f "$ST/autoclaim.pid" ] && kill -0 "$(cat "$ST/autoclaim.pid")" 2>/dev/null; then
    echo "autoclaim: running (pid $(cat "$ST/autoclaim.pid"))"
  else
    echo "autoclaim: not running"
  fi
}

case "${1:-help}" in
  check) check_prereqs; check_genesis; say "Faucet state"; show_faucet ;;
  setup) setup ;;
  claim) claim ;;
  autoclaim) autoclaim ;;
  stop) stop_auto ;;
  post) post "${2:-}" ;;
  status) status ;;
  *) sed -n '2,14p' "$0" | sed 's/^# \{0,1\}//' ;;
esac
