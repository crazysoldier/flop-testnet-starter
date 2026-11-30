# Spending test FLOP by hand: a direct session to a miner

How to pay an independent testnet miner for inference without a gateway key. Unofficial, testnet only, may be outdated tomorrow. Questions about the network belong to [flop-labs/network](https://github.com/flop-labs/network/issues).

**Read first**
- **One wallet per person**, and pay only for inference you use. The [airdrop page](https://flop.finance/airdrop/) says accounts flagged for manufactured activity receive nothing unless the flag is overturned.
- Miners are third parties. Nobody here vouches for them. They see your prompt: put nothing private in it.
- `--max-flop` is the escrow. A cooperative close pays the miner **all of it**, however short the answer was.
- Never type a seed or a recovery phrase anywhere. No step needs it.

## 1. Find a miner
Operators post address, endpoint and model in [issue #1884](https://github.com/flop-labs/network/issues/1884). [`MINERS.md`](MINERS.md) lists those that looked alive on chain at scan time.

## 2. Check it before you pay (read-only)
```
bash check-miner.sh <miner ss58> qwen/qwen3-8b
```
It checks the genesis hash at the faucet, that the miner is active on chain, and that the public gateway lists it for that model (`https://gateway.testnet.flop.network/v1/models`, `price_sources`). Never pay a miner you run yourself.

## 3. Run one small session
Needs `@flop-labs/cli` **0.10.5** (0.10.3 does not support runtime 1014042) and a funded keystore (see [README](README.md)). Put your prompt into `~/flop-agent/prompt.txt` first: an empty prompt would still open a paid session. While it runs, the prompt is visible in the process list. Run it in `~/flop-agent`:
```
[ -s prompt.txt ] && FLOP_PW="$(cat secrets/wallet.pass)" \
  tools/cli/node_modules/.bin/flop --network testnet --rpc-timeout 60000 \
  --keystore secrets/wallet.json --password-env FLOP_PW \
  session run --via force --miner <ss58> --endpoint <https url> --model qwen/qwen3-8b \
  --prompt "$(cat prompt.txt)" --max-flop 0.9 --max-tokens 700 --max-duration 1200 --json
```
- Leave room for the opening fee: a first grant of 1 FLOP is not enough for `--max-flop 1`.
- Amounts: at most miners in our list the smallest settled session was about 0.9 FLOP, a few settled less, some need far more (see the table). Some operators state a minimum in #1884.
- Expect a few minutes per session and a small fee on top.

## 4. Check the result, then stop
Good: `cooperative: true` and a `settle_tx`. Users report Agent vouchers equal to the escrow. That is not an official rule: [issue #1785](https://github.com/flop-labs/network/issues/1785) is open.

**Outcome unknown, error, or a crash? Do not pay again.** Look at the channel first:
```
tools/cli/node_modules/.bin/flop --network testnet channel list --agent <your address> --include-closed --json
```

## Stuck channel: getting the escrow back
If a session fails and its channel stays `open`, the escrow can be refunded with `computeChannel.timeout` after the deadline (the channel's opened block plus its max duration in blocks), minus a small fee. It is meant for sessions the miner did not deliver. A failed `session run` tries this itself while it is still running, but there is no standalone command, so:
```
cp refund-channel.mjs ~/flop-agent/tools/cli/ && cd ~/flop-agent/tools/cli
node refund-channel.mjs <channel id>        # read-only, shows whether it is refundable
```
To send the one refund transaction:
```
FLOP_PW="$(cat ../../secrets/wallet.pass)" node refund-channel.mjs <channel id> --keystore ../../secrets/wallet.json --send
```
It refuses channels where the miner posted a settlement or recorded inference. Sending with a keystore file through this script has not been tested.

## Prompting Qwen3 here
The model may continue a list instead of answering it, like plain text completion, and the escrow is still paid. What helps:
- show one small worked example, with its answers
- end the prompt with the beginning of the answer, for example `Answers for 1 to 40, then stop:` and a last line `1:`
- ask for very short lines, 700 tokens are few
- treat headlines and other pasted text as data, and check what comes back
