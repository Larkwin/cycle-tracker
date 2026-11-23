import { spawn, spawnSync } from 'node:child_process';
import { existsSync, writeSync } from 'node:fs';
import { createServer } from 'node:net';
import * as path from 'node:path';
import { fileURLToPath } from 'node:url';
import { DynamoDBClient, ListTablesCommand } from '@aws-sdk/client-dynamodb';
import type { TestProject } from 'vitest/node';

/**
 * Vitest global setup: hands the tests the endpoint of a DynamoDB Local.
 *
 * - With `DYNAMODB_ENDPOINT` set, it uses the instance at that address (for
 *   example `amazon/dynamodb-local` in Docker), starts no Java, and leaves the
 *   instance running afterwards. Each test file makes its own randomly named
 *   table, so tables left by earlier runs don't get in the way.
 * - Without it, it starts DynamoDB Local in memory on a free port with the
 *   Java found through `JAVA_HOME`, then `java` on `PATH`, and stops it after
 *   the run.
 *
 * When neither works, the run stops with one message saying how to fix it.
 */

declare module 'vitest' {
  export interface ProvidedContext {
    dynamoEndpoint: string;
  }
}

const SERVICE_ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..', '..');
const INSTALL_DIR = path.join(SERVICE_ROOT, '.dynamodb-local');
const DOCKER_RUN = 'docker run -p 127.0.0.1:8000:8000 amazon/dynamodb-local';
const DOCKER_ENDPOINT = 'http://127.0.0.1:8000';

/** How long to wait for an instance someone else started, and for one this setup started. */
const EXTERNAL_READY_MS = 10_000;
const LOCAL_READY_MS = 30_000;

export default async function setup(project: TestProject) {
  const external = process.env.DYNAMODB_ENDPOINT?.trim();
  if (external) {
    await useExternal(external);
    project.provide('dynamoEndpoint', external);
    // Someone else's instance: leave it running.
    return () => {};
  }

  const java = findJava();
  if (!java) stop(NO_JAVA);
  const jar = path.join(INSTALL_DIR, 'DynamoDBLocal.jar');
  if (!existsSync(jar)) stop(NO_JAR);

  const port = await freePort();
  const child = spawn(
    java,
    [`-Djava.library.path=${path.join(INSTALL_DIR, 'DynamoDBLocal_lib')}`, '-jar', jar, '-inMemory', '-disableTelemetry', '-port', String(port)],
    { stdio: ['ignore', 'ignore', 'pipe'] },
  );
  let stderr = '';
  child.stderr?.on('data', (chunk: Buffer) => (stderr += chunk.toString()));

  const endpoint = `http://127.0.0.1:${port}`;
  const failure = await waitUntilReady(endpoint, LOCAL_READY_MS, () => child.exitCode !== null);
  if (failure !== undefined) {
    child.kill();
    const what = child.exitCode !== null ? 'exited early' : `did not start within ${LOCAL_READY_MS / 1000} s`;
    stop(`DynamoDB Local (${java}) ${what}.\n${stderr.trim() || failure}`);
  }
  project.provide('dynamoEndpoint', endpoint);

  return async () => {
    child.kill();
    await new Promise((resolve) => (child.exitCode !== null ? resolve(undefined) : child.once('exit', resolve)));
  };
}

async function useExternal(endpoint: string): Promise<void> {
  let url: URL | undefined;
  try {
    url = new URL(endpoint);
  } catch {
    url = undefined;
  }
  if (!url || (url.protocol !== 'http:' && url.protocol !== 'https:')) {
    stop(`DYNAMODB_ENDPOINT=${endpoint} isn't an http:// or https:// address. For DynamoDB Local in Docker, use ${DOCKER_ENDPOINT}.`);
  }
  const failure = await waitUntilReady(endpoint, EXTERNAL_READY_MS, () => false);
  if (failure !== undefined) {
    stop(
      `Nothing answered at DYNAMODB_ENDPOINT=${endpoint} within ${EXTERNAL_READY_MS / 1000} s (${failure}).\n` +
        `Start DynamoDB Local there, for example \`${DOCKER_RUN}\`, or unset DYNAMODB_ENDPOINT to have the tests start their own with Java.`,
    );
  }
}

const NO_JAVA = [
  "The tests need DynamoDB Local, but DYNAMODB_ENDPOINT isn't set and there's no working Java (checked JAVA_HOME, then `java` on PATH).",
  'Fix it one of two ways:',
  `  - Run DynamoDB Local in Docker, \`${DOCKER_RUN}\`, then run the tests with DYNAMODB_ENDPOINT=${DOCKER_ENDPOINT} npm test`,
  '  - Install a JDK and set JAVA_HOME or put `java` on PATH, then run `npm run ddb-local:install` and `npm test`',
  'See Services/sharing/README.md.',
].join('\n');

const NO_JAR = [
  `DynamoDB Local isn't installed in ${path.relative(SERVICE_ROOT, INSTALL_DIR)}/.`,
  'Run `npm run ddb-local:install` in Services/sharing, then `npm test`.',
  `Or run DynamoDB Local in Docker, \`${DOCKER_RUN}\`, and run the tests with DYNAMODB_ENDPOINT=${DOCKER_ENDPOINT} npm test.`,
].join('\n');

/**
 * The first of `JAVA_HOME/bin/java` and `java` on `PATH` whose `-version`
 * succeeds. A path that exists isn't enough: macOS has `/usr/bin/java` even
 * with no JDK installed, and it fails.
 */
function findJava(): string | undefined {
  const candidates = [process.env.JAVA_HOME ? path.join(process.env.JAVA_HOME, 'bin', 'java') : undefined, 'java'];
  return candidates.find((java): java is string => java !== undefined && javaWorks(java));
}

function javaWorks(java: string): boolean {
  const result = spawnSync(java, ['-version'], { stdio: 'ignore', timeout: 15_000 });
  return result.error === undefined && result.status === 0;
}

function freePort(): Promise<number> {
  return new Promise((resolve, reject) => {
    const server = createServer();
    server.once('error', reject);
    server.listen(0, '127.0.0.1', () => {
      const address = server.address();
      server.close(() => (typeof address === 'object' && address ? resolve(address.port) : reject(new Error('no port'))));
    });
  });
}

/**
 * Polls `ListTables` until the endpoint answers. Returns undefined once it
 * does, or the last error's message when `timeoutMs` passes or `gaveUp` says
 * there's no point waiting.
 */
async function waitUntilReady(endpoint: string, timeoutMs: number, gaveUp: () => boolean): Promise<string | undefined> {
  const client = new DynamoDBClient({
    endpoint,
    region: 'us-east-1',
    credentials: LOCAL_CREDENTIALS,
    maxAttempts: 1,
    requestHandler: { connectionTimeout: 1_000, requestTimeout: 2_000 },
  });
  const deadline = Date.now() + timeoutMs;
  let lastError = 'no answer';
  try {
    while (Date.now() < deadline && !gaveUp()) {
      try {
        await client.send(new ListTablesCommand({ Limit: 1 }));
        return undefined;
      } catch (error) {
        lastError = error instanceof Error ? error.message || error.name : String(error);
        await new Promise((resolve) => setTimeout(resolve, 200));
      }
    }
    return lastError;
  } finally {
    client.destroy();
  }
}

/**
 * Stops the run with `message` alone. Vitest 5.1.1 prints an error thrown
 * here with its stack, after "No test files found, exiting with code 1" and
 * the include and exclude globs, which reads as if the tests were missing.
 * `writeSync` because stderr to a pipe is asynchronous on macOS, and
 * `process.exit` would cut the message short.
 */
function stop(message: string): never {
  writeSync(2, `\n${message}\n\n`);
  process.exit(1);
}

/** DynamoDB Local accepts any credentials made of letters and digits. */
export const LOCAL_CREDENTIALS = { accessKeyId: 'local', secretAccessKey: 'local' };
