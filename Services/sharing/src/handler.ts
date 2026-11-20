import { DynamoDBClient } from '@aws-sdk/client-dynamodb';
import type { APIGatewayProxyEventV2, APIGatewayProxyStructuredResultV2 } from 'aws-lambda';
import { authenticate } from './auth';
import { ApiError, errorResult, inviteUnavailable, normalizeId, parseBody, type Body, type HttpResult } from './http';
import { registerAccount } from './routes/accounts';
import type { SignedRoute } from './routes/context';
import { approveInvite, createInvite, declineInvite, readInvite, redeemInvite, rejectInvite } from './routes/invites';
import { health, privacy } from './routes/public';
import { Store } from './store';

/**
 * The one Lambda behind the HTTP API's `$default` route: routing, request
 * signing, errors and responses (design.md, "Sharing Service API").
 */

interface Route {
  readonly method: string;
  readonly pattern: RegExp;
  /** `json` routes take a JSON object body. `none` routes refuse any body with `badRequest`. */
  readonly body: 'json' | 'none';
  /** For routes with an invite or grant id in the path. */
  readonly idInPath?: boolean;
  readonly run: SignedRoute;
}

const INVITE = /^\/invites\/([^/]+)$/;

const SIGNED_ROUTES: readonly Route[] = [
  { method: 'POST', pattern: /^\/accounts$/, body: 'json', run: registerAccount },
  { method: 'POST', pattern: /^\/invites$/, body: 'json', run: createInvite },
  { method: 'GET', pattern: INVITE, body: 'none', idInPath: true, run: (c, id) => readInvite(c, id!) },
  { method: 'DELETE', pattern: INVITE, body: 'none', idInPath: true, run: (c, id) => declineInvite(c, id!) },
  { method: 'POST', pattern: /^\/invites\/([^/]+)\/redeem$/, body: 'json', idInPath: true, run: (c, id) => redeemInvite(c, id!) },
  { method: 'POST', pattern: /^\/invites\/([^/]+)\/reject$/, body: 'json', idInPath: true, run: (c, id) => rejectInvite(c, id!) },
  { method: 'POST', pattern: /^\/invites\/([^/]+)\/approve$/, body: 'json', idInPath: true, run: (c, id) => approveInvite(c, id!) },
];

/** Public routes: no signature, `GET` or `HEAD` only. */
const PUBLIC_PAGES: Readonly<Record<string, () => HttpResult>> = { '/health': health, '/privacy': privacy };

/** What a `none` route sees as its body. */
const NO_BODY: Body = Object.freeze({});

/** Reads the service's clock, in Unix seconds, for one request. */
export type Clock = (headers: Readonly<Record<string, string | undefined>>) => number;

/** The deployed clock: the system time. It never looks at a request's headers. */
export const systemClock: Clock = () => Math.floor(Date.now() / 1000);

export interface HandlerDependencies {
  readonly store: Store;
  /** Tests pass a clock of their own; the deployed handler uses `systemClock`. */
  readonly now?: Clock;
}

export function createHandler({ store, now = systemClock }: HandlerDependencies) {
  return async (event: APIGatewayProxyEventV2): Promise<APIGatewayProxyStructuredResultV2> => {
    const result = await respond(event, store, now);
    return { statusCode: result.statusCode, headers: result.headers, body: result.body ?? '' };
  };
}

async function respond(event: APIGatewayProxyEventV2, store: Store, now: Clock): Promise<HttpResult> {
  const method = event.requestContext.http.method.toUpperCase();
  const path = event.rawPath;
  const headers = lowerCaseHeaders(event.headers);
  try {
    const page = PUBLIC_PAGES[path];
    if (page !== undefined && (method === 'GET' || method === 'HEAD')) {
      const result = page();
      // HEAD answers as GET does, without the body, so link checkers see the page.
      return method === 'HEAD' ? { ...result, body: undefined } : result;
    }

    const route = SIGNED_ROUTES.find((candidate) => candidate.method === method && candidate.pattern.test(path));
    if (route === undefined) throw new ApiError('notFound');

    const body = rawBody(event);
    const clock = now(headers);
    // The signature covers the path exactly as received, before any id in it is lower-cased.
    const caller = authenticate({ method, path, headers, body, now: clock });

    let id: string | undefined;
    if (route.idInPath === true) {
      id = normalizeId(route.pattern.exec(path)?.[1] ?? '');
      if (id === undefined) throw inviteUnavailable();
    }
    let parsed = NO_BODY;
    if (route.body === 'json') parsed = parseBody(body);
    else if (body.length > 0) throw new ApiError('badRequest');
    return await route.run({ caller, body: parsed, now: clock, store }, id);
  } catch (error) {
    if (error instanceof ApiError) return errorResult(error.code, error.extra);
    // Log the kind of failure only: no request details, bodies or addresses.
    console.error('internal error', error instanceof Error ? error.name : typeof error);
    return errorResult('internal');
  }
}

function rawBody(event: APIGatewayProxyEventV2): Uint8Array {
  if (event.body === undefined) return new Uint8Array();
  return new Uint8Array(Buffer.from(event.body, event.isBase64Encoded ? 'base64' : 'utf8'));
}

function lowerCaseHeaders(headers: APIGatewayProxyEventV2['headers'] | undefined): Record<string, string | undefined> {
  const result: Record<string, string | undefined> = {};
  for (const [name, value] of Object.entries(headers ?? {})) result[name.toLowerCase()] = value;
  return result;
}

let deployed: ReturnType<typeof createHandler> | undefined;

/** The Lambda entry point. The table name is the only environment variable. */
export async function handler(event: APIGatewayProxyEventV2): Promise<APIGatewayProxyStructuredResultV2> {
  const tableName = process.env.TABLE_NAME;
  if (tableName === undefined) throw new Error('TABLE_NAME is not set');
  deployed ??= createHandler({ store: new Store(new DynamoDBClient({}), tableName) });
  return deployed(event);
}
