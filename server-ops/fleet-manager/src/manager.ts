// The FleetManager process (NET-28), started by server.ts.
import { loadConfig, type Config } from "./config.ts";
import { pump } from "./forwarder.ts";
import { createHttpServer } from "./http.ts";
import { sweep } from "./matches.ts";
import { CERT_EVERY_MS, refreshCerts } from "./ops.ts";
import { httpNakama, httpRelay } from "./outbound.ts";
import { reap } from "./reap.ts";
import { createService } from "./service.ts";

const TICK_MS = 1000;

let cfg: Config;
try {
  cfg = loadConfig(process.env);
} catch (e) {
  console.error(`fleet-manager: ${(e as Error).message}`);
  process.exit(2);
}
const svc = createService(cfg, { relay: httpRelay(), nakama: httpNakama(cfg.nakamaUrl, cfg.nakamaHttpKey) });
const server = createHttpServer(svc);
server.listen(cfg.port, cfg.bind, () => svc.log("listening", { bind: cfg.bind, port: cfg.port }));
const timer = setInterval(() => {
  try {
    sweep(svc);
    for (const job of [pump(svc), reap(svc)]) job.catch((e: Error) => svc.log("error", { message: e.message }));
  } catch (e) {
    svc.log("error", { message: (e as Error).message });
  }
}, TICK_MS);
const certs = (): void => void refreshCerts(svc).catch((e: Error) => svc.log("error", { message: e.message }));
certs();
const certTimer = setInterval(certs, CERT_EVERY_MS);

for (const signal of ["SIGINT", "SIGTERM"] as const) {
  process.once(signal, () => {
    clearInterval(timer);
    clearInterval(certTimer);
    server.close(() => process.exit(0));
    server.closeAllConnections();
  });
}
