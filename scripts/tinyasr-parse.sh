#!/usr/bin/env bash
# tinyasr-parse: transcribe audio/video with slide frames via crv.
set -u

SRC="${1:-}"
if [ -z "$SRC" ]; then
    echo "Usage: tinyasr-parse <url|file> [--lang LANG] [--threads N] [--beam N]" >&2
    exit 2
fi
shift || true

LANG_CODE="en"
THREADS="4"
BEAM="4"
while [ $# -gt 0 ]; do
    case "$1" in
        --lang) LANG_CODE="$2"; shift 2 ;;
        --threads) THREADS="$2"; shift 2 ;;
        --beam) BEAM="$2"; shift 2 ;;
        *) echo "unknown option: $1" >&2; exit 2 ;;
    esac
done

TINYASR_BIN="${TINYASR_BIN:-$HOME/.cache/tinyasr-target/release/tinyasr}"
MODEL="${MODEL:-$HOME/.cache/tinyasr-models/en-ru-uk.tzf}"
VAD="${VAD:-$HOME/.cache/tinyasr-models/silero_vad.onnx}"

if [ ! -x "$TINYASR_BIN" ]; then
    echo "error: tinyasr binary not found: $TINYASR_BIN" >&2; exit 1
fi
if [ ! -f "$MODEL" ] || [ ! -f "$VAD" ]; then
    echo "error: model or vad not found (MODEL=$MODEL VAD=$VAD)" >&2; exit 1
fi

# Determine id and source type
case "$SRC" in
    http://*|https://*)
        IS_URL=1
        ID="$(yt-dlp --get-id "$SRC" 2>/dev/null)"
        [ -z "$ID" ] && ID="url-$(date +%s)"
        ;;
    *)
        IS_URL=0
        ID="$(basename "$SRC" | sed 's/[^A-Za-z0-9._-]/_/g')"
        ;;
esac

WORK="$HOME/.cache/tinyasr-parse/$ID"
mkdir -p "$WORK"
echo "work dir: $WORK"

# Prepare audio for tinyasr
AUDIO_WAV="$WORK/audio.wav"
if [ "$IS_URL" = "1" ]; then
    echo "downloading audio..."
    yt-dlp -x --audio-format m4a -o "$WORK/audio.%(ext)s" "$SRC" >/dev/null 2>"$WORK/yt-dlp.log" || true
    SRC_AUDIO="$(ls "$WORK"/audio.* 2>/dev/null | grep -v '\.wav$' | head -1)"
    if [ -z "$SRC_AUDIO" ]; then echo "error: audio download failed" >&2; exit 1; fi
else
    SRC_AUDIO="$SRC"
fi
echo "converting audio to 16 kHz mono wav..."
ffmpeg -y -i "$SRC_AUDIO" -ac 1 -ar 16000 -c:a pcm_s16le "$AUDIO_WAV" >/dev/null 2>"$WORK/ffmpeg.log" || {
    echo "error: ffmpeg conversion failed" >&2; exit 1
}

# crv for slide frames (best-effort; may fail for audio-only)
CRV_OUT="$WORK/crv"
VIDEO_SRC=""
if [ "$IS_URL" = "1" ]; then
    echo "downloading video..."
    yt-dlp -f "bestvideo[height<=720]+bestaudio/best[height<=720]" -o "$WORK/video.%(ext)s" "$SRC" \
        >/dev/null 2>"$WORK/video.log" || true
    VIDEO_SRC="$(ls "$WORK"/video.* 2>/dev/null | grep -v '\.log$' | head -1)"
else
    VIDEO_SRC="$SRC"
fi
if [ -n "$VIDEO_SRC" ] && [ -f "$VIDEO_SRC" ]; then
    mkdir -p "$CRV_OUT"
    echo "running crv..."
    crv "$VIDEO_SRC" -o "$CRV_OUT" --no-transcribe --scene 0.3 --max-frames 40 --fps-floor 3 --overwrite \
        >"$WORK/crv.log" 2>&1 || true
else
    echo "no video, skipping crv"
fi

# duration and title
if [ "$IS_URL" = "1" ]; then
    TITLE="$(yt-dlp --get-title "$SRC" 2>/dev/null)"
else
    TITLE="$(basename "$SRC")"
fi
DURATION="$(ffprobe -v error -show_entries format=duration -of csv=p=0 "$AUDIO_WAV" 2>/dev/null)"
DURATION="${DURATION:-unknown}"

# transcription with timestamps
echo "transcribing..."
START_TS="$(date +%s)"
"$TINYASR_BIN" --model "$MODEL" --vad "$VAD" --lang "$LANG_CODE" \
    --beam "$BEAM" --threads "$THREADS" --timestamps "$AUDIO_WAV" \
    >"$WORK/transcript.txt" 2>"$WORK/asr.err"
ASR_EXIT=$?
END_TS="$(date +%s)"
PROC_TIME=$((END_TS - START_TS))

if [ $ASR_EXIT -ne 0 ]; then
    echo "error: tinyasr failed:" >&2
    cat "$WORK/asr.err" >&2; exit 1
fi

RESULT="$WORK/RESULT.md"

# helper: convert MM:SS.mmm to seconds
to_sec() {
    awk -v ts="$1" 'BEGIN{
        n=split(ts,a,":"); 
        if (n==2) print a[1]*60 + a[2];
        else if (n==3) print a[1]*3600 + a[2]*60 + a[3];
        else print 0;
    }'
}

{
    echo "# tinyasr-parse result"
    echo
    echo "- Source: $SRC"
    echo "- Title: ${TITLE:-unknown}"
    echo "- Duration: ${DURATION}s"
    echo "- Model: $(basename "$MODEL")"
    echo "- Threads: $THREADS"
    echo "- Beam: $BEAM"
    echo "- Language: $LANG_CODE"
    echo "- Processing time: ${PROC_TIME}s"
    echo
} > "$RESULT"

# parse crv frames if available
FRAMES_JSON="$CRV_OUT/frames.json"
if [ -f "$FRAMES_JSON" ] && [ -s "$FRAMES_JSON" ]; then
    # extract files and timestamps
    mapfile -t FRAME_FILES < <(grep -o '"file": "[^"]*"' "$FRAMES_JSON" | sed 's/.*"file": "//;s/"$//')
    mapfile -t FRAME_TIMES < <(grep -o '"timestamp_sec": [0-9.]*' "$FRAMES_JSON" | awk '{print $2}')
    mapfile -t FRAME_TSSTR < <(grep -o '"timestamp": "[^"]*"' "$FRAMES_JSON" | sed 's/.*"timestamp": "//;s/"$//')
    N=${#FRAME_FILES[@]}
    echo "## Slides ($N)" >> "$RESULT"
    echo >> "$RESULT"
    mapfile -t T_LINES < "$WORK/transcript.txt"
    for ((i=0;i<N;i++)); do
        f="${FRAME_FILES[$i]}"
        t0="${FRAME_TIMES[$i]}"
        ts="${FRAME_TSSTR[$i]}"
        if (( i+1 < N )); then t1="${FRAME_TIMES[$((i+1))]}"; else t1="999999"; fi
        echo "### Slide $((i+1)) — $ts" >> "$RESULT"
        echo "Frame: crv/frames/$f" >> "$RESULT"
        echo "Transcript:" >> "$RESULT"
        any=0
        for line in "${T_LINES[@]}"; do
            start="$(printf '%s' "$line" | sed -n 's/^\[\([0-9:.]*\) --> .*/\1/p')"
            [ -z "$start" ] && continue
            sec="$(to_sec "$start")"
            ok="$(awk -v s="$sec" -v a="$t0" -v b="$t1" 'BEGIN{ if (s+0 >= a+0 && s+0 < b+0) print 1; else print 0 }')"
            if [ "$ok" = "1" ]; then
                text="${line#*] }"
                echo "- $text" >> "$RESULT"
                any=1
            fi
        done
        if [ "$any" = "0" ]; then echo "(no transcript in this interval)" >> "$RESULT"; fi
        echo >> "$RESULT"
    done
else
    echo "## Frames" >> "$RESULT"
    echo >> "$RESULT"
    echo "crv did not return frame timestamps (exit code ${CRV_EXIT:-unknown}). No slide frames available." >> "$RESULT"
    if [ -f "$WORK/crv.log" ]; then echo "See $WORK/crv.log for details." >> "$RESULT"; fi
    echo >> "$RESULT"
    echo "## Transcript" >> "$RESULT"
    echo >> "$RESULT"
    cat "$WORK/transcript.txt" >> "$RESULT"
fi

echo "RESULT: $RESULT"
echo "files:"
find "$WORK" -maxdepth 2 -type f | sort
