import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { beforeAll, describe, expect, it } from 'vitest';
import { INVITE_PARAGRAPHS, INVITE_TITLE, PRIVACY_PARAGRAPHS } from '../src/routes/public';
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

describe('GET /i', () => {
  it('answers 200 without a signature, as a page that loads and runs nothing', async () => {
    const result = await call(unsigned({ method: 'GET', path: '/i', now: NOW }));
    expect(result.statusCode).toBe(200);
    expect(result.headers).toMatchObject({
      'content-type': 'text/html; charset=utf-8',
      'content-security-policy': "default-src 'none'",
      'x-content-type-options': 'nosniff',
    });
    const body = result.body ?? '';
    expect(body).toMatch(/^<!doctype html>/);
    // No script can read the invite in the part after `#`, and nothing loads from anywhere.
    expect(body).not.toMatch(/<script|<link|<img|<iframe|<form|https?:\/\//i);
  });

  it('tells someone without the app to install it from TestFlight and tap the link again', async () => {
    const body = (await call(unsigned({ method: 'GET', path: '/i', now: NOW }))).body ?? '';
    expect(body).toContain(`<title>${INVITE_TITLE}</title>`);
    for (const paragraph of INVITE_PARAGRAPHS) expect(body).toContain(`<p>${paragraph}</p>`);
    expect(body).toContain('TestFlight');
    expect(body).toContain('tap the link again');
    expect(body).toContain('<meta name="robots" content="noindex">');
  });

  it('answers HEAD like GET, without the body', async () => {
    const result = await call(unsigned({ method: 'HEAD', path: '/i', now: NOW }));
    expect(result.statusCode).toBe(200);
    expect(result.headers?.['content-type']).toBe('text/html; charset=utf-8');
    expect(result.body).toBe('');
  });
});

describe('GET /.well-known/apple-app-site-association', () => {
  const PATH = '/.well-known/apple-app-site-association';

  /**
   * `<team>.<bundle id>` for the app target, read from the Xcode project. The
   * test bundles' ids (`….tests` for the app tests, `….uitests` for the UI
   * tests) are left out.
   */
  function appIdInXcodeProject(): string {
    const project = readFileSync(
      fileURLToPath(new URL('../../../CycleTracker.xcodeproj/project.pbxproj', import.meta.url)),
      'utf8',
    );
    const teams = [...new Set([...project.matchAll(/DEVELOPMENT_TEAM = (\w+);/g)].map((match) => match[1]!))];
    const bundleIds = [...new Set([...project.matchAll(/PRODUCT_BUNDLE_IDENTIFIER = ([\w.-]+);/g)].map((match) => match[1]!))];
    const app = bundleIds.filter((id) => !/\.(ui)?tests$/.test(id));
    expect(teams).toHaveLength(1);
    expect(app).toHaveLength(1);
    return `${teams[0]}.${app[0]}`;
  }

  it('answers 200 with application/json and no redirect, without a signature', async () => {
    const result = await call(unsigned({ method: 'GET', path: PATH, now: NOW }));
    expect(result.statusCode).toBe(200);
    expect(result.headers?.['content-type']).toBe('application/json');
    expect(result.headers?.location).toBeUndefined();
  });

  it('lets only invite links, whose path is exactly /i, open the app, and holds nothing else', async () => {
    const body = (await call(unsigned({ method: 'GET', path: PATH, now: NOW }))).body ?? '';
    expect(JSON.parse(body)).toEqual({
      applinks: {
        details: [
          {
            appIDs: ['5T9HH2XGH7.co.larkwin.cycletracker'],
            components: [{ '/': '/i', comment: 'Invite links' }],
          },
        ],
      },
    });
  });

  it("names the app's team id and bundle id from the Xcode project", async () => {
    const body = (await call(unsigned({ method: 'GET', path: PATH, now: NOW }))).body ?? '';
    const appIds: unknown = JSON.parse(body).applinks.details[0].appIDs;
    expect(appIds).toEqual([appIdInXcodeProject()]);
  });

  it('answers HEAD like GET, without the body', async () => {
    const result = await call(unsigned({ method: 'HEAD', path: PATH, now: NOW }));
    expect(result.statusCode).toBe(200);
    expect(result.headers?.['content-type']).toBe('application/json');
    expect(result.body).toBe('');
  });
});
