// Stand-in for the headless match process in the FleetAgent tests (NET-29): the control port of 04 s9.2 plus
// /test/* switches to crash, exit or hang it. It gives up after a minute (--lifetime-ms) so a broken test leaves nothing behind.
import { writeFileSync } from "node:fs";
import { createServer } from "node:http";
import { join } from "node:path";

const env = process.env;
console.log(`boot ${process.argv.slice(2).join(" ")} token=${env.PW_PROCESS_TOKEN}`);
if (process.argv.includes("--boot-fail")) process.exit(3);
if (process.argv.includes("--boot-exit0")) process.exit(0);
const life = process.argv.find((a) => a.startsWith("--lifetime-ms="));
setTimeout(() => process.exit(9), Number(life?.split("=")[1] ?? 60_000));

const server = createServer((req, res) => {
  const chunks = [];
  req.on("data", (c) => chunks.push(c));
  req.on("end", () => {
    const body = chunks.length > 0 ? JSON.parse(Buffer.concat(chunks).toString("utf8")) : null;
    const reply = (status, json) => res.writeHead(status).end(json === undefined ? "" : JSON.stringify(json));
    if (req.url === "/allocate") {
      if (req.headers.authorization !== `Bearer ${env.PW_PROCESS_TOKEN}`) return reply(401);
      // Answers late, as a busy process does: allocations arriving together overlap.
      return void setTimeout(() => {
        if (body.config.map_id === "anvil") return reply(422);
        console.log(`allocated ${body.config.match_id} keys=${Object.keys(body).sort()}`);
        // As ReplayWriter does: `.pwr.part` while the match runs, renamed only when it is finished.
        writeFileSync(join(env.PW_REPLAY_DIR, `${body.config.match_id}.pwr.part`), `replay of ${body.config.match_id}`);
        reply(204);
      }, 200);
    }
    if (req.url === "/test/print") {
      console.log(body.text);
      return reply(204);
    }
    if (req.url === "/test/env") return reply(200, env);
    if (req.url === "/test/exit") {
      console.log("last words");
      reply(204);
      setTimeout(() => process.exit(body.code), 20);
      return;
    }
    if (req.url === "/test/hang") {
      reply(204);
      // Blocks the event loop without using the CPU: connections are accepted and never answered.
      setTimeout(() => Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, 60_000), 20);
      return;
    }
    reply(404);
  });
});
if (!process.argv.includes("--never-listen")) server.listen(Number(env.PW_CONTROL_PORT), "127.0.0.1");
