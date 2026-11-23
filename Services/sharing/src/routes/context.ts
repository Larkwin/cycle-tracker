import type { Caller } from '../auth';
import type { Body, HttpResult } from '../http';
import type { Store } from '../store';

/** What a signed route gets: the caller from the signature, the parsed body, the request's headers and the service's clock. */
export interface RouteContext {
  readonly caller: Caller;
  readonly body: Body;
  /** Header names in lower case. Only `GET /grants/{id}/snapshot` reads one, `If-None-Match`. */
  readonly headers: Readonly<Record<string, string | undefined>>;
  /** Unix seconds. Every route reads time only from here. */
  readonly now: number;
  readonly store: Store;
}

export type SignedRoute = (context: RouteContext, id: string | undefined) => Promise<HttpResult>;
