---
name: logshot
description: "Snapshot terminal or log ANSI output (Tern block, Herdr pane, stdin, or log file) as an image (SVG or high-DPI PNG) with correct CJK/Chinese + Nerd Font glyphs. Works on macOS and on a headless Linux box — no display server needed. Use when the user wants a screenshot or visual evidence of logs, terminal output, command reproduction, test results, or a running process ('截图', 'screenshot the logs'). For browser/Web UI screenshots use ego-browser or chromium headless instead."
---

# Logshot

Renders ANSI terminal or log output to an image with no display server, no X,
no Xvfb — on macOS or on a headless Linux box. Supports **Tern blocks**, **Herdr
panes**, **`--stdin`**, and **`--file`**. Rose-pine dawn light backdrop so every
capture comes out on the same clean off-white; Maple Mono NF CN so CJK and Nerd
Font icons render correctly.

## Setup (once per machine)

```bash
bash ~/.agents/skills/logshot/install.sh
```

Installs `logshot` into `~/.local/bin` and every dependency below. Use
`TERMSHOT=0` to skip the optional alt renderer, `CHROMIUM=1` to also install
chromium, `FONT=0` to skip the font.

| Dependency | Why | macOS | Debian/Ubuntu |
|---|---|---|---|
| `rsvg-convert` (librsvg) | SVG → high-DPI PNG (the preferred rasterizer) | `brew install librsvg` | `apt install librsvg2-bin` |
| Maple Mono NF CN | CJK + Nerd Font glyphs (else tofu) | `brew install --cask font-maple-mono-nf-cn` | release zip → `~/.local/share/fonts` |
| `go` | builds `freeze-cjk` from `freeze-cjk.patch` | `brew install go` | `apt install golang` |
| `jq` | pane/block geometry (`tern inspect --json` / `herdr pane layout`) → canvas width | `brew install jq` | `apt install jq` |
| `tern` or `herdr` | reads live blocks/panes (`tern capture` / `herdr pane read`); optional for `--stdin`/`--file` | installed with Tern / `brew install herdr` | — |
| `chromium` (optional) | fallback rasterizer, Web UI shots | `brew install --cask chromium` | `apt install chromium` |

If the image shows blank boxes instead of Chinese, the font family did not
resolve: check `fc-scan --format '%{family}' ~/Library/Fonts/Maple*Regular.ttf`
and pass `FONT_FAMILY=...` — the release ttf is `Maple Mono Normal NF CN`, the
Homebrew cask is `Maple Mono NF CN`.

## First-pass evidence workflow

### A. Capturing a live Tern block

1. Locate the target block and confirm its column width before running commands:
   ```bash
   tern inspect --json | jq '[.. | objects | select(has("cols")) | {id, title, cols, rows}]'
   ```
   Make the block wide enough for the command and key output.
2. Produce first-hand evidence in that block. Print a start marker containing
   the case ID and environment, run the exact command, then print a unique
   completion marker. The captured region must show the command, key
   input/environment, and actual service output or assertion. Do not substitute
   a prose summary.
3. Inspect exactly what will be rendered:
   ```bash
   tern capture <block-id> --ansi --scrollback | tail -n 120
   ```
4. Capture while preserving the block's rendered soft wraps:
   ```bash
   logshot <block-id> --png           # auto-detects Tern; high-DPI PNG
   logshot <block-id>                 # otherwise, SVG
   ```
   Keep the default `SOURCE=recent` and omit `--width`: the launcher derives the
   canvas width from `tern inspect --json` `.cols`.

### B. Capturing a command/log file directly (`--stdin` / `--file`)

For non-interactive reproductions, unit/integration tests, or service logs
where no live pane is needed, pipe or pass the real command + output directly:

```bash
logshot --file /path/to/repro.log --png -o /path/to/evidence.png
{
  printf '\033[1;34m$ go test -v ./internal/... -run TestFix\033[0m\n'
  go test -v ./internal/... -run TestFix 2>&1
} | logshot --stdin --png -o /path/to/evidence.png
```

Width is automatically computed from the longest display line (counting wide CJK
characters as 2 columns, clamped to 80–200 columns; override with `--cols N` or
`--width <px>`).

### C. Capturing a Herdr pane (preserved)

```bash
herdr pane list
herdr pane wait-output <pane-id> --match "<completion-marker>" --timeout 30000
herdr pane read <pane-id> --source recent --lines 120
logshot <pane-id> --backend herdr --png   # or omit --backend when auto-detected
```

### D. Verify before reporting

Check the resulting image before reporting it. Verify that its right edge is
not clipped and that the command, environment/input, and first-hand result are
readable. Report the path printed on stdout; mention clipboard delivery only
when `--clipboard` was requested.

## Options

- default → **SVG path on stdout**; vector, so text stays crisp at any zoom.
- `--png` → high-DPI PNG instead of SVG.
- `-o <path>` → explicit output path.
- `--backend auto|tern|herdr|stdin|file` → force source backend (default `auto`).
- `--stdin` / `-` → read ANSI/plain text from stdin.
- `--file <path>` → read ANSI/plain text from a file.
- `--window <key>` → forward `--window KEY` to `tern capture` / `tern inspect`.
- `--cols <N>` → pin column width (otherwise read from Tern/Herdr or measured from text).
- `--clipboard` → also puts the PNG on the clipboard: on macOS via `osascript`; elsewhere via OSC 5522 through the terminal. stdout still carries only the path.
- `SOURCE=visible` → the rendered viewport instead of recent scrollback.
- `LINES=40` → fewer lines (default `120`).
- `--renderer termshot` → dark macOS-window frame (`termshot-cjk`).
- `--width <px>` → pins the canvas width directly in pixels.

Launcher source: `logshot.sh`. Install, dependencies, and the herdr OSC 5522
patch: [`MAINTENANCE.md`](MAINTENANCE.md).

The rationale behind each layer and the non-obvious bugs that shaped it:
[`README.md`](README.md).
