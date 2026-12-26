// FleetAgent configuration (NET-29): the environment only (systemd EnvironmentFile, server-ops/RUNBOOK.md). A bad value
// stops the agent with exit 2; the message names the variable, never its value.
import { loadJoinKeys, ENV_CURRENT, ENV_PREVIOUS } from "../join_token.ts";
import type { Limits } from "./house.ts";
import { SHA256_HEX } from "../requests.ts";

export const MAX_ACTIVE = 6; // R0 C1-22
export const CONTROL_PORT_BASE = 32000; // 04 s9.2: the match process listens on 127.0.0.1:32000+slot
export const CRASH_LINES = 2000; // 04 s9.2
const DAY_MS = 24 * 3600_000;
const MB = 1024 * 1024;
// The state directory (house.ts). Ages follow 04 s9.4 (replays, results) and s12.1 (crash bundles).
const LIMITS = {
  replay: { maxAgeMs: 14 * DAY_MS, maxBytes: 4096 * MB },
  spool: { maxAgeMs: 14 * DAY_MS, maxBytes: 100 * MB },
  crash: { maxAgeMs: 30 * DAY_MS, maxBytes: 2048 * MB, maxCount: 50 },
};
const MIN_SECRET_CHARS = 32;

export interface S3Config {
  endpoint: string;
  region: string;
  bucket: string;
  accessKey: string;
  secretKey: string;
}

export interface AgentConfig {
  host: string;
  agentSecret: string;
  fmUrl: string;
  bind: string;
  port: number;
  serverCmd: string[]; // the agent appends `--role server --pool-slot N`
  version: string;
  contentHash: string;
  maxActive: number; // the pool is this plus 1 spare
  stateDir: string;
  controlPortBase: number;
  childEnv: Record<string, string>; // passed to the match processes: the join keys and, if set, the replay upload
  s3: S3Config;
  limits: { replay: Limits; spool: Limits; crash: Limits };
  // Timing. Not configurable from the environment except the last.
  houseMs: number;
  registerMs: number; // 04 s9.3: every 5 s
  respawnMs: number; // acceptance: respawn within 1 s
  readyTimeoutMs: number; // a process that never opens its control port is ended
  probeMs: number;
  journalSettleMs: number; // journald reads the stream asynchronously
  bundleRetryMs: number; // between the tries to write a crash bundle
  lostKillAfterMs: number; // a process of a lost match is ended after this even if it still answers
}

type Env = Record<string, string | undefined>;

function need(env: Env, name: string): string {
  const v = env[name] ?? "";
  if (v === "") throw new Error(`${name} is not set`);
  return v;
}

// The rule of the match process (NET-30): a bearer never crosses a network in the clear.
function url(name: string, value: string): string {
  if (!/^(https:\/\/[^/]|http:\/\/(127\.0\.0\.1|localhost)(:\d+)?(\/|$))/.test(value)) {
    throw new Error(`${name} must be https (http only on loopback)`);
  }
  return value.replace(/\/$/, "");
}

function int(env: Env, name: string, fallback: number, min: number, max: number): number {
  const v = Number(env[name] || fallback);
  if (!Number.isInteger(v) || v < min || v > max) throw new Error(`${name} must be an integer ${min}-${max}`);
  return v;
}

function command(env: Env): string[] {
  let v: unknown;
  try {
    v = JSON.parse(need(env, "FA_SERVER_CMD"));
  } catch (e) {
    throw new Error(e instanceof SyntaxError ? "FA_SERVER_CMD is not JSON" : (e as Error).message);
  }
  if (!Array.isArray(v) || v.length === 0 || v.some((s) => typeof s !== "string" || s === "")) {
    throw new Error("FA_SERVER_CMD must be a non-empty JSON array of strings");
  }
  return v;
}

export function loadAgentConfig(env: Env): AgentConfig {
  const host = need(env, "FA_HOST");
  if (!/^[a-z0-9-]{1,32}$/.test(host)) throw new Error("FA_HOST must match [a-z0-9-]{1,32}");
  const agentSecret = need(env, "FA_AGENT_SECRET");
  if (agentSecret.length < MIN_SECRET_CHARS) throw new Error(`FA_AGENT_SECRET is shorter than ${MIN_SECRET_CHARS} characters`);
  const contentHash = need(env, "FA_CONTENT_HASH");
  if (!new RegExp(SHA256_HEX).test(contentHash)) throw new Error("FA_CONTENT_HASH must be 64 lower-case hex characters");
  loadJoinKeys(env); // fail here, not in every match process
  const childEnv: Record<string, string> = { [ENV_CURRENT]: env[ENV_CURRENT]! };
  for (const name of [ENV_PREVIOUS, "PW_REPLAY_UPLOAD_URL", "PW_REPLAY_UPLOAD_TOKEN"]) {
    if (env[name]) childEnv[name] = env[name];
  }
  if (env.PW_REPLAY_UPLOAD_URL) url("PW_REPLAY_UPLOAD_URL", env.PW_REPLAY_UPLOAD_URL);
  // The match process's rule (FleetEnv): the token goes into a header. Caught here, or every process would refuse it.
  if (env.PW_REPLAY_UPLOAD_TOKEN && !/^[\x21-\x7e]+$/.test(env.PW_REPLAY_UPLOAD_TOKEN)) {
    throw new Error("PW_REPLAY_UPLOAD_TOKEN has whitespace or control characters");
  }
  return {
    host,
    agentSecret,
    fmUrl: url("FA_FM_URL", need(env, "FA_FM_URL")),
    bind: env.FA_BIND || "127.0.0.1",
    port: int(env, "FA_PORT", 32900, 0, 65535),
    serverCmd: command(env),
    version: need(env, "FA_VERSION"),
    contentHash,
    maxActive: int(env, "FA_MAX_ACTIVE", MAX_ACTIVE, 1, MAX_ACTIVE),
    stateDir: env.FA_STATE_DIR || "/var/lib/planewar",
    controlPortBase: int(env, "FA_CONTROL_PORT_BASE", CONTROL_PORT_BASE, 1, 65000),
    childEnv,
    s3: {
      endpoint: need(env, "FA_S3_ENDPOINT").replace(/\/$/, ""),
      region: need(env, "FA_S3_REGION"),
      bucket: need(env, "FA_S3_BUCKET"),
      accessKey: need(env, "FA_S3_ACCESS_KEY"),
      secretKey: need(env, "FA_S3_SECRET_KEY"),
    },
    limits: LIMITS,
    houseMs: 60_000,
    registerMs: 5000,
    respawnMs: 100,
    readyTimeoutMs: 60_000,
    probeMs: 2000,
    journalSettleMs: 500,
    bundleRetryMs: 30_000,
    // Longest hard end (2,400 s) plus the result spool window (600 s).
    lostKillAfterMs: int(env, "FA_LOST_KILL_AFTER_S", 3000, 60, 86400) * 1000,
  };
}
