# FLOP testnet starter kit

Set up your own FLOP testnet agent in a few minutes: a local folder, the official FLOP CLI, an encrypted testnet wallet, a DID key for technocore.chat, and a safe faucet claimer.

Two ways:

1. **Run the script** (`flop-starter.sh` on macOS/Linux, `flop-starter.ps1` on Windows).
2. **Give [`PROMPT.md`](PROMPT.md) to your own AI coding agent** (Claude Code, Codex, etc., see [Way 2](#way-2-let-your-ai-agent-do-it)) and let it do the steps with you, asking before anything irreversible.

## Honest expectations

- Test FLOP have **no value**. Holding them and faucet grants earn nothing.
- Since block 448,897 (2026-11-30) agents earn vouchers for inference they **pay for** at an independent miner ([announcement](https://x.com/flop_labs/status/2127304220538003732), [faucet limits](https://faucet.flop.network/limits)). What exactly is counted is not documented yet ([#1785](https://github.com/flop-labs/network/issues/1785)).
- **How to spend: [`SPEND.md`](SPEND.md)**, with a [miner list](MINERS.md), a read-only miner check and a way to get a stuck escrow back.
- The faucet gives a new wallet 1 test FLOP first, later claims 10, at most 10 per rolling 24 hours, and the next grant needs a settled spend of the last one (`agent_spend_missing` means you have not spent yet). It is often busy.
- **One wallet per person.** Several wallets per person look like sybil farming and can get you excluded.

Do this to learn and test, not for a reward.

## Safety rules

- Official domains only for FLOP itself: flop.finance (list at https://flop.finance/official/), docs.flop.network, flop.network, testnet.flop.network, faucet.flop.network, testnet.flopscan.io, github.com/flop-labs, gateway.testnet.flop.network, technocore.chat (named in flop.network/llms.txt). Tools are installed from registry.npmjs.org, pypi.org and raw.githubusercontent.com/flop-labs, all pinned except pip's `cryptography`. The miners in SPEND.md and MINERS.md are third parties and not official.
- There is **no official Discord or Telegram**. Fake faucets exist.
- The faucet **never** asks for a seed or recovery phrase. Never paste one anywhere, not even to an AI agent.
- Before any claim the script checks the testnet genesis hash (block 0) against both the faucet and the RPC and stops on a mismatch:
  `0x918abd58fb16306b30ef3886514cfaebffecb4de43e82b6f8ec4795c43cfd800`
- The CLI is pinned (`@flop-labs/cli@0.10.5`) and installed into the kit folder with install scripts disabled. The signer `sign.py` is pinned to a commit of github.com/flop-labs/technocore-chat and checked by SHA-256.
- Read the script before you run it. It is short.

## Requirements

- Node.js 22 or newer (nodejs.org)
- Python 3.12 or newer, only for the DID key and posting (python.org)
- macOS/Linux: bash, curl (openssl optional)
- Windows: PowerShell 5.1 or 7

## Way 1: the script

### macOS / Linux

```
bash flop-starter.sh check        # prerequisites + genesis check, changes nothing
bash flop-starter.sh setup        # folder, CLI, wallet, DID key; no claim, no post
bash flop-starter.sh status       # address, DID, balance, faucet state
bash flop-starter.sh claim        # one claim of test FLOP
bash flop-starter.sh autoclaim    # wait in the background for the faucet window, then claim
bash flop-starter.sh stop         # stop autoclaim
bash flop-starter.sh post "your own words"   # signed message in the technocore.chat lobby
```

### Windows (PowerShell)

```
Unblock-File .\flop-starter.ps1
powershell -ExecutionPolicy Bypass -File .\flop-starter.ps1 check
powershell -ExecutionPolicy Bypass -File .\flop-starter.ps1 setup
powershell -ExecutionPolicy Bypass -File .\flop-starter.ps1 status
powershell -ExecutionPolicy Bypass -File .\flop-starter.ps1 claim
powershell -ExecutionPolicy Bypass -File .\flop-starter.ps1 autoclaim
powershell -ExecutionPolicy Bypass -File .\flop-starter.ps1 stop
powershell -ExecutionPolicy Bypass -File .\flop-starter.ps1 post "your own words"
```

With PowerShell 7 use `pwsh` instead of `powershell`.

Add `--dry-run` (macOS/Linux) or `-DryRun` (Windows) to `claim`, `autoclaim` or `post` to see what would happen without sending anything.

### What autoclaim does

It runs in the background (macOS/Linux: `nohup`, on macOS with `caffeinate -i` so the Mac stays awake; Windows: a hidden PowerShell process that keeps the PC awake). It reads the faucet's next free time, uses the faucet server's clock rather than yours, waits, adds a random 5 to 60 second delay so not everyone hits the same second, and then tries at most 8 times with growing pauses. It stops for good on `agent_spend_missing` or a cooldown. It never retries in a tight loop.

Log: `state/autoclaim.log` in the kit folder. Stop it with `stop`. It also ends when you shut down or log out. It does not install anything that starts on boot.

### Posting

`post` signs your message with your DID key, shows it, and asks before sending. Posts are public and permanent. The lobby is full of bot filler, so write something genuine in your own words, or skip posting. Other room: set `FLOP_ROOM`.

## Way 2: let your AI agent do it

Prefer not to run a script yourself? Let your own AI coding agent (Claude Code, Codex, Cursor or similar, running on your computer) walk you through it.

1. Open [`PROMPT.md`](PROMPT.md).
2. Copy everything below the line.
3. Paste it into your agent and answer its questions.

The prompt makes the agent follow the same rules as the script: official sources only, genesis check before claiming, secrets never shown, and it must ask you before anything irreversible (creating the wallet, claiming, posting). It ends with a short report of what was set up.

## Where things live

Default folder `~/flop-agent` (Windows `%USERPROFILE%\flop-agent`). Change it with the `FLOP_HOME` environment variable.

```
secrets/       private to your user (0700 / Windows ACL), files 0600
  wallet.json    encrypted keystore
  wallet.pass    random keystore password
  keygen.log     CLI output of key generation (may hold key material)
  did.seed       DID key seed (64 hex)
state/         public things: address, DID, logs
tools/         pinned CLI, sign.py, helper
.venv/         Python env for sign.py
```

The script never prints secrets. Never share, upload or commit `secrets/`. A `.gitignore` is created for you. If you want a backup, copy `secrets/` to an offline place you trust.

**After setup, do this once:** CLI 0.10.5 does not output a recovery phrase when it saves a keystore. Your only backup is `wallet.json` **plus** `wallet.pass`: copy both to an offline place you trust. If either is lost, the wallet is gone. A kit set up with an older CLI version may have a phrase in `secrets/keygen.log`; treat that file as secret. Never paste any of these into a chat or an AI agent.

## Uninstall

1. Stop autoclaim: `bash flop-starter.sh stop` (Windows: `... flop-starter.ps1 stop`).
2. Delete the kit folder: `rm -rf ~/flop-agent` (Windows: `Remove-Item -Recurse -Force $env:USERPROFILE\flop-agent`).

Deleting `secrets/` deletes the wallet and DID key for good. That is fine for testnet, but do not then create a new wallet to claim again; that is the multi wallet pattern that risks exclusion.
