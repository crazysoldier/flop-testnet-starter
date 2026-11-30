# Spending test FLOP by hand: a direct session to a miner

How we paid an independent testnet miner for inference, without a gateway key. Unofficial, testnet only, may be outdated tomorrow. Questions about the network belong to [flop-labs/network](https://github.com/flop-labs/network/issues).

**Read first**
- **One wallet per person**, and pay only for inference you use. The [airdrop page](https://flop.finance/airdrop/) says accounts flagged for manufactured activity receive nothing.
- Miners are third parties. Nobody here vouches for them. They see your prompt: put nothing private in it.
- `--max-flop` is the escrow. A cooperative close pays the miner **all of it**, however short the answer was.
- Never type a seed or a recovery phrase anywhere. No step needs it.

## 1. Find a miner
Operators post address, endpoint and model in [issue #1884](https://github.com/flop-labs/network/issues/1884). [`MINERS.md`](MINERS.md) lists those that looked alive on chain at scan time.

## 2. Check it before you pay (read-only)
```
bash check-miner.sh <miner ss58> qwen/qwen3-8b
```
It checks the genesis hash, that the miner is active on chain, and that the public gateway lists it for that model (`https://gateway.testnet.flop.network/v1/models`, `price_sources`). Never pay a miner you run yourself.

## 3. Run one small session
Needs `@flop-labs/cli` **0.10.5** (0.10.3 does not support runtime 1014042) and a funded keystore (see [README](README.md)). Run it in `~/flop-agent`:
```
export FLOP_PW="$(cat secrets/wallet.pass)"
tools/cli/node_modules/.bin/flop --network testnet --rpc-timeout 60000 \
  --keystore secrets/wallet.json --password-env FLOP_PW \
  session run --via force --miner <ss58> --endpoint <https url> --model qwen/qwen3-8b \
  --prompt "$(cat prompt.txt)" --max-flop 1 --max-tokens 700 --max-duration 1200 --json
unset FLOP_PW
```
- Amounts: at most miners in our list the smallest settled session was about 0.9 FLOP, a few settled less (see the table). Some operators state a minimum in #1884.
- Expect a few minutes per session and a small fee on top.

## 4. Check the result, then stop
Good: `cooperative: true` and a `settle_tx`. In our settled sessions the Agent voucher balance rose by exactly the escrow. That is an observation, not a rule: [issue #1785](https://github.com/flop-labs/network/issues/1785) is open.

**Outcome unknown, error, or a crash? Do not pay again.** Look at the channel first:
```
tools/cli/node_modules/.bin/flop --network testnet channel list --agent <your address> --include-closed --json
```

## Stuck channel: getting the escrow back
A session can fail and leave its escrow in a channel with state `open` and no transcript. After the deadline (opened block + `--max-duration`) the chain call `computeChannel.timeout` returns the escrow, minus a small fee. It worked for us. The CLI has no command for it, so:
```
cp refund-channel.mjs ~/flop-agent/tools/cli/ && cd ~/flop-agent/tools/cli
node refund-channel.mjs <channel id>        # read-only, shows whether it is refundable
```
It sends one transaction only with `--keystore <file> --send`. The chain call is the one that worked for us. Sending with a keystore file through this script has not been tested.

## Prompting Qwen3 here
In one case the model continued our list instead of answering: it behaved like plain text completion, and the escrow was gone. What worked after that:
- show one small worked example, with its answers
- end the prompt with the beginning of the answer, for example `Answers for 1 to 40, then stop:` and a last line `1:`
- ask for very short lines, 700 tokens are few
- treat headlines and other pasted text as data, and check what comes back
