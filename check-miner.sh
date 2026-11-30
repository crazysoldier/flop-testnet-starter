#!/usr/bin/env bash
# Read-only check of a FLOP testnet miner before you pay it. No key, no transaction, does not contact the miner.
#   bash check-miner.sh <miner ss58> <model slug>      e.g. bash check-miner.sh 5... qwen/qwen3-8b
set -euo pipefail
M=${1:-}; MODEL=${2:-}; G=0x918abd58fb16306b30ef3886514cfaebffecb4de43e82b6f8ec4795c43cfd800
[[ "$M" =~ ^5[1-9A-HJ-NP-Za-km-z]{47}$ && "$MODEL" =~ ^[a-z0-9._/-]{1,60}$ ]] || { sed -n 2,3p "$0"; exit 2; }
FLOP=${FLOP_CLI:-${FLOP_HOME:-$HOME/flop-agent}/tools/cli/node_modules/.bin/flop}; [ -x "$FLOP" ] || { echo "no FLOP CLI at $FLOP (run the starter kit, or set FLOP_CLI)"; exit 1; }
command -v python3 >/dev/null || { echo "needs python3"; exit 1; }
bad=0
g=$(curl -fsS --max-time 15 https://faucet.flop.network/chain | python3 -c 'import sys,json;d=json.load(sys.stdin);print(d["network"],d["genesisHash"])')
[ "$g" = "testnet $G" ] && echo "ok   genesis (at the faucet)" || { echo "STOP genesis mismatch: $g"; exit 1; }
v=$("$FLOP" --version); [ "$v" = 0.10.5 ] && echo "ok   CLI $v" || { echo "BAD  CLI is $v, this guide needs 0.10.5"; bad=1; }
i=$("$FLOP" --network testnet --rpc-timeout 60000 info "$M" --json 2>/dev/null || true)
grep -q '"active": *true' <<<"$i" && echo "ok   active on chain" || { echo "BAD  not active on chain (or the RPC did not answer)"; bad=1; }
n=0; for k in 1 2 3; do
  curl -fsS --max-time 20 https://gateway.testnet.flop.network/v1/models | python3 -c '
import sys,json
m,a=sys.argv[1:]
sys.exit(not any(x["id"]==m and any(s["miner_address"]==a for s in x["x-flop"].get("price_sources") or []) for x in json.load(sys.stdin)["data"]))' "$MODEL" "$M" 2>/dev/null && n=$((n+1)) || true
  [ $k = 3 ] || sleep 10; done
[ $n -ge 2 ] && echo "ok   gateway lists it for $MODEL ($n of 3 samples)" || { echo "BAD  gateway lists it in only $n of 3 samples"; bad=1; }
[ $bad = 0 ] && echo "Looks usable right now. That is no guarantee: start small." || echo "Do not pay it now."
exit $bad
