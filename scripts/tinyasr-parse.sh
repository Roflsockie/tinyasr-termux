#!/usr/bin/env bash
# tinyasr-parse: YouTube/audio -> transcript with timestamps + scene frames.
set -euo pipefail

SRC="${1:-}"
if [ -z "$SRC" ]; then
    echo "Usage: tinyasr-parse <url|file> [--lang LANG] [--threads N] [--beam N]" >&2
    exit 2
fi
shift

LANG_CODE="en"; THREADS="4"; BEAM="4"; OCR_LANG="eng"
while [ $# -gt 0 ]; do
    case "$1" in
        --lang) LANG_CODE="$2"; [ "$2" = "ru" ] && OCR_LANG="rus"; shift 2 ;;
        --threads) THREADS="$2"; shift 2 ;;
        --beam) BEAM="$2"; shift 2 ;;
        *) echo "unknown option: $1" >&2; exit 2 ;;
    esac
done

TINYASR_BIN="${TINYASR_BIN:-$HOME/.cache/tinyasr-target/release/tinyasr}"
MODEL="${MODEL:-$HOME/.cache/tinyasr-models/en-ru-uk.tzf}"
VAD="${VAD:-$HOME/.cache/tinyasr-models/silero_vad.onnx}"
[ -x "$TINYASR_BIN" ] || { echo "error: tinyasr not found: $TINYASR_BIN" >&2; exit 1; }
[ -f "$MODEL" ] && [ -f "$VAD" ] || { echo "error: model or vad missing" >&2; exit 1; }

case "$SRC" in
    http://*|https://*)
        IS_URL=1
        ID="$(yt-dlp --get-id "$SRC" 2>/dev/null || echo "url-$(date +%s)")"
        TITLE="$(yt-dlp --get-title "$SRC" 2>/dev/null || echo unknown)"
        ;;
    *)
        IS_URL=0
        ID="$(basename "$SRC" | sed 's/[^A-Za-z0-9._-]/_/g')"
        TITLE="$(basename "$SRC")"
        ;;
esac

WORK="$HOME/.cache/tinyasr-parse/$ID"
rm -rf "$WORK"; mkdir -p "$WORK/frames"

if [ "$IS_URL" = "1" ]; then
    echo "downloading audio and video..."
    for i in 1 2 3; do
        yt-dlp -x --audio-format m4a -o "$WORK/audio.%(ext)s" "$SRC" >/dev/null 2>&1 || true
        [ -f "$WORK/audio.m4a" ] && break
    done
    for i in 1 2 3; do
        yt-dlp -f "bestvideo[height<=720]+bestaudio/best[height<=720]" -o "$WORK/video.%(ext)s" "$SRC" >/dev/null 2>&1 || true
        VIDEO="$(ls "$WORK"/video.* 2>/dev/null | grep -v '\.log$' | head -1 || true)"
        [ -n "$VIDEO" ] && break
    done
    AUDIO="$WORK/audio.m4a"
else
    AUDIO="$SRC"
    VIDEO="$SRC"
fi

echo "transcribing..."
ffmpeg -y -i "$AUDIO" -ac 1 -ar 16000 -c:a pcm_s16le "$WORK/audio.wav" >/dev/null 2>&1
START_TS="$(date +%s)"
"$TINYASR_BIN" --model "$MODEL" --vad "$VAD" --lang "$LANG_CODE" \
    --beam "$BEAM" --threads "$THREADS" --timestamps "$WORK/audio.wav" \
    > "$WORK/transcript.txt" 2> "$WORK/asr.err"
PROC_TIME=$(( $(date +%s) - START_TS ))

N_FRAMES=0
if [ -n "${VIDEO:-}" ] && [ -f "$VIDEO" ]; then
    echo "extracting scene frames..."
    ffmpeg -hide_banner -loglevel error -i "$VIDEO" \
        -vf "select=gte(scene\,0.35),metadata=print:file=$WORK/frames/meta.txt,scale=640:-1,format=yuvj420p" \
        -strict unofficial -fps_mode vfr -q:v 3 "$WORK/frames/f-%03d.jpg" || true
    if [ -f "$WORK/frames/meta.txt" ]; then
        awk '/pts_time:/{split($0,a,"pts_time:"); t=a[2]+0; n++; h=int(t/3600); m=int((t%3600)/60); s=t-h*3600-m*60; if (h>0) printf "[%02d:%02d:%06.3f] frames/f-%03d.jpg\n", h, m, s, n; else printf "[%02d:%06.3f] frames/f-%03d.jpg\n", m, s, n}' \
            "$WORK/frames/meta.txt" > "$WORK/frames.txt"
        rm -f "$WORK/frames/meta.txt"
        N_FRAMES="$(wc -l < "$WORK/frames.txt" | tr -d ' ')"
        echo "reading text from frames (OCR)..."
        while read -r ts f; do
            text="$(tesseract "$WORK/$f" stdout -l "$OCR_LANG" 2>/dev/null | tr '\n' ' ' | sed 's/  */ /g; s/^ //; s/ $//')"
            printf '### %s %s\n%s\n\n' "$ts" "$f" "${text:-(no text)}"
        done < "$WORK/frames.txt" > "$WORK/frames_ocr.txt"
        mv "$WORK/frames_ocr.txt" "$WORK/frames.txt"
    fi
fi

DURATION="$(ffprobe -v error -show_entries format=duration -of csv=p=0 "$WORK/audio.wav" 2>/dev/null || echo unknown)"
{
    echo "# tinyasr-parse result"
    echo
    echo "- Source: $SRC"
    echo "- Title: $TITLE"
    echo "- Duration: ${DURATION}s"
    echo "- Language: $LANG_CODE"
    echo "- Processing time: ${PROC_TIME}s"
    echo
    echo "## Transcript"
    echo
    cat "$WORK/transcript.txt"
    echo
    echo "## Frames ($N_FRAMES)"
    echo
    cat "$WORK/frames.txt" 2>/dev/null || true
} > "$WORK/RESULT.md"

rm -f "$WORK/audio.m4a" "$WORK/audio.wav" "$WORK"/video.* "$WORK/asr.err"
echo "RESULT: $WORK/RESULT.md (frames: $N_FRAMES, asr: ${PROC_TIME}s)"
