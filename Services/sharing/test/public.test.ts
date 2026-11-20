import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { beforeAll, describe, expect, it } from 'vitest';
import { PRIVACY_PARAGRAPHS } from '../src/routes/public';
import { newService, unsigned, type Call } from './support/harness';

// The public routes (design.md, "Sharing Service API"): no signature needed.

const NOW = 1_795_000_000;

let call: Call;

beforeAll(async () => {
  ({ call } = await newService());
});

/** The paragraphs of `privacySummaryText` in the app's copy catalogue, read from the Swift source. */
function appPrivacySummary(): string[] {
  const source = readFileSync(
    fileURLToPath(new URL('../../../Packages/CycleCore/Sources/CycleCore/CopyCatalogue.swift', import.meta.url)),
    'utf8',
  );
  const match = /privacySummaryText = """\n([\s\S]*?)\n(\s*)"""/.exec(source);
  if (match === null) throw new Error('privacySummaryText not found in CopyCatalogue.swift');
  const indent = match[2]!.length;
  // Swift strips the closing delimiter's indentation from every line of a multi-line string.
  const text = match[1]!
    .split('\n')
    .map((line) => line.slice(indent))
    .join('\n');
  return text.split(/\n\s*\n/).map((paragraph) => paragraph.trim());
}

describe('GET /privacy', () => {
  it('answers 200 without a signature, as a page that loads and runs nothing', async () => {
    const result = await call(unsigned({ method: 'GET', path: '/privacy', now: NOW }));
    expect(result.statusCode).toBe(200);
    expect(result.headers).toMatchObject({
      'content-type': 'text/html; charset=utf-8',
      'content-security-policy': "default-src 'none'",
      'x-content-type-options': 'nosniff',
    });
    const body = result.body ?? '';
    expect(body).toMatch(/^<!doctype html>/);
    expect(body).not.toMatch(/<script|<link|<img|<iframe|https?:\/\//i);
  });

  it("shows the app's privacy summary word for word", async () => {
    const summary = appPrivacySummary();
    expect(summary.length).toBeGreaterThan(0);
    expect(PRIVACY_PARAGRAPHS).toEqual(summary);

    const body = (await call(unsigned({ method: 'GET', path: '/privacy', now: NOW }))).body ?? '';
    for (const paragraph of summary) expect(body).toContain(`<p>${paragraph}</p>`);
    // The summary's promise about lost phones (Req 9.9) is on the page too.
    expect(body).toContain('your data can’t be recovered');
  });

  it('answers HEAD like GET, without the body, for link checkers', async () => {
    const result = await call(unsigned({ method: 'HEAD', path: '/privacy', now: NOW }));
    expect(result.statusCode).toBe(200);
    expect(result.headers?.['content-type']).toBe('text/html; charset=utf-8');
    expect(result.body).toBe('');
  });

  it('refuses any other method', async () => {
    const result = await call(unsigned({ method: 'POST', path: '/privacy', now: NOW }));
    expect(result.statusCode).toBe(404);
    expect(result.body).toBe('{"error":"notFound"}');
  });
});
