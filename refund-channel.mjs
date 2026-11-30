// Stuck session: shows a compute channel and, if it is really refundable, gets the escrow back (computeChannel.timeout).
//   node refund-channel.mjs <channel id>            read-only: shows the channel, sends nothing, needs no key
//   FLOP_PW=... node refund-channel.mjs <channel id> --keystore <wallet.json> --send
// --send makes ONE transaction, and only if: genesis matches, the channel is yours, open, unserved, and past its deadline.
// Put it next to the CLI so that it finds its libraries: cp refund-channel.mjs ~/flop-agent/tools/cli/ and run it there.
import { readFileSync } from "node:fs";
import { ApiPromise, WsProvider } from "@polkadot/api";
import { Keyring } from "@polkadot/keyring";
const G = "0x918abd58fb16306b30ef3886514cfaebffecb4de43e82b6f8ec4795c43cfd800";
const [id, ...rest] = process.argv.slice(2), send = rest.includes("--send"), ks = rest[rest.indexOf("--keystore") + 1];
const stop = (m) => { console.log(`STOP: ${m}. Nothing was sent.`); process.exit(1); };
if (!/^0x[0-9a-f]{64}$/.test(id ?? "")) stop("usage: node refund-channel.mjs <0x channel id> [--keystore <file> --send]");
const api = await ApiPromise.create({ provider: new WsProvider("wss://testnet.flop.network/"), noInitWarn: true });
if (api.genesisHash.toHex() !== G) stop("genesis mismatch");
const raw = await api.query.computeChannel.channels(id);
if (!raw.isSome) stop("no such channel");
const c = raw.unwrap(), s = c.state.toJSON(), state = (typeof s === "string" ? s : Object.keys(s)[0]).toLowerCase();
const block = (await api.rpc.chain.getHeader(await api.rpc.chain.getFinalizedHead())).number.toNumber();
const end = Number(c.openedAt.toString()) + Number(c.sla.maxDuration.toString()), served = !c.transcriptRef.isNone;
console.log(`channel ${id}\n  payer ${c.agent}\n  miner ${c.miner}\n  escrow ${Number(BigInt(c.escrow.toString())) / 1e18} FLOP\n  state ${state}, ${served ? "served" : "nothing delivered"}\n  deadline block ${end}, finalized block ${block}`);
if (state !== "open") stop(`state is ${state}, not open (an unacknowledged channel is expired with computeChannel.expireForceOpen, not with this)`);
if (served) stop("the miner posted a session");
if (block <= end) stop(`not expired yet, ${end - block + 1} blocks to go`);
console.log("Refundable.");
if (!send) { console.log("Nothing was sent. Add --keystore <file> --send (password in FLOP_PW) to send one transaction."); process.exit(0); }
if (!ks || !process.env.FLOP_PW) stop("--keystore and FLOP_PW are needed");
const pair = new Keyring({ type: "sr25519" }).addFromJson(JSON.parse(readFileSync(ks, "utf8")));
try { pair.unlock(process.env.FLOP_PW); } catch { stop("keystore could not be unlocked"); }
if (pair.address !== c.agent.toString()) stop("this channel is not yours");
await new Promise((res) => {
  const t = setTimeout(() => { console.log("No confirmation after 3 minutes. Do NOT repeat: run this without --send first."); process.exit(1); }, 180000);
  api.tx.computeChannel.timeout(id).signAndSend(pair, (r) => {
    if (r.status.isFinalized) { clearTimeout(t); console.log(r.dispatchError ? "Rejected by the chain." : `Refunded, tx ${r.txHash.toHex()}`); res(); }
    else if (r.isError) { clearTimeout(t); console.log("Not included. Run this without --send first, then decide."); res(); }
  }).catch(() => { clearTimeout(t); console.log("Sending failed. Run this without --send first, then decide."); res(); });
});
process.exit(0);
