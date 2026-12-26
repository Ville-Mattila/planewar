// Configuration from the environment only (NET-28). Errors name the variable, never its value.
import { loadJoinKeys, type JoinKeys } from "./join_token.ts";

export const MAX_ACTIVE = 6; // R0 C1-22: PLAYING + ALLOCATED per host
export const RETENTION_DAYS = 14; // the replay retention (01 s8.4, 04 s10.6)
export const ENDED_KILL_AFTER_S = 900; // a finished match's process may still be uploading its replay
export const SPOOL_WINDOW_S = 600; // 04 s9.4: a cut-off process retries this long, then spools its result
const MIN_SECRET_CHARS = 32;

export interface HostConfig {
  name: string;
  region: string;
  domain: string;
  ip: string;
  relayUrl: string;
  maxActive: number;
  agentSecret: string;
}

export interface Config {
  bind: string;
  port: number;
  dbPath: string;
  nakamaSecret: string;
  adminToken: string;
  nakamaUrl: string;
  nakamaHttpKey: string;
  joinKeys: JoinKeys;
  hosts: Map<string, HostConfig>;
  matchSchemaPath: string | URL;
  crashDir?: string; // NET-41 crash reports; default "crash" beside the database
  allowTinyTest: boolean;
  retentionDays: number; // finished matches, results and report keys
  endedKillAfterS: number; // a process still listed this long after its result is killed
  certDomains?: string[]; // NET-35: public names whose certificate expiry is exported
  opsDir?: string; // NET-35: where the upload and restore-drill stamps are; default beside the database
}

type Env = Record<string, string | undefined>;

function need(env: Env, name: string): string {
  const v = env[name] ?? "";
  if (v === "") throw new Error(`${name} is not set`);
  return v;
}

function secret(env: Env, name: string): string {
  const v = need(env, name);
  if (v.length < MIN_SECRET_CHARS) throw new Error(`${name} is shorter than ${MIN_SECRET_CHARS} characters`);
  return v;
}

function hostOf(env: Env, h: any, i: number): HostConfig {
  const text = ["name", "region", "domain", "ip", "relay_url"];
  if (typeof h !== "object" || h === null || text.some((k) => typeof h[k] !== "string" || h[k] === "")) {
    throw new Error(`FM_HOSTS[${i}] needs the strings ${text.join(", ")}`);
  }
  if (!/^[a-z0-9-]{1,32}$/.test(h.name)) throw new Error(`FM_HOSTS[${i}].name must match [a-z0-9-]{1,32}`);
  const maxActive = h.max_active ?? MAX_ACTIVE;
  if (!Number.isInteger(maxActive) || maxActive < 1 || maxActive > MAX_ACTIVE) {
    throw new Error(`FM_HOSTS[${i}].max_active must be 1-${MAX_ACTIVE}`);
  }
  return {
    name: h.name, region: h.region, domain: h.domain, ip: h.ip, relayUrl: h.relay_url.replace(/\/$/, ""), maxActive,
    agentSecret: secret(env, `FM_AGENT_SECRET_${h.name.toUpperCase().replaceAll("-", "_")}`),
  };
}

export function loadConfig(env: Env): Config {
  let list: unknown;
  try {
    list = JSON.parse(need(env, "FM_HOSTS"));
  } catch (e) {
    throw new Error(e instanceof SyntaxError ? "FM_HOSTS is not JSON" : (e as Error).message);
  }
  if (!Array.isArray(list) || list.length === 0) throw new Error("FM_HOSTS must be a non-empty JSON array");
  const hosts = new Map(list.map((h, i) => hostOf(env, h, i)).map((h) => [h.name, h]));
  if (hosts.size !== list.length) throw new Error("FM_HOSTS repeats a name");
  const port = Number(env.FM_PORT ?? "8080");
  if (!Number.isInteger(port) || port < 0 || port > 65535) throw new Error("FM_PORT is not a port");
  const retentionDays = Number(env.FM_RETENTION_DAYS || RETENTION_DAYS);
  if (!Number.isInteger(retentionDays) || retentionDays < 1) throw new Error("FM_RETENTION_DAYS is not a number of days");
  const endedKillAfterS = Number(env.FM_ENDED_KILL_AFTER_S || ENDED_KILL_AFTER_S);
  if (!Number.isInteger(endedKillAfterS) || endedKillAfterS <= SPOOL_WINDOW_S) {
    throw new Error(`FM_ENDED_KILL_AFTER_S must be a number of seconds above ${SPOOL_WINDOW_S}`);
  }
  const certDomains = (env.FM_CERT_DOMAINS ?? "").split(",").map((d) => d.trim()).filter((d) => d !== "");
  if (certDomains.some((d) => !/^[a-z0-9.-]{1,253}$/i.test(d) || !/[a-z]/i.test(d))) {
    throw new Error("FM_CERT_DOMAINS must be a comma separated list of host names");
  }
  return {
    certDomains,
    opsDir: env.FM_OPS_DIR || undefined,
    bind: env.FM_BIND || "127.0.0.1",
    port,
    dbPath: need(env, "FM_DB_PATH"),
    nakamaSecret: secret(env, "FM_NAKAMA_SECRET"),
    adminToken: secret(env, "FM_ADMIN_TOKEN"),
    nakamaUrl: need(env, "FM_NAKAMA_URL").replace(/\/$/, ""),
    nakamaHttpKey: need(env, "FM_NAKAMA_HTTP_KEY"),
    joinKeys: loadJoinKeys(env),
    hosts,
    crashDir: env.FM_CRASH_DIR || undefined,
    matchSchemaPath: env.FM_MATCH_SCHEMA || new URL("../../../tools/schemas/match_config.schema.json", import.meta.url),
    allowTinyTest: false,
    retentionDays,
    endedKillAfterS,
  };
}
