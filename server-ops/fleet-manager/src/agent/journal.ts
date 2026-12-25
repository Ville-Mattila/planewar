// Where a match process's output goes and how its last lines are read back (NET-29). Production: `systemd-cat` gives
// every process its own syslog identifier (it execs the process, so the pid, signals and exit code are the process's)
// and `journalctl` reads by that identifier. The agent's user needs the group systemd-journal.
import { execFile } from "node:child_process";

export interface Journal {
  /** The command line that runs `argv` with its output filed under `tag`; `outFd` replaces inherited stdout/stderr. */
  wrap(tag: string, argv: string[]): { argv: string[]; outFd?: number };
  tail(tag: string, lines: number): Promise<string>;
}

export function systemdJournal(cat: string[] = ["systemd-cat"], ctl: string[] = ["journalctl"]): Journal {
  return {
    wrap: (tag, argv) => ({ argv: [...cat, `--identifier=${tag}`, "--", ...argv] }),
    tail: (tag, lines) => new Promise((resolve, reject) => {
      const args = [...ctl.slice(1), `--identifier=${tag}`, `--lines=${lines}`, "--no-pager", "--output=short-iso"];
      execFile(ctl[0], args, { maxBuffer: 32 * 1024 * 1024, timeout: 30_000 },
        (e, out) => e ? reject(new Error(`journalctl failed (${e.code ?? "signal"})`)) : resolve(out));
    }),
  };
}
