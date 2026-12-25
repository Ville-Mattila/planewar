// FleetManager's share of the 04 s14 alert inputs (NET-35): each host up or not, the control host's disk, when its log
// upload and the restore drill last succeeded, and when the public certificates expire.
import { dirname, join } from "node:path";
import { hostLoads } from "./allocator.ts";
import {
  LOG_UPLOAD_STAMP, RESTORE_DRILL_STAMP, certExpiry, diskUsedPct, stampSeconds, type CertExpiry, type DiskUse,
} from "./ops_metrics.ts";
import type { Service } from "./service.ts";

export const CERT_EVERY_MS = 3_600_000;

const certs = new WeakMap<Service, Map<string, number>>(); // domain -> notAfter, unix seconds

/** Reads every `FM_CERT_DOMAINS` certificate. A domain that cannot be read keeps its last date, or 0 before there was
 * one, so that a certificate nobody can see raises the alert. */
export async function refreshCerts(svc: Service, probe: CertExpiry = certExpiry): Promise<void> {
  const known = certs.get(svc) ?? new Map<string, number>();
  certs.set(svc, known);
  await Promise.all((svc.cfg.certDomains ?? []).map(async (domain) => {
    const at = await probe(domain);
    if (at !== null) known.set(domain, at);
    else {
      known.set(domain, known.get(domain) ?? 0);
      svc.log("cert_unread", { domain });
    }
  }));
}

export function opsMetrics(svc: Service, disk: DiskUse = diskUsedPct): string[] {
  const dir = svc.cfg.opsDir || dirname(svc.cfg.dbPath);
  const up = new Set(hostLoads(svc).filter((l) => l.up).map((l) => l.host.name));
  const used = disk(dir);
  return [
    ...[...svc.cfg.hosts.keys()].map((name) => `fm_host_up{host="${name}"} ${up.has(name) ? 1 : 0}`),
    ...(Number.isFinite(used) ? [`fm_disk_used_pct ${used}`] : []),
    `fm_log_upload_last_success_timestamp_seconds ${stampSeconds(join(dir, LOG_UPLOAD_STAMP))}`,
    `fm_restore_drill_last_success_timestamp_seconds ${stampSeconds(join(dir, RESTORE_DRILL_STAMP))}`,
    ...[...certs.get(svc) ?? []].map(([domain, at]) => `fm_cert_expiry_timestamp_seconds{domain="${domain}"} ${at}`),
  ];
}
