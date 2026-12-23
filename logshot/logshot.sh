#!/usr/bin/env bash
# logshot — snapshot terminal or log ANSI output as SVG or high-DPI PNG (no GUI needed).
#
# Works on macOS and on headless Linux. Rendering needs no display: freeze-cjk
# renders ANSI to SVG, rsvg-convert rasterizes the SVG to a high-DPI PNG.
# Supports Tern blocks, Herdr panes, stdin, and log files.
# Install the dependencies with install.sh (see MAINTENANCE.md).
#
# Default output is SVG (vector): text is real <text>, rendered with the embedded
# CJK font, so Chinese/emoji never go blurry and can be scaled losslessly. A clean
# rose-pine dawn light background (#faf4ed) makes every capture render identically.
#
# Usage:
#   logshot <block-id|pane-id>            # auto-detect Tern or Herdr -> /tmp/logshot-<ts>.svg
#   logshot <block-id> --png              # write a high-DPI .png instead of .svg
#   logshot <block-id> --backend tern --window "" --png
#   logshot <pane-id> --backend herdr --png
#   logshot --stdin --png < test.log      # render ANSI/plain text from stdin (or `logshot - --png`)
#   logshot --file /path/to.log --png     # render ANSI/plain text from a file
#   logshot <target> -o out.png --png --width 1200
#   logshot <target> --clipboard          # also put a PNG on the clipboard (macOS: osascript; else OSC 5522)
#   logshot <target> --renderer termshot  # use the (dark macOS-window) termshot-cjk instead
#   BG=#ffffff THEME=github-light FONT_FILE=/path.ttf LINES=200 logshot <target>
#
# Web / non-terminal UI? Use a headless browser (chromium --headless --screenshot),
# not this. This only renders terminal/ANSI logs.
set -euo pipefail

usage() {
  cat >&2 <<'EOF'
usage: logshot <block-id|pane-id|-> [--backend auto|tern|herdr|stdin|file] [--file PATH] [--stdin]
               [--window KEY] [--cols N] [-o PATH] [--png|--svg] [--clipboard] [--renderer termshot] [freeze flags...]
EOF
  exit 2
}

[[ $# -gt 0 ]] || usage

target=""
backend="${LOGSHOT_BACKEND:-auto}"
input_file=""
tern_window=""
has_tern_window=0
cols_override="${COLS:-}"
out=""
clipboard=0
fmt="svg"
renderer="freeze"
render_flags=()

while [[ $# -gt 0 ]]; do
  case "$1" in
    -h|--help) usage ;;
    -o|--output) out=$2; shift 2 ;;
    --backend) backend=$2; shift 2 ;;
    --file) backend="file"; input_file=$2; shift 2 ;;
    --stdin) backend="stdin"; shift ;;
    --window) tern_window=$2; has_tern_window=1; shift 2 ;;
    --cols) cols_override=$2; shift 2 ;;
    --clipboard) clipboard=1; shift ;;
    --png) fmt="png"; shift ;;
    --svg) fmt="svg"; shift ;;
    --renderer) renderer=$2; shift 2 ;;
    -)
      if [[ -z "$target" && "$backend" == "auto" ]]; then
        backend="stdin"
      else
        render_flags+=("$1")
      fi
      shift
      ;;
    -*)
      render_flags+=("$1"); shift
      ;;
    *)
      if [[ -z "$target" && "$backend" != "stdin" && "$backend" != "file" ]]; then
        target=$1
      elif [[ -z "$out" && "$1" == *.* ]]; then
        out=$1
      else
        render_flags+=("$1")
      fi
      shift
      ;;
  esac
done

source=${SOURCE:-recent}
lines=${LINES:-120}
out=${out:-/tmp/logshot-$(date +%Y%m%d-%H%M%S)-$$}   # base name (PID avoids same-second collisions), extension added below

# Resolve backend when auto.
tern_win_args=()
if [[ "$has_tern_window" == "1" ]]; then
  tern_win_args=(--window "$tern_window")
fi

tern_lookup_cols() {
  local blk="$1"
  command -v tern >/dev/null && command -v jq >/dev/null || return 1
  local json cols=""
  json=$(tern inspect ${tern_win_args[@]+"${tern_win_args[@]}"} --json 2>/dev/null || true)
  [[ -n "$json" ]] || return 1
  if [[ "$blk" == "@focused" ]]; then
    cols=$(printf '%s' "$json" | jq -r '[.. | objects | select(.focused == true and (.cols | type) == "number") | .cols] | first // empty' 2>/dev/null || true)
  else
    local base="${blk##*/}"
    cols=$(printf '%s' "$json" | jq -r --arg blk "$blk" --arg base "$base" '
      [.. | objects | select((.cols | type) == "number" and (
        ((.id | tostring) == $blk) or ((.id | tostring) == $base) or
        (.title == $blk) or (.title == $base) or (.program == $base)
      )) | .cols] | first // empty
    ' 2>/dev/null || true)
  fi
  [[ "$cols" =~ ^[0-9]+$ ]] && { printf '%s' "$cols"; return 0; }
  return 1
}

if [[ "$backend" == "auto" ]]; then
  if [[ -n "$input_file" ]]; then
    backend="file"
  elif [[ -z "$target" ]]; then
    if [[ ! -t 0 ]]; then
      backend="stdin"
    else
      usage
    fi
  elif command -v tern >/dev/null && {
    [[ "$target" == "@focused" || "$target" == */* ]] \
    || tern_lookup_cols "$target" >/dev/null 2>&1 \
    || ! command -v herdr >/dev/null
  }; then
    backend="tern"
  elif command -v herdr >/dev/null; then
    backend="herdr"
  else
    echo "logshot: neither tern nor herdr CLI found in PATH (use --file or --stdin)" >&2
    exit 1
  fi
fi

# CJK font: first hit in the same list install.sh uses. FONT_FILE overrides.
cjk_font=${FONT_FILE:-}
if [[ -z "$cjk_font" ]]; then
  for f in \
    "$HOME/Library/Fonts/MapleMonoNormal-NF-CN-Regular.ttf" \
    "$HOME/Library/Fonts/MapleMono-NF-CN-Regular.ttf" \
    "$HOME/.local/share/fonts/MapleMonoNormal-NF-CN-Regular.ttf" \
    "$HOME/.local/share/fonts/MapleMono-NF-CN-Regular.ttf" \
    /usr/share/fonts/maple-mono/MapleMonoNormal-NF-CN-Regular.ttf \
    /usr/local/share/fonts/maple-mono/MapleMonoNormal-NF-CN-Regular.ttf
  do [[ -f "$f" ]] && { cjk_font=$f; break; }; done
fi
[[ -f "$cjk_font" ]] || {
  echo "logshot: no CJK font found; run skills/logshot/install.sh or set FONT_FILE" >&2; exit 1; }
# The SVG <text> must name the font's REAL family so fontconfig/rsvg resolve it:
# the release ttf is `Maple Mono Normal NF CN`, the Homebrew cask is
# `Maple Mono NF CN`. The wrong name silently falls back to DejaVu (no CJK).
cjk_family=${FONT_FAMILY:-$(fc-scan --format '%{family[0]}' "$cjk_font" 2>/dev/null || true)}
if [[ -z "$cjk_family" ]]; then
  # No fontconfig: the two Maple variants report different family names.
  case "$(basename "$cjk_font")" in
    MapleMonoNormal-*) cjk_family="Maple Mono Normal NF CN" ;;
    *)                 cjk_family="Maple Mono NF CN" ;;
  esac
fi

tmp=$(mktemp /tmp/logshot-ansi.XXXXXX)
trap 'rm -f "$tmp"' EXIT

case "$backend" in
  tern)
    command -v tern >/dev/null || { echo "logshot: tern CLI not found in PATH" >&2; exit 1; }
    [[ -n "$target" ]] || usage
    if [[ "$source" == "visible" ]]; then
      tern capture ${tern_win_args[@]+"${tern_win_args[@]}"} "$target" --ansi \
        | sed 's/\r$//' > "$tmp"
    else
      tern capture ${tern_win_args[@]+"${tern_win_args[@]}"} "$target" --ansi --scrollback \
        | sed 's/\r$//' | tail -n "$lines" > "$tmp"
    fi
    ;;
  herdr)
    command -v herdr >/dev/null || { echo "logshot: herdr CLI not found in PATH (it reads the pane)" >&2; exit 1; }
    [[ -n "$target" ]] || usage
    herdr pane read "$target" --source "$source" --lines "$lines" --format ansi > "$tmp"
    ;;
  stdin)
    sed 's/\r$//' | tail -n "$lines" > "$tmp"
    ;;
  file)
    [[ -n "$input_file" && -f "$input_file" ]] || { echo "logshot: file not found: $input_file" >&2; exit 1; }
    sed 's/\r$//' "$input_file" | tail -n "$lines" > "$tmp"
    ;;
  *)
    echo "logshot: unsupported backend: $backend (expected auto|tern|herdr|stdin|file)" >&2
    exit 2
    ;;
esac

if [[ ! -s "$tmp" ]]; then
  echo "logshot: captured output is empty (backend=$backend target=${target:-$input_file})" >&2
  exit 1
fi

# Estimate display columns from captured ANSI lines (CJK/wide chars count as 2).
measure_ansi_cols() {
  local file="$1"
  if command -v python3 >/dev/null; then
    python3 - "$file" <<'PY'
import re, sys, unicodedata
ansi = re.compile(r'\x1b(?:\[[0-?]*[ -/]*[@-~]|\][^\x07\x1b]*(?:\x07|\x1b\\)|[@-Z\\-_])')
max_w = 0
with open(sys.argv[1], 'r', encoding='utf-8', errors='replace') as fh:
    for line in fh:
        s = ansi.sub('', line.rstrip('\r\n'))
        w = 0
        for ch in s:
            if unicodedata.combining(ch):
                continue
            w += 2 if unicodedata.east_asian_width(ch) in ('W', 'F') else 1
        if w > max_w:
            max_w = w
print(max(80, min(200, max_w + 2)))
PY
  else
    echo 120
  fi
}

if [[ "$renderer" == "term" || "$renderer" == "termshot" ]]; then
  # termshot-cjk: patched termshot with --font-file (macOS window, dark). PNG only.
  tsbin=${TERMSHOT:-termshot-cjk}
  "$tsbin" --font-file "$cjk_font" --raw-read "$tmp" --filename "$out" ${render_flags[@]+"${render_flags[@]}"}
else
  # freeze-cjk: always render to SVG (vector). If --png or --clipboard, we later
  # rasterize via rsvg-convert/chromium at high DPI for a crisp PNG.
  width_px=""
  _prev=""
  for a in ${render_flags[@]+"${render_flags[@]}"}; do
    case "$a" in
      --width) width_px="" ;;  # next arg is width
      --width=*) width_px="${a#--width=}" ;;
      *) if [[ -z "$width_px" && "$_prev" == "--width" && "$a" =~ ^[0-9]+$ ]]; then width_px="$a"; fi ;;
    esac
    _prev="$a"
  done
  if [[ -z "$width_px" ]]; then
    pane_columns="$cols_override"
    if [[ -z "$pane_columns" ]]; then
      case "$backend" in
        tern)
          pane_columns=$(tern_lookup_cols "$target" || measure_ansi_cols "$tmp")
          ;;
        herdr)
          pane_columns=$(herdr pane layout --pane "$target" | jq -r --arg pane "$target" '.result.layout.panes[] | select(.pane_id == $pane) | .rect.width')
          ;;
        stdin|file)
          pane_columns=$(measure_ansi_cols "$tmp")
          ;;
      esac
    fi
    [[ "$pane_columns" =~ ^[0-9]+$ ]] || { echo "logshot: cannot determine width for ${target:-$backend}" >&2; exit 1; }
    # Maple Mono NF CN at the default 14px font occupies 8.4px per terminal column;
    # 40px supplies the two 20px horizontal margins used by freeze-cjk.
    width_px=$(awk -v columns="$pane_columns" 'BEGIN { print int(40 + columns * 8.4 + 0.999999) }')
  fi
  bg=${BG:-#faf4ed}            # rose-pine dawn base (warm off-white)
  theme=${THEME:-rose-pine-dawn}
  freeze_bin=${FREEZE:-freeze-cjk}
  # Always render to SVG; extensions are handled below so `--png`/`--clipboard`
  # get a crisp rasterized PNG and default gets a clean `.svg`.
  base="${out%.*}"                    # strip any extension the user passed
  svg_out="$base.svg"
  "$freeze_bin" --font.file "$cjk_font" --font.family "$cjk_family" \
    --background "$bg" --theme "$theme" --width "$width_px" \
    -o "$svg_out" ${render_flags[@]+"${render_flags[@]}"} < "$tmp" >/dev/null 2>&1
  out="$svg_out"
fi

# Locate a chromium/Chrome binary: not on PATH after a macOS `brew install
# --cask chromium` (the app lives in /Applications).
chromium_bin() {
  local c
  for c in chromium chromium-browser google-chrome \
           /Applications/Chromium.app/Contents/MacOS/Chromium \
           "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"; do
    if [[ "$c" == /* ]]; then [[ -x "$c" ]] && { printf '%s' "$c"; return 0; }
    else command -v "$c" >/dev/null && { printf '%s' "$c"; return 0; }; fi
  done
  return 1
}

svg_first_attr() {
  local svg="$1" attr="$2" fallback="$3" val
  val=$(grep -oE "${attr}=\"[0-9.]+" "$svg" | awk -F'"' 'NR==1{print $2; exit}' || true)
  val=${val%%.*}
  [[ "$val" =~ ^[0-9]+$ ]] && printf '%s' "$val" || printf '%s' "$fallback"
}

# Convert an SVG to a PNG at high DPI. rsvg-convert is the preferred rasterizer:
# it's fast, stable on large SVG, and -w scales from the vector (lossless, not
# blurry). Chromium is the fallback, ImageMagick last.
svg_to_png() {
  local svg="$1" out="$2"
  local w h
  if command -v rsvg-convert >/dev/null; then
    w=$(svg_first_attr "$svg" width 1200)
    scale=${SCALE:-2}
    rsvg-convert -w "$((w*scale))" "$svg" -o "$out" >/dev/null 2>&1 && [[ -s "$out" ]] && return 0
  fi
  local chrome
  if chrome=$(chromium_bin); then
    w=$(svg_first_attr "$svg" width 1200)
    h=$(svg_first_attr "$svg" height 200)
    scale=${SCALE:-2}
    "$chrome" --headless=new --disable-gpu --no-sandbox \
      --screenshot="$out" --window-size="$w,$h" \
      --force-device-scale-factor="$scale" \
      --default-background-color=00000000 "file://$svg" >/dev/null 2>&1 || true
    [[ -s "$out" ]] && return 0
  fi
  convert -background white "$svg" "$out"
}

# If --png was requested and we produced an SVG, rasterize it to a crisp PNG at
# high DPI (not a blurry upscale — the SVG is vector) and remove the large
# intermediate SVG (which embeds the full ~26 MB CJK font).
if [[ "$fmt" == "png" && "$out" == *.svg ]]; then
  png="${out%.svg}.png"
  svg_to_png "$out" "$png"
  rm -f "$out"
  out="$png"
fi

# Push a PNG to the clipboard.
#
# macOS: `--clipboard` writes the image with osascript — the clipboard is local,
# no escape sequence and no terminal support needed.
#
# Linux/remote: OSC 5522 (Kitty's streaming, multi-type, acknowledged clipboard
# protocol) via tty7-clip.py. It carries the image as image/png and — critically
# — herdr only intercepts standard OSC 52, so OSC 5522 passes straight through
# herdr to the local tty7 terminal. Standard OSC 52 (text-only) is the fallback.
# LOGSHOT_CLIPBOARD=native|osc forces one method (default: native on macOS).
#
# LOGSHOT_DEBUG=1 adds per-step diagnostics (each emits one line to stderr).
if [[ "$clipboard" == 1 ]]; then
  dbg() { [[ "${LOGSHOT_DEBUG:-0}" == "1" ]] && echo "  [logshot-debug] $*" >&2; return 0; }
  dbg "clipboard start"
  src="$out"
  if [[ "$out" == *.svg ]]; then
    cb="${out%.svg}-clip.png"
    dbg "rasterize SVG -> $cb"
    svg_to_png "$out" "$cb"
    if [[ -s "$cb" ]]; then
      dbg "svg_to_png OK: $(wc -c <"$cb" | tr -d ' ') bytes"
    else
      dbg "svg_to_png FAILED: no file"
    fi
    src="$cb"
  fi
  method=${LOGSHOT_CLIPBOARD:-$([[ "$(uname -s)" == Darwin ]] && echo native || echo osc)}
  if [[ "$method" == native ]] && command -v osascript >/dev/null; then
    if [[ "$src" != *.png ]]; then
      echo "logshot: --clipboard needs a PNG; no rasterizer (rsvg-convert) available" >&2
    else
      dbg "osascript: set clipboard from $src"
      osascript -e "set the clipboard to (read (POSIX file \"$src\") as «class PNGf»)" \
        && dbg "macOS clipboard set" || echo "logshot: clipboard write failed" >&2
    fi
  elif command -v tty7-clip.py >/dev/null; then
    dbg "emit OSC 5522 via tty7-clip.py for $src"
    python3 "$(command -v tty7-clip.py)" "$src" >&2 || true
    dbg "OSC 5522 emitted"
  else
    dbg "tty7-clip.py MISSING -> fallback OSC 52"
    printf '\033]52;c;%s\a' "$(base64 < "$src" | tr -d '\n')" >&2
    echo "logshot: PNG pushed via OSC 52 to client clipboard (${src})..." >&2
  fi
fi

# Agent-friendly: stdout carries ONLY the clean path, so `$(logshot ...)` stays clean.
printf '%s\n' "$out"
