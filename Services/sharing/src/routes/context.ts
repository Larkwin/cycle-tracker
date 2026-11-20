import type { Caller } from '../auth';
import type { Body, HttpResult } from '../http';
import type { Store } from '../store';

/** What a signed route gets: the caller from the signature, the parsed body and the service's clock. */
export interface RouteContext {
  readonly caller: Caller;
  readonly body: Body;
  /** Unix seconds. Every route reads time only from here. */
  readonly now: number;
  readonly store: Store;
}

export type SignedRoute = (context: RouteContext, id: string | undefined) => Promise<HttpResult>;
