// `--role agent` (NET-29): the systemd service on a game host. Configuration is the environment; a bad one exits 2.
import { startAgent } from "./agent.ts";
import { loadAgentConfig, type AgentConfig } from "./config.ts";
import { systemdJournal } from "./journal.ts";

const log = (event: string, fields?: Record<string, unknown>): void =>
  console.log(JSON.stringify({ t: Date.now(), event, ...fields }));

export async function main(): Promise<void> {
  let cfg: AgentConfig;
  try {
    cfg = loadAgentConfig(process.env);
  } catch (e) {
    console.error(`fleet-agent: ${(e as Error).message}`);
    process.exit(2);
  }
  const agent = await startAgent(cfg, systemdJournal(), log);
  for (const signal of ["SIGINT", "SIGTERM"] as const) {
    process.once(signal, () => void agent.stop().then(() => process.exit(0)));
  }
}
