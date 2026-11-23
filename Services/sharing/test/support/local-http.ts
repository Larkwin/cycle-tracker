import { createServer, type IncomingMessage, type OutgoingHttpHeaders, type ServerResponse } from 'node:http';
import type { AddressInfo } from 'node:net';
import type { APIGatewayProxyEventV2 } from 'aws-lambda';
import type { Call } from './harness';

/**
 * Serves a handler over plain HTTP on 127.0.0.1, so `scripts/smoke.ts` can run
 * against the real handler and DynamoDB Local. Each request becomes the HTTP
 * API's payload 2.0 event, as API Gateway builds it: the raw path, the query
 * string apart, lower-case header names, and the body as received, here
 * always base64. Only the tests use it; the deployed stack never does.
 */
export async function serveLocally(call: Call): Promise<{ readonly url: string; close(): Promise<void> }> {
  const server = createServer((request, response) => void respond(call, request, response));
  await new Promise<void>((resolve) => server.listen(0, '127.0.0.1', resolve));
  const { port } = server.address() as AddressInfo;
  return {
    url: `http://127.0.0.1:${port}`,
    close: () => new Promise<void>((resolve, reject) => server.close((error) => (error ? reject(error) : resolve()))),
  };
}

async function respond(call: Call, request: IncomingMessage, response: ServerResponse): Promise<void> {
  try {
    const chunks: Buffer[] = [];
    for await (const chunk of request) chunks.push(chunk as Buffer);
    const body = Buffer.concat(chunks);
    const target = request.url ?? '/';
    const query = target.indexOf('?');
    const rawPath = query === -1 ? target : target.slice(0, query);
    const method = request.method ?? 'GET';
    const headers: Record<string, string> = {};
    for (const [name, value] of Object.entries(request.headers)) {
      if (value !== undefined) headers[name] = Array.isArray(value) ? value.join(',') : value;
    }
    const event = {
      version: '2.0',
      routeKey: '$default',
      rawPath,
      rawQueryString: query === -1 ? '' : target.slice(query + 1),
      headers,
      requestContext: {
        http: { method, path: rawPath, protocol: `HTTP/${request.httpVersion}`, sourceIp: request.socket.remoteAddress ?? '', userAgent: headers['user-agent'] ?? '' },
      },
      body: body.length === 0 ? undefined : body.toString('base64'),
      isBase64Encoded: body.length > 0,
    } as unknown as APIGatewayProxyEventV2;

    const result = await call(event);
    const outgoing: OutgoingHttpHeaders = {};
    for (const [name, value] of Object.entries(result.headers ?? {})) outgoing[name] = String(value);
    response.writeHead(result.statusCode ?? 500, outgoing);
    response.end(method === 'HEAD' ? undefined : result.body);
  } catch {
    // API Gateway answers a failed invocation with 500 and no detail.
    response.writeHead(500, { 'content-type': 'application/json' });
    response.end('{"message":"Internal Server Error"}');
  }
}
