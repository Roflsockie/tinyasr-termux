#!/data/data/com.termux/files/usr/bin/bash
# yt-video.sh <youtube-id|url> — разбор ролика YouTube на телефоне.
# Что делает: метаданные+главы, видео 720p, аудио 16k, транскрипт TinyASR, кадры на начало глав.
# Выход: /sdcard/Developer/YouTube/<id>/{meta.txt,chapters.txt,transcript.txt,frames/,steps.log}
set -u
SRC="${1:?укажи ссылку или id}"
ID="$(printf "%s" "$SRC" | sed -n 's/.*[?&]v=\([A-Za-z0-9_-]*\).*/\1/p;s#.*youtu.be/\([A-Za-z0-9_-]*\).*#\1#p' | head -1)"
[ -n "$ID" ] || ID="$SRC"
OUT="/sdcard/Developer/YouTube/$ID"
H="$HOME"; M="$H/.cache/tinyasr-models"; T="$H/.cache/tinyasr-target/release/tinyasr"
mkdir -p "$OUT/frames"; cd "$OUT" || exit 1
st() { echo "$(date +%H:%M:%S) $*" >> "$OUT/steps.log"; }
st "start $ID $SRC"
yt-dlp --skip-download --print "%(title)s|||%(duration)s|||%(uploader)s" "https://youtu.be/$ID" > meta.txt 2>>steps.log
yt-dlp --skip-download --print "%(chapters)j" "https://youtu.be/$ID" > chapters.json 2>>steps.log
python3 - <<'PY' > chapters.txt 2>/dev/null
import json
try:
    d=json.load(open("chapters.json"))
    for i,c in enumerate(d or [],1):
        s=int(c["start_time"]); print(f"{s}\t{i}\t{c['title']}")
except Exception:
    pass
PY
st "meta ok: chapters $(wc -l < chapters.txt)"
if [ ! -f video.mp4 ]; then
  yt-dlp -f "bv*[height<=720][ext=mp4]+ba[ext=m4a]/b[height<=720]" --merge-output-format mp4 -o video.mp4 "https://youtu.be/$ID" > ytdlp.log 2>&1
fi
st "video $(du -m video.mp4 2>/dev/null | cut -f1)MB"
if [ ! -s audio.wav ]; then ffmpeg -hide_banner -loglevel error -y -i video.mp4 -vn -ac 1 -ar 16000 audio.wav; fi
st "wav ok"
if [ ! -s transcript.txt ]; then
  "$T" --model "$M/en-ru-uk.tzf" --vad "$M/silero_vad.onnx" --lang "${LANG_CODE:-en}" --timestamps --threads 4 audio.wav > transcript.txt 2> tinyasr.log
fi
st "transcript $(wc -l < transcript.txt) lines"
if [ -s chapters.txt ]; then
  n=0
  while IFS=$'\t' read -r t idx title; do
    n=$((n+1)); s=$((t+15))
    ffmpeg -hide_banner -loglevel error -y -ss "$s" -i video.mp4 -frames:v 1 -q:v 2 "frames/ch$(printf %02d $n)_${s}s.jpg"
  done < chapters.txt
  st "frames $(ls frames | wc -l)"
fi
st "done"
echo "готово: $OUT"
