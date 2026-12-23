// The two things FleetManager calls (NET-28): the FleetAgent's allocation relay (04 s9.3; the agent is NET-29) and
// Nakama's server-to-server RPC (04 s10.5). Neither logs a URL or a secret. Tests replace both.
import type { HostConfig } from "./config.ts";

export const ACK_TIMEOUT_MS = 3000; // 04 s9.2
const RPC_TIMEOUT_MS = 5000;

/** ack: the process took the allocation; refused: it rejected the config; failed: no answer (kill it). */
export type Ack = "ack" | "refused" | "failed";

export interface HostRelay {
  allocate(host: HostConfig, slot: number, body: unknown): Promise<Ack>;
  kill(host: HostConfig, slot: number, processTokenHash: string): Promise<void>;
}

export interface Nakama {
  rpc(id: string, payload: string): Promise<boolean>;
}

function post(url: string, body: string, headers: Record<string, string>, timeoutMs: number): Promise<Response> {
  return fetch(url, {
    method: "POST", body, headers: { "content-type": "application/json", ...headers }, redirect: "error",
    signal: AbortSignal.timeout(timeoutMs),
  });
}

function relayPost(host: HostConfig, path: string, body: unknown): Promise<Response> {
  const auth = { authorization: `Bearer ${host.agentSecret}` };
  return post(`${host.relayUrl}${path}`, JSON.stringify(body), auth, ACK_TIMEOUT_MS);
}

export function httpRelay(): HostRelay {
  return {
    async allocate(host, slot, body) {
      try {
        const r = await relayPost(host, `/slots/${slot}/allocate`, body);
        await r.body?.cancel();
        if (r.ok) return "ack";
        return r.status === 400 || r.status === 422 ? "refused" : "failed";
      } catch {
        return "failed";
      }
    },
    // The hash keeps a late kill from hitting the replacement process of the same slot.
    async kill(host, slot, processTokenHash) {
      try {
        const r = await relayPost(host, `/slots/${slot}/kill`, { process_token_hash: processTokenHash });
        await r.body?.cancel();
      } catch {
        // The heartbeat sweep and the agent's own supervision cover an unreachable agent.
      }
    },
  };
}

export function httpNakama(baseUrl: string, httpKey: string): Nakama {
  return {
    async rpc(id, payload) {
      try {
        const url = `${baseUrl}/v2/rpc/${id}?unwrap&http_key=${encodeURIComponent(httpKey)}`;
        const r = await post(url, payload, {}, RPC_TIMEOUT_MS);
        await r.body?.cancel();
        return r.ok;
      } catch {
        return false;
      }
    },
  };
}
