// The JSON Schema subset the service validates with (NET-28): match_config.schema.json and the request bodies of
// requests.ts. An unknown keyword throws, so a rule added to a schema is never silently skipped. No dependencies.

export type Schema = Record<string, any>;

const IGNORED = new Set(["$schema", "$id", "$comment", "title"]);
const KNOWN = new Set([
  "type", "properties", "required", "additionalProperties", "items", "minItems", "maxItems", "uniqueItems", "enum",
  "const", "pattern", "maxLength", "minimum", "maximum", "anyOf",
]);

function typeOk(v: unknown, t: string): boolean {
  switch (t) {
    case "object": return typeof v === "object" && v !== null && !Array.isArray(v);
    case "array": return Array.isArray(v);
    case "string": return typeof v === "string";
    case "boolean": return typeof v === "boolean";
    case "null": return v === null;
    case "number": return typeof v === "number" && Number.isFinite(v);
    case "integer": return Number.isInteger(v);
    default: throw new Error(`schema: unknown type ${t}`);
  }
}

function checkObject(v: Record<string, unknown>, s: Schema, at: string, out: string[]): void {
  const props: Schema = s.properties ?? {};
  for (const k of s.required ?? []) if (!Object.hasOwn(v, k)) out.push(`${at}: missing ${k}`);
  for (const k of Object.keys(v)) {
    if (Object.hasOwn(props, k)) walk(v[k], props[k], `${at}.${k}`, out);
    else if (s.additionalProperties === false) out.push(`${at}: unknown key`);
  }
}

function checkArray(v: unknown[], s: Schema, at: string, out: string[]): void {
  if (s.minItems !== undefined && v.length < s.minItems) out.push(`${at}: too few items`);
  if (s.maxItems !== undefined && v.length > s.maxItems) {
    out.push(`${at}: too many items`);
    return;
  }
  if (s.uniqueItems && new Set(v.map((x) => JSON.stringify(x))).size !== v.length) out.push(`${at}: repeated item`);
  if (s.items) v.forEach((x, i) => walk(x, s.items, `${at}[${i}]`, out));
}

// Messages name the path only, never a value: they are returned to the caller and logged.
function walk(v: unknown, s: Schema, at: string, out: string[]): void {
  for (const k of Object.keys(s)) if (!KNOWN.has(k) && !IGNORED.has(k)) throw new Error(`schema: unknown keyword ${k}`);
  if (s.type !== undefined && !(Array.isArray(s.type) ? s.type : [s.type]).some((t: string) => typeOk(v, t))) {
    out.push(`${at}: wrong type`);
    return;
  }
  if (s.const !== undefined && v !== s.const) out.push(`${at}: wrong value`);
  if (s.enum !== undefined && !s.enum.includes(v)) out.push(`${at}: not an allowed value`);
  if (typeof v === "string") {
    if (s.pattern !== undefined && !new RegExp(s.pattern).test(v)) out.push(`${at}: bad format`);
    if (s.maxLength !== undefined && [...v].length > s.maxLength) out.push(`${at}: too long`);
  }
  if (typeof v === "number") {
    if (s.minimum !== undefined && v < s.minimum) out.push(`${at}: below minimum`);
    if (s.maximum !== undefined && v > s.maximum) out.push(`${at}: above maximum`);
  }
  if (Array.isArray(v)) checkArray(v, s, at, out);
  else if (typeOk(v, "object")) checkObject(v as Record<string, unknown>, s, at, out);
  if (s.anyOf && !s.anyOf.some((sub: Schema) => schemaErrors(v, sub).length === 0)) out.push(`${at}: no alternative fits`);
}

export function schemaErrors(value: unknown, schema: Schema): string[] {
  const out: string[] = [];
  walk(value, schema, "body", out);
  return out;
}
