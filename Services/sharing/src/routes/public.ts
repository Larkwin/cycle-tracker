import { html, text, type HttpResult } from '../http';

/**
 * Public routes need no signature (design.md, "Sharing Service API"). So far
 * there are the health check and the privacy page; `/i` and the
 * universal-links file come with the invite links (build plan step 20).
 */
export function health(): HttpResult {
  return text(200, 'ok');
}

/**
 * The app's in-app privacy summary, word for word (`Copy.privacySummary` in
 * `Packages/CycleCore/Sources/CycleCore/CopyCatalogue.swift`). TestFlight's
 * privacy policy field points here. `test/public.test.ts` checks these
 * paragraphs against the Swift source, so the two can't drift apart.
 */
export const PRIVACY_PARAGRAPHS: readonly string[] = [
  'What you log stays on this phone. You don’t need an account, and we never ask for your email.',
  'There are no ads, and nothing you log goes to analytics or to any other company.',
  'If you share with someone, the app sets up an account with no name or email, and encrypts what you share before it leaves your phone. Only the people you choose can read it. Our server can’t. It can see which accounts share with each other and when updates happen, but not what’s in them.',
  'You can stop sharing with anyone at any time. They lose access the next time their app checks in. We can’t take back what someone has already seen.',
  'Nothing is backed up. If you lose or replace your phone, your data can’t be recovered. If you forget your app passcode, it can’t be reset.',
  'You can export all your data, or delete everything, whenever you like.',
];

const escapeHtml = (value: string): string =>
  value.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;').replaceAll('"', '&quot;');

const PRIVACY_PAGE = [
  '<!doctype html>',
  '<html lang="en">',
  '<head>',
  '<meta charset="utf-8">',
  '<meta name="viewport" content="width=device-width, initial-scale=1">',
  '<title>Privacy</title>',
  '</head>',
  '<body>',
  '<h1>Privacy</h1>',
  ...PRIVACY_PARAGRAPHS.map((paragraph) => `<p>${escapeHtml(paragraph)}</p>`),
  '</body>',
  '</html>',
  '',
].join('\n');

/** `GET /privacy`: the privacy summary as a plain page, with nothing to load or run. */
export function privacy(): HttpResult {
  return html(200, PRIVACY_PAGE);
}
