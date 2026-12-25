// Bounds on the state directory (NET-29): replays, the result spool and crash bundles each have a maximum age, size and
// (bundles) count, applied while the agent runs. A safety net: the match process deletes its own replay after the upload.
// What is protected (a live process, a bundle still being written) is never removed, though it counts towards the size.
import { readdirSync, rmSync, statSync } from "node:fs";
import { join } from "node:path";

export interface Limits {
  maxAgeMs: number;
  maxBytes: number;
  maxCount?: number;
}

export interface Item {
  path: string;
  mtimeMs: number;
  bytes: number;
}

/** A file or a directory; `mtimeMs` is that of the newest file in it. null: it is gone. */
export function measure(path: string): Item | null {
  const s = statSync(path, { throwIfNoEntry: false });
  if (!s) return null;
  if (!s.isDirectory()) return { path, mtimeMs: s.mtimeMs, bytes: s.size };
  const inside = readdirSync(path).map((n) => measure(join(path, n))).filter((i) => i !== null);
  return {
    path,
    mtimeMs: inside.length > 0 ? Math.max(...inside.map((i) => i.mtimeMs)) : s.mtimeMs,
    bytes: inside.reduce((n, i) => n + i.bytes, 0),
  };
}

export function list(dir: string): Item[] {
  if (!statSync(dir, { throwIfNoEntry: false })?.isDirectory()) return [];
  return readdirSync(dir).map((n) => measure(join(dir, n))).filter((i) => i !== null);
}

/** Removes what is too old, then the first of `items` (the caller orders them) until size and count fit. */
export function prune(items: Item[], limits: Limits, keep: (path: string) => boolean,
  removed: (path: string) => void, now: number = Date.now()): void {
  let bytes = items.reduce((n, i) => n + i.bytes, 0);
  let count = items.length;
  for (const item of items) {
    const old = now - item.mtimeMs > limits.maxAgeMs;
    if (!old && bytes <= limits.maxBytes && count <= (limits.maxCount ?? Infinity)) continue;
    if (keep(item.path)) continue;
    rmSync(item.path, { recursive: true, force: true });
    bytes -= item.bytes;
    count--;
    removed(item.path);
  }
}

export const oldestFirst = (items: Item[]): Item[] => items.sort((a, b) => a.mtimeMs - b.mtimeMs);
