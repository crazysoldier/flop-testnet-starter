// Stuck session: shows a compute channel and, if it is really refundable, gets the escrow back (computeChannel.timeout).
//   node refund-channel.mjs <channel id>            read-only: shows the channel, sends nothing, needs no key
//   FLOP_PW="$(cat ../../secrets/wallet.pass)" node refund-channel.mjs <channel id> --keystore ../../secrets/wallet.json --send
// --send makes ONE transaction, and only if: genesis matches, the channel is yours, open, past its deadline, with no
// settlement and no recorded inference. Exit code 0 only when read-only and refundable, or when the refund is confirmed.
// It finds its libraries next to the CLI: cp refund-channel.mjs ~/flop-agent/tools/cli/ and run it there.
import { readFileSync } from "node:fs";
import { ApiPromise, WsProvider } from "@polkadot/api";
import { Keyring } from "@polkadot/keyring";
const G = "0x918abd58fb16306b30ef3886514cfaebffecb4de43e82b6f8ec4795c43cfd800";
const stop = (m) => { console.log(`STOP: ${m}. Nothing was sent.`); process.exit(1); };
const unknown = (m) => { console.log(`OUTCOME UNKNOWN: ${m}. Do not send again: run this without --send first.`); process.exit(1); };
const args = process.argv.slice(2), id = args.shift();
let send = false, ks = null;
while (args.length) {
  const a = args.shift();
  if (a === "--send" && !send) send = true;
  else if (a === "--keystore" && ks === null && args[0] && !args[0].startsWith("--")) ks = args.shift();
  else stop("usage: node refund-channel.mjs <0x channel id> [--keystore <file> --send]");
}
if (!/^0x[0-9a-f]{64}$/.test(id ?? "")) stop("usage: node refund-channel.mjs <0x channel id> [--keystore <file> --send]");
if (send && (!ks || !process.env.FLOP_PW)) stop("--send needs --keystore <file> and the password in FLOP_PW");
const slow = setTimeout(() => stop("the RPC does not answer"), 60000);
const api = await ApiPromise.create({ provider: new WsProvider("wss://testnet.flop.network/"), noInitWarn: true });
if (api.genesisHash.toHex() !== G) stop("genesis mismatch");
const head = await api.rpc.chain.getFinalizedHead(), at = await api.at(head), q = at.query.computeChannel;
const raw = await q.channels(id);
if (!raw.isSome) stop("no such channel");
const c = raw.unwrap(), s = c.state.toJSON(), state = (typeof s === "string" ? s : Object.keys(s)[0]).toLowerCase();
if (!q.channelToplocEvidence) stop("this runtime has no evidence storage, the script is outdated");
const worked = !(await q.channelToplocEvidence(id)).isEmpty, settled = !c.transcriptRef.isNone;
const block = (await api.rpc.chain.getHeader(head)).number.toNumber(), end = Number(c.openedAt.toString()) + Number(c.sla.maxDuration.toString());
clearTimeout(slow);
console.log(`channel ${id}\n  payer ${c.agent}\n  miner ${c.miner}\n  escrow ${Number(BigInt(c.escrow.toString())) / 1e18} FLOP\n  state ${state}, ${settled ? "settlement posted" : "no settlement posted"}, ${worked ? "inference recorded on chain" : "no inference recorded on chain"}\n  deadline block ${end}, finalized block ${block}`);
if (state !== "open") stop(`state is ${state}, not open (an unacknowledged channel is expired with computeChannel.expireForceOpen, not with this)`);
if (settled) stop("the miner posted a settlement");
if (worked) stop("the miner recorded inference for this channel, so this is not a case for a refund");
if (block <= end) stop(`not expired yet, ${end - block + 1} blocks to go`);
console.log("Refundable.");
if (!send) { console.log("Nothing was sent. --keystore <file> --send (password in FLOP_PW) sends one transaction."); process.exit(0); }
let pair;
try {
  pair = new Keyring({ type: "sr25519" }).addFromJson(JSON.parse(readFileSync(ks, "utf8")));
  pair.unlock(process.env.FLOP_PW);
} catch { stop("the keystore could not be read or unlocked"); }
if (pair.address !== c.agent.toString()) stop("this channel is not yours");
setTimeout(() => unknown("no confirmation after 3 minutes"), 180000);
api.tx.computeChannel.timeout(id).signAndSend(pair, (r) => {
  if (r.status.isFinalized) {
    const hit = r.events.some(({ event: e }) => e.section === "computeChannel" && e.method === "TimedOutRefunded" && e.data.some((d) => d.toHex() === id));
    if (r.dispatchError) { console.log("Rejected by the chain, the escrow did not move (the fee is gone)."); process.exit(1); }
    if (!hit) unknown("finalized, but without a refund event for this channel");
    console.log(`Refunded, tx ${r.txHash.toHex()}`); process.exit(0);
  } else if (r.isError) unknown("the transaction was dropped or not finalized in time");
}).catch(() => unknown("sending failed"));
