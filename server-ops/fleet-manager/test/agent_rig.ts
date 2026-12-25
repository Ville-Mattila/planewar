// Shared rig of the FleetAgent tests (NET-29): a real agent with fake match processes, a file journal in place of
// journald, a fake object storage that checks every signature, and (when asked) the real FleetManager over HTTP.
import { createHash, randomBytes } from "node:crypto";
import { mkdtempSync, openSync, readFileSync, rmSync } from "node:fs";
import { createServer as createTcp, type Server as TcpServer } from "node:net";
import { createServer, type Server } from "node:http";
import type { AddressInfo } from "node:net";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { fileURLToPath } from "node:url";
import { startAgent, type Agent } from "../src/agent/agent.ts";
import { loadAgentConfig, type AgentConfig } from "../src/agent/config.ts";
import type { Journal } from "../src/agent/journal.ts";
import { authorization } from "../src/agent/s3.ts";
import { createHttpServer } from "../src/http.ts";
import { sweep } from "../src/matches.ts";
import { httpRelay } from "../src/outbound.ts";
import { createService, openDb, type Service } from "../src/service.ts";
import { F, FakeNakama, config, secret, uuid } from "./rig.ts";

export const FAKE = fileURLToPath(new URL("./fake_match_process.mjs", import.meta.url));

const made = new Set<string>();
// Also after a test that timed out or threw past its own clean-up.
process.on("exit", () => {
  for (const dir of made) rmSync(dir, { recursive: true, force: true, maxRetries: 5 });
});

/** A folder of this run in the temp directory, removed when the test process ends at the latest. */
export function tempDir(prefix: string): string {
  const dir = mkdtempSync(join(tmpdir(), prefix));
  made.add(dir);
  return dir;
}

function tryListen(port: number): Promise<TcpServer | null> {
  return new Promise((done) => {
    const server = createTcp();
    server.once("error", () => done(null));
    server.listen(port, "127.0.0.1", () => done(server));
  });
}

/** Ten ports of a rig's own: the last one is held as a lock against other rigs (the test files run in parallel), and
 * the seven control ports below it are checked to be free. */
export async function claimPorts(): Promise<{ base: number; lock: TcpServer }> {
  for (let tries = 0; tries < 200; tries++) {
    const base = 20000 + Math.floor(Math.random() * 1000) * 10;
    const lock = await tryListen(base + 9);
    if (!lock) continue;
    let free = true;
    for (let slot = 0; slot < 7 && free; slot++) {
      const probe = await tryListen(base + slot);
      free = probe !== null;
      await new Promise((done) => probe ? probe.close(done) : done(null));
    }
    if (free) return { base, lock };
    lock.close();
  }
  throw new Error("no free block of ports");
}

export function fileJournal(dir: string, broken: () => boolean = () => false): Journal {
  return {
    wrap: (tag, argv) => {
      if (broken()) throw new Error("ENOSPC: no space left on device");
      return { argv, outFd: openSync(join(dir, `${tag}.log`), "a") };
    },
    tail: async (tag, lines) => readFileSync(join(dir, `${tag}.log`), "utf8").split("\n").slice(-lines - 1).join("\n"),
  };
}

export async function until(what: string, ok: () => unknown, ms = 10_000): Promise<void> {
  const end = Date.now() + ms;
  while (!await ok()) {
    if (Date.now() > end) throw new Error(`timed out waiting for ${what}`);
    await new Promise((done) => setTimeout(done, 10));
  }
}

async function listen(server: Server): Promise<string> {
  await new Promise<void>((done) => server.listen(0, "127.0.0.1", done));
  return `http://127.0.0.1:${(server.address() as AddressInfo).port}`;
}

export class FakeStorage {
  objects = new Map<string, string>(); // "/bucket/key" -> body
  down = false;
  refused: string[] = []; // bad signatures
  cfg = { endpoint: "", region: "eu-central", bucket: "pw-crash", accessKey: "AKTEST", secretKey: secret() };
  server = createServer((req, res) => {
    const chunks: Buffer[] = [];
    req.on("data", (c) => chunks.push(c));
    req.on("end", () => {
      const body = Buffer.concat(chunks);
      const hash = createHash("sha256").update(body).digest("hex");
      const signed = { host: req.headers.host!, "x-amz-content-sha256": hash, "x-amz-date": String(req.headers["x-amz-date"]) };
      if (this.down) return void res.writeHead(503).end();
      if (req.headers.authorization !== authorization(req.method!, req.url!, signed, hash, this.cfg)) {
        this.refused.push(req.url!);
        return void res.writeHead(403).end();
      }
      this.objects.set(req.url!, body.toString("utf8"));
      res.writeHead(200).end();
    });
  });
}

export class AgentRig {
  dir = tempDir("pw-agent-");
  storage = new FakeStorage();
  logs: any[] = [];
  agent!: Agent;
  cfg!: AgentConfig;
  nakama = new FakeNakama();
  svc: Service | null = null;
  fm: Server | null = null;
  fmCfg = config(["gh1"]);
  clockOffsetMs = 0;
  journalBroken = false;
  private lock: TcpServer | null = null;

  /** `fmUrl` empty: the real FleetManager is started. */
  async start(over: Partial<AgentConfig> = {}, fmUrl = ""): Promise<this> {
    const ports = await claimPorts();
    this.lock = ports.lock;
    this.storage.cfg.endpoint = await listen(this.storage.server);
    if (fmUrl === "") {
      this.svc = createService(this.fmCfg, {
        relay: httpRelay(), nakama: this.nakama, db: openDb(":memory:"), now: () => Date.now() + this.clockOffsetMs,
        log: () => {},
      });
      this.fm = createHttpServer(this.svc);
      fmUrl = await listen(this.fm);
    }
    // The shipped values (so that the 1 s respawn is the production one), with the test's addresses and short waits.
    const shipped = loadAgentConfig({
      FA_HOST: "gh1", FA_AGENT_SECRET: this.fmCfg.hosts.get("gh1")!.agentSecret, FA_FM_URL: fmUrl,
      FA_SERVER_CMD: JSON.stringify([process.execPath, FAKE]), FA_VERSION: "1.0.0", FA_CONTENT_HASH: "ab".repeat(32),
      FA_STATE_DIR: join(this.dir, "state"), FA_CONTROL_PORT_BASE: String(ports.base),
      PW_JOIN_KEY_CURRENT: randomBytes(32).toString("hex"), PW_JOIN_KEY_PREVIOUS: randomBytes(32).toString("hex"),
      PW_REPLAY_UPLOAD_URL: "https://upload.example", PW_REPLAY_UPLOAD_TOKEN: secret(),
      FA_S3_ENDPOINT: this.storage.cfg.endpoint, FA_S3_REGION: this.storage.cfg.region,
      FA_S3_BUCKET: this.storage.cfg.bucket, FA_S3_ACCESS_KEY: this.storage.cfg.accessKey,
      FA_S3_SECRET_KEY: this.storage.cfg.secretKey,
    });
    this.cfg = { ...shipped, port: 0, registerMs: 100, readyTimeoutMs: 20_000, probeMs: 300, journalSettleMs: 50, bundleRetryMs: 300, ...over };
    this.agent = await startAgent(this.cfg, fileJournal(this.dir, () => this.journalBroken),
      (event, fields) => this.logs.push({ event, ...fields }));
    this.fmCfg.hosts.get("gh1")!.relayUrl = `http://127.0.0.1:${this.agent.port}`;
    return this;
  }

  async stop(): Promise<void> {
    try {
      await this.agent?.stop();
    } finally {
      for (const s of [this.fm, this.storage.server]) {
        s?.close();
        s?.closeAllConnections();
      }
      this.lock?.close();
      rmSync(this.dir, { recursive: true, force: true, maxRetries: 5 });
    }
  }

  get pool() {
    return this.agent.pool;
  }

  /** The whole pool booted and, with a FleetManager, registered. */
  async warm(n = 7): Promise<void> {
    await until(`${n} warm`, () => this.pool.warm() === n, 30_000);
    if (this.svc) await until(`FleetManager sees ${n}`, async () => (await this.fmGet("/v1/health")).warm_total === n);
  }

  async fmGet(path: string): Promise<any> {
    const r = await fetch(`http://127.0.0.1:${(this.fm!.address() as AddressInfo).port}${path}`,
      { headers: { authorization: `Bearer ${this.fmCfg.adminToken}` } });
    return r.json();
  }

  async fmPost(path: string, token: string, body: unknown, headers: Record<string, string> = {}): Promise<number> {
    const r = await fetch(`http://127.0.0.1:${(this.fm!.address() as AddressInfo).port}${path}`, {
      method: "POST", body: JSON.stringify(body),
      headers: { authorization: `Bearer ${token}`, "content-type": "application/json", ...headers },
    });
    await r.body?.cancel();
    return r.status;
  }

  allocate(n: number): Promise<number> {
    return this.fmPost("/v1/allocate", this.fmCfg.nakamaSecret, { ...F.allocate_request, match_id: uuid(n) },
      { "x-nakama-request-id": `req-${n}` });
  }

  status(n: number): string {
    return (this.svc!.db.prepare("SELECT status FROM matches WHERE match_id = ?").get(uuid(n)) as any)?.status;
  }

  sweep(afterS: number): void {
    this.clockOffsetMs += afterS * 1000;
    sweep(this.svc!);
  }

  proc(n: number) {
    return [...this.pool.procs.values()].find((p) => p.matchId === uuid(n))!;
  }

  /** A call to the relay, as FleetManager makes it. */
  async relay(slot: number, what: "allocate" | "kill", body: unknown, token = this.cfg.agentSecret): Promise<number> {
    const r = await fetch(`http://127.0.0.1:${this.agent.port}/slots/${slot}/${what}`,
      { method: "POST", headers: { authorization: `Bearer ${token}` }, body: JSON.stringify(body) });
    await r.body?.cancel();
    return r.status;
  }

  /** A /test/* switch of the fake process in `slot`. */
  async poke(slot: number, what: string, body?: unknown): Promise<any> {
    const r = await fetch(`http://127.0.0.1:${this.cfg.controlPortBase + slot}/test/${what}`,
      { method: "POST", body: body === undefined ? undefined : JSON.stringify(body) });
    const text = await r.text();
    return text === "" ? null : JSON.parse(text);
  }
}
