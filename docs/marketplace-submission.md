# Marketplace submission

Listing request for
[`omacom/omarchy-plugin-marketplace`](https://github.com/omacom/omarchy-plugin-marketplace),
following its
[CLI and AI submission guide](https://github.com/omacom/omarchy-plugin-marketplace/blob/main/SUBMISSION.md).

## The issue

Title:

```
[Plugin]: Muster
```

Body: [`docs/submission-body.md`](submission-body.md). That file is *only* the
six headings the validator parses — do not paste this document, it would break
the heading order and the bot would not treat the issue as a submission.

Create it with an authenticated `gh`:

```bash
gh issue create \
  --repo omacom/omarchy-plugin-marketplace \
  --title "[Plugin]: Muster" \
  --body-file docs/submission-body.md
```

Or paste that file's contents into the issue form at
<https://github.com/omacom/omarchy-plugin-marketplace/issues/new?template=submit-plugin.yml>.

## Preview assets

The marketplace card comes from one optional root `preview.png` (also
`preview.jpg`, `preview.jpeg`, `preview.webp`, `preview.avif`; up to 50 MB and
40 megapixels, optimized automatically).

| File | Size | What it is |
|------|------|------------|
| `preview.png` | 1600×900, 85 KB | The listing card: the open panel centred, the bar above it with the chip visible |
| `assets/panel.png` | 694×706, 49 KB | The panel alone: a blocked card with its message, two working cards and an idle one |
| `assets/chip.png` | 482×160, 23 KB | Three marks side by side: the same chip blocked, working and idle |
| `assets/notification.png` | 648×134, 12 KB | A real completion alert: "Muster · Codex" / "Run finished" |

`preview.png` is the only image the marketplace itself reads; the other three
are referenced by the READMEs. All four are PNG and far below the limits. The
capture recipe — a real session, `grim` at 1:1 cropped rather than downscaled,
synthetic records, the chip composed from three frames — is in
[`assets/README.md`](../assets/README.md).

## Checklist before submitting

- [x] Public repository at a repository root URL
- [x] One plugin, `manifest.json` in the repository root
- [x] Root README with installation **and** removal instructions
- [x] Root license file (`LICENSE`, MIT) and documented external dependencies
- [x] Plugin id outside the reserved `omarchy.*` namespace and unique in the
      registry (`shienze.muster` — checked against `registry.json`)
- [x] Repository has no compiled artifacts or downloaded payloads (only the
      plugin sources, a license, docs and PNG screenshots) and no `/tmp` runtime
      state, so the automated security baseline has nothing to flag
- [x] Root `preview.png`
- [x] `assets/panel.png`, `assets/chip.png` and `assets/notification.png`

## After the issue opens

The marketplace bot posts one validation comment and one
Automated Security Baseline comment, both updated on retry. A new listing is
published only after a maintainer applies `approved-and-verified` to the exact
validated commit. Fix problems in the repository or the issue itself — do not
open a duplicate submission.

## Update verification (a newer upstream commit)

A later release is published through a verification request, not a second
submission. Title:

```
[Verify]: Muster — verify latest update (<version>)
```

Body: exactly the six headings the parser reads — `### Verification action`,
`### Plugin ID`, `### Repository URL`, `### Target commit`,
`### Verification acknowledgment`, `### Standard installation acknowledgment` —
with the full 40-character SHA of the commit being published and both
acknowledgment boxes ticked.

**No other `###` heading may appear.** The marketplace's
`scripts/plugin-verification-request.mjs` scans every `###` heading in the
issue, so a seventh one fails validation with *"Use the plugin verification
issue form without changing its headings"* before the source or the security
baseline is even looked at. Release notes therefore go in as ordinary **bold
text** under the form, or as a comment — never as another heading.

Editing the issue re-runs the routing workflow
(`issues: [opened, edited, reopened, labeled, unlabeled]`), so a fixed body can
be corrected in place; the retry posts a fresh validation and baseline comment.
A maintainer still has to apply `approved-and-verified` to the exact validated
commit.
