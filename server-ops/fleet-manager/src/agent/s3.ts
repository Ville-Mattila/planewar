// PUT to S3-compatible object storage with AWS Signature Version 4, on node:crypto and fetch (NET-29; no SDK,
// R2: no dependencies). Path-style URLs: `<endpoint>/<bucket>/<key>`.
import { createHash, createHmac } from "node:crypto";
import type { S3Config } from "./config.ts";

const sha256 = (data: string | Buffer): string => createHash("sha256").update(data).digest("hex");
const hmac = (key: string | Buffer, data: string): Buffer => createHmac("sha256", key).update(data).digest();
const encodeSegment = (s: string): string =>
  encodeURIComponent(s).replace(/[!'()*]/g, (c) => `%${c.charCodeAt(0).toString(16).toUpperCase()}`);

/** The Authorization header value. `headers` are all signed; `x-amz-date` and `host` must be among them. */
export function authorization(method: string, path: string, headers: Record<string, string>, payloadHash: string,
  cfg: Pick<S3Config, "region" | "accessKey" | "secretKey">): string {
  const sorted = Object.entries(headers).map(([k, v]) => [k.toLowerCase(), v.trim()] as const)
    .sort((a, b) => (a[0] < b[0] ? -1 : 1));
  const signed = sorted.map(([k]) => k).join(";");
  const canonical = [method, path, "", ...sorted.map(([k, v]) => `${k}:${v}`), "", signed, payloadHash].join("\n");
  const amzDate = sorted.find(([k]) => k === "x-amz-date")![1];
  const day = amzDate.slice(0, 8);
  const scope = `${day}/${cfg.region}/s3/aws4_request`;
  const toSign = ["AWS4-HMAC-SHA256", amzDate, scope, sha256(canonical)].join("\n");
  const key = hmac(hmac(hmac(hmac(`AWS4${cfg.secretKey}`, day), cfg.region), "s3"), "aws4_request");
  const signature = createHmac("sha256", key).update(toSign).digest("hex");
  return `AWS4-HMAC-SHA256 Credential=${cfg.accessKey}/${scope},SignedHeaders=${signed},Signature=${signature}`;
}

export function objectPath(bucket: string, key: string): string {
  return `/${[bucket, ...key.split("/")].map(encodeSegment).join("/")}`;
}

/** Throws unless the object was stored. The message carries the status only. */
export async function putObject(cfg: S3Config, key: string, body: Buffer, now: Date = new Date()): Promise<void> {
  const url = new URL(cfg.endpoint);
  const path = objectPath(cfg.bucket, key);
  const payloadHash = sha256(body);
  const amzDate = now.toISOString().replace(/[-:]|\.\d{3}/g, "");
  const headers = { "x-amz-content-sha256": payloadHash, "x-amz-date": amzDate };
  const auth = authorization("PUT", path, { host: url.host, ...headers }, payloadHash, cfg);
  const r = await fetch(`${url.origin}${path}`, {
    method: "PUT", body: new Uint8Array(body), headers: { ...headers, authorization: auth }, redirect: "error",
    signal: AbortSignal.timeout(60_000),
  });
  await r.body?.cancel();
  if (!r.ok) throw new Error(`object storage answered ${r.status}`);
}
