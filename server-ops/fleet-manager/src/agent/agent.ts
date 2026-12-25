// FleetAgent (04 s9.1, s9.2; NET-29): the pool, its relay and the loop that registers with FleetManager.
import type { Server } from "node:http";
import type { AddressInfo } from "node:net";
import type { AgentConfig } from "./config.ts";
import { CrashBundles } from "./crash.ts";
import { createAgentServer } from "./http.ts";
import type { Journal } from "./journal.ts";
import { Link } from "./link.ts";
import { Pool } from "./pool.ts";

export interface Agent {
  pool: Pool;
  bundles: CrashBundles;
  server: Server;
  port: number;
  stop(): Promise<void>;
}

export async function startAgent(cfg: AgentConfig, journal: Journal,
  log: (event: string, fields?: Record<string, unknown>) => void): Promise<Agent> {
  const bundles = new CrashBundles(cfg, journal, log);
  const pool = new Pool(cfg, journal, bundles, log);
  const link = new Link(cfg, pool, log);
  const server = createAgentServer(cfg, pool);
  await new Promise<void>((done, fail) => {
    server.once("error", fail);
    server.listen(cfg.port, cfg.bind, done);
  });
  // The first register carries an empty pool: a restarted agent's old processes are gone, and a draining host must not
  // start warm ones. Without an answer the pool is filled anyway.
  await link.cycle();
  const house = (): void => {
    for (const step of [() => pool.pruneReplays(), () => link.pruneSpool(), () => bundles.prune()]) {
      try {
        step();
      } catch (e) {
        log("prune_failed", { message: (e as Error).message });
      }
    }
  };
  house();
  pool.onChange = () => void link.cycle();
  pool.fill();
  void bundles.flush(); // left over from before a restart
  const timer = setInterval(() => {
    void link.cycle();
    void bundles.flush();
  }, cfg.registerMs);
  const houseTimer = setInterval(house, cfg.houseMs);
  const port = (server.address() as AddressInfo).port;
  log("agent_started", { host: cfg.host, port, pool: pool.size });
  return {
    pool,
    bundles,
    server,
    port,
    async stop() {
      clearInterval(timer);
      clearInterval(houseTimer);
      pool.onChange = () => {};
      server.close();
      server.closeAllConnections();
      await pool.stop();
    },
  };
}
