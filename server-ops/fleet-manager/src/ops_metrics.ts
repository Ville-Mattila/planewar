// Host facts both services export for the 04 s14 alerts (NET-35): how full a disk is, when a job last succeeded (the
// mtime of a stamp file it touches), and when a public certificate expires.
import { statSync, statfsSync } from "node:fs";
import { connect, type PeerCertificate } from "node:tls";

export const LOG_UPLOAD_STAMP = "log-upload.stamp"; // touched by the daily journald upload (NET-44)
export const RESTORE_DRILL_STAMP = "restore-drill.stamp"; // touched by a successful restore drill (NET-44)

export type DiskUse = (path: string) => number;
export type CertExpiry = (domain: string) => Promise<number | null>;

/** As `df` counts it (the root reserve is not available), 0-100; NaN when the path cannot be read. */
export const diskUsedPct: DiskUse = (path) => {
  try {
    const s = statfsSync(path);
    const used = s.blocks - s.bfree;
    return (100 * used) / (used + s.bavail);
  } catch {
    return NaN;
  }
};

/** Unix seconds; 0 when the job never succeeded, so that its alert fires. */
export function stampSeconds(path: string): number {
  return Math.floor((statSync(path, { throwIfNoEntry: false })?.mtimeMs ?? 0) / 1000);
}

/** The certificate's notAfter in unix seconds, or null when none could be read. An expired or untrusted certificate is
 * read too: its date is what is asked for, and nothing is sent over the connection. */
export function certExpiry(domain: string, port = 443, timeoutMs = 10_000): Promise<number | null> {
  return new Promise((done) => {
    const socket = connect({ host: domain, port, servername: domain, rejectUnauthorized: false, timeout: timeoutMs });
    const finish = (v: number | null): void => {
      socket.destroy();
      done(v);
    };
    socket.once("secureConnect", () => {
      const cert = socket.getPeerCertificate() as PeerCertificate;
      const ms = Date.parse(cert?.valid_to ?? "");
      finish(Number.isFinite(ms) ? Math.floor(ms / 1000) : null);
    });
    socket.once("timeout", () => finish(null));
    socket.once("error", () => finish(null));
  });
}
