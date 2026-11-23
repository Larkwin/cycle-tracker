import { createHash, timingSafeEqual } from 'node:crypto';

/**
 * The fixed error list (design.md, "Sharing Service API", "Errors"). Every
 * error body is `{"error": "<code>"}`.
 */
export type ErrorCode =
  | 'unauthorized'
  | 'clockSkew'
  | 'badRequest'
  | 'notFound'
  | 'inviteUnavailable'
  | 'notOwner'
  | 'staleSeq'
  | 'duplicateId'
  | 'grantGone'
  | 'tooLarge'
  | 'internal';

const STATUS: Record<ErrorCode, number> = {
  unauthorized: 401,
  clockSkew: 401,
  badRequest: 400,
  notFound: 404,
  inviteUnavailable: 404,
  notOwner: 403,
  staleSeq: 409,
  duplicateId: 409,
  grantGone: 410,
  tooLarge: 413,
  internal: 500,
};

/** Thrown by routes and checks; the handler turns it into the error response. */
export class ApiError extends Error {
  constructor(
    readonly code: ErrorCode,
    readonly extra?: Readonly<Record<string, number>>,
  ) {
    super(code);
    this.name = 'ApiError';
  }
}

/**
 * The generic invite error. Unknown, expired, used and dead invites, refused
 * invite events and callers who are not a party all get exactly this, so the
 * service is not an oracle.
 */
export const inviteUnavailable = (): ApiError => new ApiError('inviteUnavailable');

export interface HttpResult {
  statusCode: number;
  headers: Record<string, string>;
  body?: string;
}

const COMMON_HEADERS = { 'cache-control': 'no-store' } as const;

export function errorResult(code: ErrorCode, extra?: Readonly<Record<string, number>>): HttpResult {
  return {
    statusCode: STATUS[code],
    headers: { ...COMMON_HEADERS, 'content-type': 'application/json' },
    body: JSON.stringify({ error: code, ...extra }),
  };
}

export function noContent(): HttpResult {
  return { statusCode: 204, headers: { ...COMMON_HEADERS } };
}

export function json(statusCode: number, value: unknown, headers: Readonly<Record<string, string>> = {}): HttpResult {
  return {
    statusCode,
    headers: { ...COMMON_HEADERS, 'content-type': 'application/json', ...headers },
    body: JSON.stringify(value),
  };
}

/** `304`: the copy still matches the ETag the Viewer sent. No body. */
export function notModified(etag: string): HttpResult {
  return { statusCode: 304, headers: { ...COMMON_HEADERS, etag } };
}

/**
 * A static HTML page. The policy allows nothing to load or run: no scripts, no
 * styles, no images, no requests anywhere.
 */
export function html(statusCode: number, body: string): HttpResult {
  return {
    statusCode,
    headers: {
      ...COMMON_HEADERS,
      'content-type': 'text/html; charset=utf-8',
      'content-security-policy': "default-src 'none'",
      'x-content-type-options': 'nosniff',
    },
    body,
  };
}

export function text(statusCode: number, body: string): HttpResult {
  return { statusCode, headers: { ...COMMON_HEADERS, 'content-type': 'text/plain; charset=utf-8' }, body };
}

// MARK: Binary values

const BASE64URL = /^[A-Za-z0-9_-]*$/;

/**
 * Strict base64url without padding. Returns undefined for padding, stray
 * characters or a non-canonical encoding, so each value has one spelling.
 */
export function decodeBase64url(value: string): Uint8Array | undefined {
  if (!BASE64URL.test(value) || value.length % 4 === 1) return undefined;
  const bytes = Buffer.from(value, 'base64url');
  if (bytes.toString('base64url') !== value) return undefined;
  return new Uint8Array(bytes);
}

export function encodeBase64url(bytes: Uint8Array): string {
  return Buffer.from(bytes).toString('base64url');
}

export function sha256(bytes: Uint8Array): Uint8Array {
  return new Uint8Array(createHash('sha256').update(bytes).digest());
}

/** Compares two byte strings in constant time for equal lengths. */
export function sameBytes(a: Uint8Array | undefined, b: Uint8Array | undefined): boolean {
  if (a === undefined || b === undefined || a.length !== b.length) return false;
  return timingSafeEqual(a, b);
}

// MARK: Ids

const UUID = /^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$/;

/**
 * Ids are UUIDs, lower case on the wire. The service lower-cases any id it
 * receives before using it as a key (design.md, "Bodies, ids and expiry").
 */
export function normalizeId(value: string): string | undefined {
  return UUID.test(value) ? value.toLowerCase() : undefined;
}

// MARK: Body fields

export type Body = Readonly<Record<string, unknown>>;

/** Parses a JSON object body. Anything else is `badRequest`. */
export function parseBody(raw: Uint8Array): Body {
  let value: unknown;
  try {
    value = JSON.parse(new TextDecoder('utf-8', { fatal: true }).decode(raw));
  } catch {
    throw new ApiError('badRequest');
  }
  if (typeof value !== 'object' || value === null || Array.isArray(value)) throw new ApiError('badRequest');
  return value as Body;
}

export interface LengthRule {
  /** Exact length, or a check on the decoded length. */
  readonly exactly?: number;
  readonly check?: (length: number) => boolean;
}

/** A binary field, base64url without padding, with a known length. */
export function readBytes(body: Body, field: string, rule: LengthRule): Uint8Array {
  const value = body[field];
  if (typeof value !== 'string') throw new ApiError('badRequest');
  const bytes = decodeBase64url(value);
  if (bytes === undefined) throw new ApiError('badRequest');
  if (rule.exactly !== undefined && bytes.length !== rule.exactly) throw new ApiError('badRequest');
  if (rule.check !== undefined && !rule.check(bytes.length)) throw new ApiError('badRequest');
  return bytes;
}

export function readId(body: Body, field: string): string {
  const value = body[field];
  const id = typeof value === 'string' ? normalizeId(value) : undefined;
  if (id === undefined) throw new ApiError('badRequest');
  return id;
}

/** A `seq`: a JSON number that is a whole number from 0 to 2^53 − 1. */
export function readSeq(body: Body, field: string): number {
  const value = body[field];
  if (typeof value !== 'number' || !Number.isSafeInteger(value) || value < 0) throw new ApiError('badRequest');
  return value;
}

/**
 * A copy's `blob`, sent with approve and with `PUT /grants/{id}/snapshot`:
 * `badRequest` when malformed or empty, `tooLarge` over the size limit
 * (design.md, "Size limit").
 */
export function readBlob(body: Body): Uint8Array {
  const value = body.blob;
  const blob = typeof value === 'string' ? decodeBase64url(value) : undefined;
  if (blob === undefined || blob.length === 0) throw new ApiError('badRequest');
  if (blob.length > MAX_BLOB_BYTES) throw new ApiError('tooLarge');
  return blob;
}

// MARK: Sizes

/** X25519 and Ed25519 public keys, and every SHA-256 or HMAC-SHA256 value. */
export const KEY_BYTES = 32;
export const MAC_BYTES = 32;
/** `ShareCrypto.wrapGrantKey`: 32-byte encapsulated key, then the 48-byte sealed grant key. */
export const WRAPPED_KEY_BYTES = 80;
/** ChaChaPoly's combined box: a 12-byte nonce in front and a 16-byte tag behind. */
export const SEAL_OVERHEAD_BYTES = 28;
/** The size limit: 96 buckets of 4 KiB plus the seal overhead (design.md, "Size limit"). */
export const MAX_BLOB_BYTES = 96 * 4096 + SEAL_OVERHEAD_BYTES;
/** `ShareCrypto.sealName` pads to 256-byte buckets. Names longer than four buckets are refused. */
export const NAME_BUCKET_BYTES = 256;
const MAX_NAME_BUCKETS = 4;

export const isSealedNameLength = (length: number): boolean => {
  const padded = length - SEAL_OVERHEAD_BYTES;
  return padded >= NAME_BUCKET_BYTES && padded <= NAME_BUCKET_BYTES * MAX_NAME_BUCKETS && padded % NAME_BUCKET_BYTES === 0;
};
