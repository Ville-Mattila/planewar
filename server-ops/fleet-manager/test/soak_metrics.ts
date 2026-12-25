// NET-35 local soak (not part of `npm test`: it needs Godot). A real FleetManager and FleetAgent run with stand-in match
// processes; the Godot soak `test/soak/metrics_soak.tscn` then pushes as slot 0's process. Writes the soak's log lines
// (what journald files), and both scrapes, to OUT, and checks that every 04 s14 metric is in them.
//   GODOT_BIN=... node --experimental-strip-types --no-warnings test/soak_metrics.ts OUT [--ticks=N] [--write-fixture]
import assert from "node:assert/strict";
import { spawn } from "node:child_process";
import { mkdirSync, writeFileSync } from "node:fs";
import type { AddressInfo } from "node:net";
import { join } from "node:path";
import { fileURLToPath } from "node:url";
import { AgentRig, FAKE } from "./agent_rig.ts";
import { DOC, docMetrics, parseScrape } from "./observability_lib.ts";

const [out, ...flags] = process.argv.slice(2);
assert.ok(out && process.env.GODOT_BIN, "usage: GODOT_BIN=... soak_metrics.ts OUT [--ticks=N] [--write-fixture]");
const ticks = flags.find((f) => f.startsWith("--ticks=")) ?? "--ticks=900";
mkdirSync(out, { recursive: true });

// The stand-in processes must outlive the Godot soak, which takes minutes on a busy machine.
const SOAK_TIMEOUT_MS = 840_000;
const rig = await new AgentRig().start({ serverCmd: [process.execPath, FAKE, `--lifetime-ms=${SOAK_TIMEOUT_MS + 60_000}`] });
await rig.warm();
const url = `http://127.0.0.1:${rig.agent.port}`;
let log = "";
let agentScrape = "";
let last: any = null;
const child = spawn(process.env.GODOT_BIN, ["--headless", "--path", fileURLToPath(new URL("../../../godot", import.meta.url)),
  "res://test/soak/metrics_soak.tscn", "--", ticks], {
  env: { ...process.env, PW_METRICS_URL: `${url}/slots/0/metrics`, PW_PROCESS_TOKEN: rig.pool.procs.get(0)!.token },
  stdio: ["ignore", "pipe", "pipe"], timeout: SOAK_TIMEOUT_MS,
});
child.stdout.on("data", (c) => log += c);
child.stderr.on("data", (c) => log += c);
const poll = setInterval(async () => {
  const text = await (await fetch(`${url}/metrics`)).text();
  const held = (rig.agent.metrics as any).pushes.get(0);
  if (held && text.includes("pw_commands_total")) {
    agentScrape = text;
    last = { match_id: held.matchId, samples: held.samples };
  }
}, 1000);
const code = await new Promise<number | null>((done) => child.on("close", done));
clearInterval(poll);
const fm = await (await fetch(`http://127.0.0.1:${(rig.fm!.address() as AddressInfo).port}/metrics`)).text();
await rig.stop();

writeFileSync(join(out, "match.log"), log);
writeFileSync(join(out, "agent.metrics"), agentScrape);
writeFileSync(join(out, "fleet.metrics"), fm);
assert.equal(code, 0, "the soak failed: see match.log");
const names = new Set(parseScrape(`${agentScrape}\n${fm}`).map((s) => s.name));
const missing = docMetrics(DOC).map((m) => m.name).filter((n) => !names.has(n) && !names.has(`${n}_count`));
assert.deepEqual(missing, [], "04 s14 metrics missing from the scrapes");
if (flags.includes("--write-fixture")) {
  const rows = last.samples.map((s: unknown) => `  ${JSON.stringify(s)}`).join(",\n");
  writeFileSync(new URL("./fixtures/match_push.json", import.meta.url),
    `{"match_id": ${JSON.stringify(last.match_id)}, "samples": [\n${rows}\n]}\n`);
}
console.log(`soak ok: ${names.size} metric names, ${log.split("\n").filter((l) => l.startsWith('{"t"')).length} log lines`);
