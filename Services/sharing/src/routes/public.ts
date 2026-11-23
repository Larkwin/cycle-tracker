import { html, json, text, type HttpResult } from '../http';

/**
 * Public routes need no signature (design.md, "Sharing Service API"): the
 * health check, the privacy page, the invite landing page at `/i` and the
 * universal-links file.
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

/**
 * The invite landing page, for someone who opens an invite link without the
 * app. Draft copy, to be reviewed (docs/end-of-cycle-checks.md). The title
 * shows in link previews, so it says nothing about what is shared.
 *
 * The link is `https://<api host>/i#<inviteId>.<token>` (design.md, "Invite
 * link"). The page never reads, shows or sends the part after `#`: it has no
 * script, and the page's policy forbids running or loading anything.
 *
 * The TestFlight public link doesn't exist yet, so the page names TestFlight
 * without linking to it.
 */
export const INVITE_TITLE = 'Open this invite';
export const INVITE_PARAGRAPHS: readonly string[] = [
  'This invite opens in the CycleTracker app on iPhone. If you’re seeing this page, the app isn’t on this phone yet.',
  'Install CycleTracker from TestFlight. Then go back to the message with the invite and tap the link again.',
  'This page can’t see your invite.',
];

/**
 * The universal-links file: links under `/i` open the app with the team id
 * and bundle id in the Xcode project (`test/public.test.ts` checks them
 * against it). Only the `components` form: it needs iOS 13 or later, and the
 * app's deployment target is iOS 17. Unspecified components match anything,
 * so the fragment after `#` plays no part in the match.
 */
export const APPLE_APP_SITE_ASSOCIATION = {
  applinks: {
    details: [
      {
        appIDs: ['5T9HH2XGH7.co.larkwin.cycletracker'],
        components: [{ '/': '/i*', comment: 'Invite links' }],
      },
    ],
  },
} as const;

const escapeHtml = (value: string): string =>
  value.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;').replaceAll('"', '&quot;');

/** A plain page with a heading and paragraphs, and nothing to load or run. */
function staticPage(options: { title: string; heading: string; paragraphs: readonly string[]; noindex?: boolean }): string {
  return [
    '<!doctype html>',
    '<html lang="en">',
    '<head>',
    '<meta charset="utf-8">',
    '<meta name="viewport" content="width=device-width, initial-scale=1">',
    ...(options.noindex === true ? ['<meta name="robots" content="noindex">'] : []),
    `<title>${escapeHtml(options.title)}</title>`,
    '</head>',
    '<body>',
    `<h1>${escapeHtml(options.heading)}</h1>`,
    ...options.paragraphs.map((paragraph) => `<p>${escapeHtml(paragraph)}</p>`),
    '</body>',
    '</html>',
    '',
  ].join('\n');
}

const PRIVACY_PAGE = staticPage({ title: 'Privacy', heading: 'Privacy', paragraphs: PRIVACY_PARAGRAPHS });

const INVITE_PAGE = staticPage({ title: INVITE_TITLE, heading: INVITE_TITLE, paragraphs: INVITE_PARAGRAPHS, noindex: true });

/** `GET /privacy`: the privacy summary as a plain page, with nothing to load or run. */
export function privacy(): HttpResult {
  return html(200, PRIVACY_PAGE);
}

/** `GET /i`: the invite landing page, with nothing to load or run. */
export function inviteLanding(): HttpResult {
  return html(200, INVITE_PAGE);
}

/**
 * `GET /.well-known/apple-app-site-association`: `200` with
 * `application/json`, served directly with no redirect, as Apple requires.
 */
export function appleAppSiteAssociation(): HttpResult {
  return json(200, APPLE_APP_SITE_ASSOCIATION);
}
