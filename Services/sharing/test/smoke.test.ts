import { spawn } from 'node:child_process';
import { createRequire } from 'node:module';
import { fileURLToPath } from 'node:url';
import { ScanCommand } from '@aws-sdk/client-dynamodb';
import { describe, expect, it } from 'vitest';
import { systemClock } from '../src/handler';
import { newService } from './support/harness';
import { serveLocally } from './support/local-http';

// scripts/smoke.ts, run as `npm run smoke` runs it, against the real handler
// with the deployed clock and DynamoDB Local, over HTTP on 127.0.0.1. The
// deployed stack adds API Gateway and IAM, which only a run against it checks.

const SERVICE_ROOT = fileURLToPath(new URL('..', import.meta.url));
const TSX_CLI = createRequire(import.meta.url).resolve('tsx/cli');

function runSmoke(url: string): Promise<{ code: number | null; stdout: string; stderr: string }> {
  return new Promise((resolve, reject) => {
    const child = spawn(process.execPath, [TSX_CLI, 'scripts/smoke.ts', url], { cwd: SERVICE_ROOT, stdio: ['ignore', 'pipe', 'pipe'] });
    let stdout = '';
    let stderr = '';
    child.stdout.on('data', (chunk: Buffer) => (stdout += chunk.toString()));
    child.stderr.on('data', (chunk: Buffer) => (stderr += chunk.toString()));
    child.once('error', reject);
    child.once('close', (code) => resolve({ code, stdout, stderr }));
  });
}

describe('scripts/smoke.ts', () => {
  it('passes every check against the real handler and DynamoDB Local, and leaves the table empty', { timeout: 90_000 }, async () => {
    const { call, client, tableName } = await newService(systemClock);
    const server = await serveLocally(call);
    const run = await runSmoke(server.url).finally(() => server.close());

    const lines = run.stdout.trimEnd().split('\n');
    expect({ code: run.code, stderr: run.stderr }, run.stdout).toEqual({ code: 0, stderr: '' });
    expect(lines.filter((line) => !line.startsWith('PASS  ')), run.stdout).toEqual(['all checks passed']);
    expect(lines.at(-1)).toBe('all checks passed');
    // The checks before the cleanup, then one cleanup line for each of the three keys.
    expect(lines.filter((line) => line.startsWith('PASS  cleanup: DELETE /account as '))).toHaveLength(3);

    const left = await client.send(new ScanCommand({ TableName: tableName, ConsistentRead: true }));
    expect(left.Items ?? []).toEqual([]);
  });
});
