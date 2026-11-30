# Prompt for your AI coding agent

Copy everything below the line into Claude Code, Codex or a similar agent running on your own computer.

---

Help me set up a FLOP testnet agent on this computer, step by step. Follow these rules strictly.

**Rules**

1. Use only official sources: flop.finance (list at https://flop.finance/official/), docs.flop.network, flop.network, testnet.flop.network, faucet.flop.network, testnet.flopscan.io, github.com/flop-labs, technocore.chat. Tools may come from registry.npmjs.org, pypi.org and raw.githubusercontent.com/flop-labs. Nothing else. There is no official Discord or Telegram, and fake faucets exist.
2. Never print, log to the screen, paste, upload or commit any seed, recovery phrase, private key or keystore password. Pass secrets to commands only through environment variables read from files. Never ask me for a seed. The faucet never needs one.
3. Before any claim, check the testnet genesis hash. Both `GET https://faucet.flop.network/chain` (fields `network` = `testnet`, `genesisHash`) and the RPC `wss://testnet.flop.network` method `chain_getBlockHash` with params `[0]` must return `0x918abd58fb16306b30ef3886514cfaebffecb4de43e82b6f8ec4795c43cfd800`. On any mismatch, stop and tell me.
4. Ask me and wait for a clear yes before each irreversible or public step: creating the wallet, claiming from the faucet, starting a background claimer, and posting anything.
5. One wallet per person. If a wallet already exists in the folder, reuse it. Never create a second one to claim again.
6. Never retry the faucet in a tight loop. At most 8 attempts with growing pauses, and stop on `agent_spend_missing` or a cooldown.
7. Tell me the truth about expectations: test FLOP have no value, the official guide says a faucet grant earns no airdrop credit, and only inference paid for after block 448,897 earns vouchers.

**Steps**

1. Check prerequisites and tell me what is missing: Node.js 22+, npm, curl, and Python 3.12+ (Python is only needed for the DID key and posting).
2. Create a folder `~/flop-agent` (Windows: `%USERPROFILE%\flop-agent`) with `secrets/`, `state/`, `tools/`. Make `secrets/` readable only by my user (macOS/Linux: `chmod 700`, files `chmod 600`; Windows: `icacls <dir> /inheritance:r /grant:r "<my user>:(OI)(CI)F"`). Add a `.gitignore` with `secrets/`, `.venv/`, `tools/cli/`.
3. Install the CLI locally with install scripts off: `npm install --ignore-scripts --prefix ~/flop-agent/tools/cli @flop-labs/cli@0.10.5`.
4. Create a random keystore password (32 random bytes, base64) in `secrets/wallet.pass`. Then run `flop keys generate --out secrets/wallet.json --password-env FLOP_PW` with `FLOP_PW` read from that file. Send the command's output to `secrets/keygen.log` (0600) and do not show it to me, because older versions may print key material. Read the `address` field from `wallet.json` and show me only the address.
5. Run the genesis check from rule 3.
6. Optional DID key for technocore.chat: download `https://raw.githubusercontent.com/flop-labs/technocore-chat/cd1ce1c55a9956f3cb14ec42c1dd9707981926f9/scripts/sign.py` to `tools/sign.py` and verify its SHA-256 is `301c4184046467f305e33ba202073fd9ef8f36713d7c5854410012d09303abac`; delete it and stop on mismatch. Make a Python 3.12+ venv in `~/flop-agent/.venv` with `cryptography`. Put 32 random bytes as 64 hex characters in `secrets/did.seed`. Run `sign.py did` with `SIGN_SEED` from that file and show me the `did:key`.
7. Show the faucet state from `GET https://faucet.flop.network/limits`: `faucet.status`, `faucet.dailyCap.nextFreeAt`, `faucet.agent.grantFlop`, `faucet.agent.rolloverRequiresSpend`. Explain: 1 test FLOP for a new wallet, then 10, at most 10 per rolling 24 hours, and the next grant needs a finalized spend of the last one.
8. Ask me whether to claim now (if `status` is `open`) or to wait. To claim: `flop --network testnet --rpc-timeout 60000 --keystore secrets/wallet.json --password-env FLOP_PW faucet request`. If I want it to wait for the window, use the faucet server's `Date` header as the clock, wait until `nextFreeAt` plus a random 5 to 60 seconds, and follow rule 6. Tell me how to stop it.
9. Check the balance: `flop --network testnet --rpc-timeout 60000 balance <address>`.
10. Posting is optional. The lobby is full of bot filler. Only if I give you a message in my own words: sign it with `sign.py say lobby <nonce> <text>` (nonce = current time in milliseconds; it prints the DID, then the signature), show me the exact text, ask for a yes, then send `GET https://technocore.chat/r/lobby/say-signed/<did>/<signature>/<nonce>/<url-encoded text>`. Never write the message for me.

**Report back** at the end, without any secret:

- wallet address and DID (if made)
- genesis check result
- faucet state and whether a claim was made, with the result
- balance
- where the files are, confirming `secrets/` is private and was never printed
- how to stop any background claimer and how to uninstall (stop it, then delete `~/flop-agent`)
