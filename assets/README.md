# Assets

Screenshots referenced from the top-level READMEs and the marketplace listing.
Drop the files here with these exact names — nothing else in the repository
needs to change.

| File | Referenced by | What it shows | Size |
|------|---------------|---------------|------|
| `preview.png` | the marketplace listing card | The open panel centred, the bar above it and the chip visible | 1600×900, 85 KB |
| `panel.png` | `README.md`, `README.zh.md` | The panel alone: a blocked card with its message, two working cards and an idle one | 694×706, 49 KB |
| `chip.png` | `README.md`, `README.zh.md` | Three marks side by side on the bar's background: the same chip blocked (urgent red), working (accent) and idle (foreground) | 482×160, 23 KB |
| `notification.png` | `README.md`, `README.zh.md` | A real completion alert: "Muster · Codex" / "Run finished", with the Codex mark | 648×134, 12 KB |

`preview.png` lives in the repository root, not here, and is the only image the
marketplace reads; the other three are for the READMEs.

## How they were captured

A real Omarchy session: the panel and bar were captured at 1:1 with
`grim -o <output>` and cropped rather than downscaled, so the glyph edges stay
crisp.

- The desktop behind them was a flat dark gradient set for the shoot and
  restored afterwards; the bar's media widget was removed for the shoot and
  restored.
- The sessions are synthetic records written with the installed
  `bin/muster-report` (claude blocked with a message, codex working, pi working,
  kimi idle), because the live sessions were the maintainer's own.
- `chip.png` is three frames composed side by side: the chip shows one agent's
  mark at a time, so a single frame cannot show three.
- `notification.png` is a real completion alert of the codex fixture, captured
  through the shell's notification engine, in the default content-free form
  (`notifyContent` off).

The marketplace accepts up to 50 MB and 40 megapixels per image and optimises
the preview itself. All four files are PNG and far below that.
