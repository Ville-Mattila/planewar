// Reads what Grafana would: the scrape text, the dashboard's queries, the alert rules and the 04 s14 table (NET-35).
// The evaluator knows only the expression forms the rules use and fails on any other.
import { readFileSync } from "node:fs";

const file = (path: string): string => readFileSync(new URL(path, import.meta.url), "utf8");
export const DASHBOARD = JSON.parse(file("../../observability/dashboard.json"));
export const ALERTS = JSON.parse(file("../../observability/alerts.json"));
export const DOC = file("../../../docs/04-networking-and-backend.md");

/** Nakama's own endpoint (server/metrics.go, default prefix): nothing here can produce or check these. */
export const EXTERNAL = new Set(["nakama_sessions", "nakama_matchmaker_tickets", "nakama_matchmaker_active_tickets",
  "nakama_latency_sum", "nakama_latency_count"]);

export interface Series {
  name: string;
  labels: Record<string, string>;
  value: number;
}

export function parseScrape(text: string): Series[] {
  return text.split("\n").filter((l) => l !== "" && !l.startsWith("#")).map((l) => {
    const m = /^([a-z_0-9]+)(?:\{(.*)\})? (\S+)$/.exec(l);
    if (!m || !Number.isFinite(Number(m[3]))) throw new Error(`not a sample line: ${l}`);
    const labels = Object.fromEntries([...(m[2] ?? "").matchAll(/([a-z_]+)="([^"]*)"/g)].map((p) => [p[1], p[2]]));
    return { name: m[1], labels, value: Number(m[3]) };
  });
}

const SELECTOR = /\b((?:pw|fm|fa|nakama)_[a-z0-9_]+)(\{[^}]*\})?/g;
const MATCHER = /([a-z_]+)(=~|!~|!=|=)"([^"]*)"/g;

export const metricsOf = (expr: string): string[] => [...expr.matchAll(SELECTOR)].map((m) => m[1]);

export function targets(dashboard: any): { panel: string; expr: string; legend: string }[] {
  return dashboard.panels.flatMap((p: any) =>
    (p.targets ?? []).map((t: any) => ({ panel: p.title, expr: t.expr, legend: t.legendFormat ?? "" })));
}

/** Every way `expr` (and its legend) asks the scrape for something it does not have. */
export function queryProblems(expr: string, legend: string, series: Series[]): string[] {
  const problems: string[] = [];
  const found = [...expr.matchAll(SELECTOR)];
  if (found.length === 0) problems.push(`no metric in ${expr}`);
  const labels = new Set<string>(["instance", "job"]);
  let checked = false;
  for (const [, name, selector] of found) {
    if (EXTERNAL.has(name)) continue;
    checked = true;
    const own = series.filter((s) => s.name === name);
    if (own.length === 0) {
      problems.push(`unknown metric ${name}`);
      continue;
    }
    own.forEach((s) => Object.keys(s.labels).forEach((k) => labels.add(k)));
    for (const [, key, op, value] of (selector ?? "").matchAll(MATCHER)) {
      if (!own.some((s) => key in s.labels)) problems.push(`${name} has no label ${key}`);
      else if (op === "=" && !own.some((s) => s.labels[key] === value)) problems.push(`${name} has no ${key}="${value}"`);
    }
  }
  if (!checked) return problems;
  const by = [...expr.matchAll(/\bby\s*\(([^)]*)\)/g)].flatMap((m) => m[1].split(",").map((s) => s.trim()));
  const shown = [...legend.matchAll(/\{\{([a-z_]+)\}\}/g)].map((m) => m[1]);
  for (const k of [...by, ...shown]) if (!labels.has(k)) problems.push(`no label ${k} for ${expr}`);
  return problems;
}

export interface Rule {
  uid: string;
  expr: string;
  op: "gt" | "lt";
  threshold: number;
  forS: number;
  noData: string;
  paused: boolean;
}

export function seconds(duration: string): number {
  const m = /^(\d+)(s|m|h)$/.exec(duration);
  if (!m) throw new Error(`not a duration: ${duration}`);
  return Number(m[1]) * { s: 1, m: 60, h: 3600 }[m[2] as "s" | "m" | "h"];
}

export function rules(alerts: any): Rule[] {
  return alerts.groups.flatMap((g: any) => g.rules.map((r: any) => {
    const [query, condition] = r.data;
    const c = condition.model.conditions[0].evaluator;
    const forS = seconds(r.for);
    if (r.condition !== condition.refId || condition.model.expression !== query.refId || !["gt", "lt"].includes(c.type)) {
      throw new Error(`rule ${r.uid} is not a threshold on its query`);
    }
    if (forS % seconds(g.interval) !== 0) throw new Error(`rule ${r.uid}: "for" is not a multiple of the interval`);
    return { uid: r.uid, expr: query.model.expr, op: c.type, threshold: c.params[0], forS, noData: r.noDataState,
      paused: r.isPaused === true };
  }));
}

const FORMS = /^(time\(\) - )?([a-z_0-9]+(?:\{[^}]*\})?)( - time\(\))?$/;

/** The values `expr` has at unix time `now`: `metric{..}`, `time() - metric{..}` or `metric{..} - time()`. */
export function evaluate(expr: string, series: Series[], now: number): Map<string, number> {
  const m = FORMS.exec(expr);
  if (!m || (m[1] && m[3])) throw new Error(`the evaluator does not know: ${expr}`);
  const [, name, selector] = /^([a-z_0-9]+)(\{[^}]*\})?$/.exec(m[2])!;
  const wanted = [...(selector ?? "").matchAll(MATCHER)];
  if (wanted.some((w) => w[2] !== "=")) throw new Error(`the evaluator only knows label="value": ${expr}`);
  const hit = series.filter((s) => s.name === name && wanted.every((w) => s.labels[w[1]] === w[3]));
  return new Map(hit.map((s) => [JSON.stringify(s.labels), m[1] ? now - s.value : m[3] ? s.value - now : s.value]));
}

/** True when some series has met the condition at every evaluation for the rule's "for", up to the last one. A paused
 * rule never fires; a rule with noDataState Alerting also counts an empty result as met. */
export function fires(rule: Rule, history: { t: number; series: Series[] }[]): boolean {
  if (rule.paused) return false;
  const since = new Map<string, number>();
  for (const { t, series } of history) {
    const values = evaluate(rule.expr, series, t);
    const met = new Set([...values].filter(([, v]) => rule.op === "gt" ? v > rule.threshold : v < rule.threshold)
      .map(([k]) => k));
    if (values.size === 0 && rule.noData === "Alerting") met.add("no data");
    for (const k of since.keys()) if (!met.has(k)) since.delete(k);
    for (const k of met) if (!since.has(k)) since.set(k, t);
  }
  const last = history.at(-1)!.t;
  return [...since.values()].some((t) => last - t >= rule.forS);
}

/** The names 04 s14 lists for match and fleet metrics, with the labels and label values it gives. */
export function docMetrics(doc: string): { name: string; labels: Record<string, string[]> }[] {
  const rows = section(doc).filter((l) => /^\| (Match|Fleet) metrics /.test(l)).join(" ");
  return [...rows.matchAll(/`((?:pw|fm)_[a-z_]+)(?:\{([^}`]*)\})?`/g)].map((m) => ({
    name: m[1],
    labels: Object.fromEntries((m[2] ?? "").split(",").map((s) => s.trim()).filter((s) => s !== "").map((s) => {
      const [key, values] = s.split("=");
      return [key, values ? values.split("|") : []];
    })),
  }));
}

export const section = (doc: string): string[] => doc.split("\n## 14. Observability")[1].split("\n## ")[0].split("\n");

/** The cell after the second bar of the 04 s14 row that starts with `signal`. */
export function docRow(doc: string, signal: string): string {
  const row = section(doc).find((l) => l.startsWith(`| ${signal}`));
  if (!row) throw new Error(`04 s14 has no row ${signal}`);
  const cells = row.replace(/\s*\|\s*$/, "").split("|");
  return cells.at(-1)!.trim();
}
