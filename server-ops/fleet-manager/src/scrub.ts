// The server's copy of godot/src/app/crash/crash_scrub.gd (NET-41), held to the same fixtures
// (godot/test/fixtures/crash_scrub.json). A line with a sensitive word, an @ or an IP address is dropped whole; a path
// loses everything from the home folder up to its project part. Plain scans and fixed-size patterns only: the input is
// hostile and this runs on the event loop that takes heartbeats.

export const MAX_LINES = 400;
export const MAX_LINE_CHARS = 500;
const LINE_GONE = "<line removed>";
const PATH_GONE = "<path>";
const NAME_GONE = "<os>";
const LONG_RUN = 32;
const SENSITIVE = ["user", "name", "token", "secret", "auth", "passw", "mail", "chat", "eyj", "@"];
const HOME_MARKS = ["/users/", "/home/"];
const KEPT_FROM = ["res://", "user://", "/godot/src/", "/godot/scenes/", "/godot/addons/", "/godot/test/",
  "/app_userdata/planewar/"];

const lower = (s: string): string => s.replace(/[A-Z]/g, (c) => c.toLowerCase()); // never changes the length
const isWord = (c: string): boolean => /^\w$/.test(c);

function paths(line: string): string {
  const norm = lower(line).replaceAll("\\", "/");
  let out = "";
  let from = 0;
  for (;;) {
    let at = -1;
    let size = 0;
    for (const mark of HOME_MARKS) {
      const found = norm.indexOf(mark, from);
      if (found >= 0 && (at < 0 || found < at)) [at, size] = [found, mark.length];
    }
    if (at < 0) break;
    const drive = at - 2 >= from && norm[at - 1] === ":" && /[a-z]/.test(norm[at - 2]);
    let kept = -1;
    for (const anchor of KEPT_FROM) {
      const found = norm.indexOf(anchor, at + size - 1);
      if (found >= 0 && (kept < 0 || found < kept)) kept = found;
    }
    out += line.slice(from, drive ? at - 2 : at) + PATH_GONE;
    from = kept < 0 ? line.length : kept;
  }
  return out + line.slice(from);
}

function hasLongRun(line: string): boolean {
  let run = 0;
  let digit = false;
  for (const c of line) {
    if (isWord(c) || c === "+" || c === "=" || c === "-") {
      run += 1;
      digit ||= c >= "0" && c <= "9";
      if (run >= LONG_RUN && digit) return true;
    } else {
      run = 0;
      digit = false;
    }
  }
  return false;
}

function hasIpv4(run: string): boolean {
  return run.split(":").some((part) => {
    let groups = 0;
    return part.split(".").some((g) => (groups = /^\d{1,3}$/.test(g) ? groups + 1 : 0) === 4);
  });
}

function hasAddress(line: string): boolean {
  for (const m of line.matchAll(/[0-9a-fA-F:.]+/g)) {
    const run = m[0];
    if (hasIpv4(run)) return true;
    const end = m.index + run.length;
    if ((m.index > 0 && isWord(line[m.index - 1])) || (end < line.length && isWord(line[end]))) continue;
    if (run.split(":").length > 3 || (run.includes("::") && /[0-9a-f]/i.test(run))) return true;
  }
  return false;
}

function sensitive(line: string): boolean {
  const low = lower(line).replaceAll("user://", "").replaceAll("app_userdata", "").replaceAll("_", "")
    .replaceAll("-", "");
  return SENSITIVE.some((w) => low.includes(w)) || hasLongRun(line) || hasAddress(line);
}

function cleanLine(raw: string, names: string[]): string {
  if (raw.length > MAX_LINE_CHARS) return LINE_GONE;
  let line = raw.replace(/[\x00-\x08\x0a-\x1f\x7f]/g, " ");
  for (const name of names) {
    let at = lower(line).indexOf(lower(name));
    while (at >= 0) {
      line = line.slice(0, at) + NAME_GONE + line.slice(at + name.length);
      at = lower(line).indexOf(lower(name), at + NAME_GONE.length);
    }
  }
  line = paths(line);
  return sensitive(line) ? LINE_GONE : line;
}

/** The last MAX_LINES lines of `text`, each cleaned or dropped. */
export function scrubTail(text: string, names: string[] = []): string {
  return text.split("\n").slice(-MAX_LINES).map((l) => cleanLine(l.replace(/\r$/, ""), names)).join("\n");
}
