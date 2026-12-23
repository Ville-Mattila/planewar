// Shared rig of the FleetManager tests (NET-28): the real HTTP server on an ephemeral loopback port, an in-memory
// database, a manual clock, a fake agent relay and a fake Nakama. Every secret is generated per run.
import { randomBytes } from "node:crypto";
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import type { AddressInfo } from "node:net";
import type { Config, HostConfig } from "../src/config.ts";
import { createHttpServer, sha256Hex } from "../src/http.ts";
import type { Ack, HostRelay, Nakama } from "../src/outbound.ts";
import { createService, openDb, type Service } from "../src/service.ts";

export const F = JSON.parse(readFileSync(
  new URL("../../../godot/test/net/server/fixtures/fleet_payloads.json", import.meta.url), "utf8"));
export const SCHEMA_PATH = new URL("../../../tools/schemas/match_config.schema.json", import.meta.url);

export const secret = (): string => randomBytes(32).toString("hex");
export const clone = <T>(v: T): T => JSON.parse(JSON.stringify(v));
export const uuid = (n: number): string => `${n.toString(16).padStart(8, "0")}-0000-4000-8000-000000000000`;

export class FakeRelay implements HostRelay {
  sent: { host: string; slot: number; body: any }[] = [];
  killed: { host: string; slot: number }[] = [];
  wrong: string[] = []; // kills that did not name the process in that slot: every scenario asserts none
  tokenOf: (host: string, slot: number) => string = () => "";
  answers: Ack[] = []; // consumed in order; "ack" when empty
  async allocate(host: HostConfig, slot: number, body: unknown): Promise<Ack> {
    this.sent.push({ host: host.name, slot, body: clone(body) });
    return this.answers.shift() ?? "ack";
  }
  unreachable = false;
  dead = new Set<string>(); // confirmed kills not yet respawned
  async kill(host: HostConfig, slot: number, processTokenHash: string): Promise<boolean> {
    this.killed.push({ host: host.name, slot });
    if (processTokenHash !== sha256Hex(this.tokenOf(host.name, slot))) this.wrong.push(`${host.name}:${slot}`);
    if (!this.unreachable) this.dead.add(`${host.name}:${slot}`);
    return !this.unreachable;
  }
}

export class FakeNakama implements Nakama {
  calls: { id: string; body: any }[] = [];
  down = false;
  during: (() => Promise<void>) | null = null; // runs while a call is in flight
  async rpc(id: string, payload: string): Promise<boolean> {
    this.calls.push({ id, body: JSON.parse(payload) });
    await this.during?.();
    return !this.down;
  }
}

export function config(names: string[]): Config {
  return {
    bind: "127.0.0.1", port: 0, dbPath: ":memory:", nakamaSecret: secret(), adminToken: secret(),
    nakamaUrl: "http://127.0.0.1:1", nakamaHttpKey: secret(),
    joinKeys: { current: randomBytes(32), previous: null },
    hosts: new Map(names.map((name, i) => [name, {
      name, region: "eu-central", domain: `${name}.eu.example`, ip: `192.0.2.${i + 1}`,
      relayUrl: `http://127.0.0.1:${9000 + i}`, maxActive: 6, agentSecret: secret(),
    }])),
    matchSchemaPath: SCHEMA_PATH, allowTinyTest: false, retentionDays: 14, endedKillAfterS: 900,
  };
}

export class Rig {
  clock = { ms: 1_800_000_000_000 };
  relay = new FakeRelay();
  nakama = new FakeNakama();
  logs: string[] = [];
  cfg: Config;
  svc: Service;
  base = "";
  tokens = new Map<string, string>(); // "host:slot" -> process token
  server: ReturnType<typeof createHttpServer>;

  constructor(hosts: string[] = ["gh1"], db = openDb(":memory:"), cfg = config(hosts), startMs?: number) {
    if (startMs !== undefined) this.clock.ms = startMs;
    this.cfg = cfg;
    this.relay.tokenOf = (host, slot) => this.token(host, slot);
    this.svc = createService(cfg, {
      relay: this.relay, nakama: this.nakama, db, now: () => this.clock.ms,
      log: (event, fields) => this.logs.push(JSON.stringify({ event, ...fields })),
    });
    this.server = createHttpServer(this.svc);
  }

  async start(): Promise<this> {
    await new Promise<void>((done) => this.server.listen(0, "127.0.0.1", done));
    this.base = `http://127.0.0.1:${(this.server.address() as AddressInfo).port}`;
    return this;
  }

  stop(): void {
    this.server.close();
    this.server.closeAllConnections();
  }

  advance(seconds: number): void {
    this.clock.ms += seconds * 1000;
  }

  async call(method: string, path: string, token: string, body?: unknown, headers: Record<string, string> = {}) {
    const r = await fetch(this.base + path, {
      method,
      headers: { ...(token ? { authorization: `Bearer ${token}` } : {}), "content-type": "application/json", ...headers },
      body: body === undefined ? undefined : typeof body === "string" ? body : JSON.stringify(body),
    });
    const text = await r.text();
    return { status: r.status, text, body: text.startsWith("{") ? JSON.parse(text) : null };
  }

  token(host: string, slot: number): string {
    const key = `${host}:${slot}`;
    if (!this.tokens.has(key)) this.tokens.set(key, secret());
    return this.tokens.get(key)!;
  }

  /** A register call for `host` with the given SessionPhase per slot (slot i = states[i]). */
  register(host: string, states: number[] = [0, 0, 0, 0, 0, 0, 0]) {
    return this.call("POST", `/v1/agents/${host}/register`, this.cfg.hosts.get(host)!.agentSecret, {
      version: "1.0.0", content_hash: "ab".repeat(32),
      pool: states.map((state, slot) => ({ slot, process_token_hash: sha256Hex(this.token(host, slot)), state })),
    });
  }

  allocate(body: any = F.allocate_request) {
    return this.call("POST", "/v1/allocate", this.cfg.nakamaSecret, body, { "x-nakama-request-id": "req-1" });
  }

  /** The agent replaces every killed process and registers `hosts` afresh. */
  async respawn(...hosts: string[]): Promise<void> {
    for (const key of this.relay.dead) this.tokens.set(key, secret());
    this.relay.dead.clear();
    for (const host of hosts) await this.register(host);
  }

  async warm(): Promise<number> {
    return (await this.call("GET", "/v1/health", "")).body.warm_total;
  }

  /** The request fixture under another match id. */
  request(n: number): any {
    return { ...clone(F.allocate_request), match_id: uuid(n) };
  }

  /** Token of the process the latest allocation went to. */
  processToken(): string {
    const last = this.relay.sent[this.relay.sent.length - 1];
    return this.token(last.host, last.slot);
  }

  post(what: "heartbeat" | "result" | "abort" | "report", body: unknown, token = this.processToken(),
    matchId: string = F.match_id) {
    return this.call("POST", `/v1/matches/${matchId}/${what}`, token, body);
  }
}

/** A test with a started rig that is always stopped, so a failure cannot leave a listener open. */
export function scenario(name: string, hosts: string[], run: (rig: Rig) => Promise<void>): void {
  test(name, async () => {
    const rig = await new Rig(hosts).start();
    try {
      await run(rig);
      assert.deepEqual(rig.relay.wrong, []);
    } finally {
      rig.stop();
    }
  });
}
