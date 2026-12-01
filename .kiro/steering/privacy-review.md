---
inclusion: manual
---

# Privacy review

Review the current changes against privacy.md and sharing-safety.md. **Report findings; don't fix anything unless asked.** Some findings, such as a new dependency or a change to what the service stores, need the team's decision.

## Scope

The branch's changes plus anything uncommitted or untracked: `git diff main...HEAD`, `git diff HEAD` and `git status --short`.

## Checklist

1. **New dependencies.** Check `Package.swift`, `Package.resolved`, `package.json`, `package-lock.json` and package references in `project.pbxproj`.
   - Name each one, its licence, and whether that licence is compatible with AGPL-3.0. MIT, BSD and Apache-2.0 are. GPL-2.0-only and proprietary SDK terms are not.
   - Say whether it makes network requests of its own.
   - tech.md requires the team's go-ahead for any new dependency.
2. **Network calls.** Any `URLSession`, URL literal, `WebKit`, `SFSafariViewController`, `Link`, `AsyncImage` or remote font outside `SyncClient`. Run `NetworkAllowListTests`.
3. **Logging.** Any `Logger`, `print`, `os_log` or `console.*` that could carry entries, notes, dates, names, the user's word, snapshot contents, keys, tokens or invite codes. `privacy: .public` is only for values that say nothing about the user.
4. **Keychain.** New items go through `SecretStore` with a `ThisDeviceOnly` accessibility, are listed in `docs/security-model.md` ("Keychain items"), and are removed by delete everything and first-launch cleanup.
5. **What the service can now see.** New request fields, routes or DynamoDB attributes in `Services/sharing/src/` (`store.ts`).
   - Flag anything readable: categories, Circle labels, names, the word, dates or counts.
   - Flag any blob size outside the 4 KiB buckets, and any timing that reveals what the user logged.
   - Compare against `docs/security-model.md`, "Who enforces what".
6. **Sharing safety.** Recheck each rule in sharing-safety.md that the changes touch.
7. **Secrets about to be committed.** Look for:
   - private keys (`.p8`, `.p12`, `.pem`, `BEGIN PRIVATE KEY`);
   - 12-digit AWS account IDs, including inside ARNs;
   - email addresses;
   - `cdk.context.json`, `cdk.out/` and `.env` files;
   - tokens.

## Report

List each finding with its file and line, the rule or requirement it breaks, and what decision it needs. Put anything about to be committed first. If nothing is wrong, say so.
