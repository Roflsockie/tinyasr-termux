#!/data/data/com.termux/files/usr/bin/bash
# video-parse.sh — универсальный разбор любого видео (ссылка или файл, любой формат).
# Главы из описания используются, если есть; иначе сегменты строятся из транскрипта;
# если речи нет — по времени. Кадр на каждый сегмент.
# Использование: video-parse.sh "<ссылка|файл>" [папка]
# env: LANG_CODE=en|ru|uk (по умолчанию en), SEG=60 (длина сегмента, сек), MAXH=720
set -u
SRC="${1:?укажи ссылку или видеофайл}"
OUT="${2:-/sdcard/Developer/VideoParse/$(date +%Y%m%d-%H%M%S)}"
H="$HOME"; M="$H/.cache/tinyasr-models"; T="$H/.cache/tinyasr-target/release/tinyasr"
LANG_CODE="${LANG_CODE:-en}"; SEG="${SEG:-60}"; MAXH="${MAXH:-720}"
mkdir -p "$OUT/frames"; cd "$OUT" || exit 1
st() { echo "$(date +%H:%M:%S) $*" >> "$OUT/steps.log"; }
st "start $SRC"

if [ "${SRC#http}" != "$SRC" ]; then
  yt-dlp --skip-download --print "%(title)s|||%(duration)s|||%(uploader)s" "$SRC" > meta.txt 2>>steps.log
  yt-dlp --skip-download --print "%(chapters)j" "$SRC" > chapters.json 2>>steps.log
  if ! ls video.* >/dev/null 2>&1; then
    yt-dlp -f "bv*[height<=${MAXH}]+ba/b[height<=${MAXH}]/b" --merge-output-format mp4 -o "video.%(ext)s" "$SRC" > ytdlp.log 2>&1
  fi
  VIDEO=$(ls video.* 2>/dev/null | grep -v '\.part$' | head -1)
else
  VIDEO="$SRC"
  ffprobe -v error -show_entries format=duration:format_tags=title -of default=nw=1 "$VIDEO" > meta.txt 2>>steps.log
fi
if [ -z "${VIDEO:-}" ] || [ ! -f "$VIDEO" ]; then st "fail: видео не получено"; echo "видео не получено, см. $OUT/log"; exit 1; fi
st "video ok: $(du -m "$VIDEO" 2>/dev/null | cut -f1)MB"

if [ ! -s transcript.txt ]; then
  ffmpeg -hide_banner -loglevel error -y -i "$VIDEO" -vn -ac 1 -ar 16000 audio.wav || { st "fail: wav"; exit 1; }
  "$T" --model "$M/en-ru-uk.tzf" --vad "$M/silero_vad.onnx" --lang "$LANG_CODE" --timestamps --threads 4 audio.wav > transcript.txt 2> tinyasr.log
fi
st "transcript $(wc -l < transcript.txt) lines"

python3 - "$OUT" "$SEG" "$VIDEO" <<'PY'
import json, re, subprocess, sys
out, seg, video = sys.argv[1], float(sys.argv[2]), sys.argv[3]
segs = []
try:
    ch = json.load(open(out + "/chapters.json"))
    if ch:
        for c in ch:
            segs.append((float(c["start_time"]), float(c["end_time"]), c["title"].strip()))
except Exception:
    pass
if not segs:
    lines = []
    for ln in open(out + "/transcript.txt", encoding="utf-8", errors="replace"):
        m = re.match(r"\[(\d+):(\d+(?:\.\d+)?)\s*-->\s*(\d+):(\d+(?:\.\d+)?)\]\s*(.*)", ln.strip())
        if m:
            a = int(m.group(1)) * 60 + float(m.group(2))
            b = int(m.group(3)) * 60 + float(m.group(4))
            lines.append((a, b, m.group(5).strip()))
    if lines:
        start = lines[0][0]; end = lines[0][1]; cnt = 0
        for a, b, tx in lines:
            if a - start >= seg and cnt > 0:
                segs.append((start, end, "part %d" % (len(segs) + 1)))
                start = a; cnt = 0
            end = b; cnt += 1
        segs.append((start, end, "part %d" % (len(segs) + 1)))
if not segs:
    try:
        d = float(subprocess.run(["ffprobe", "-v", "error", "-show_entries", "format=duration", "-of", "csv=p=0", video], capture_output=True, text=True).stdout.strip())
    except Exception:
        d = 0.0
    t = 0.0
    while t < d:
        segs.append((t, min(t + seg, d), "part %d" % (len(segs) + 1)))
        t += seg
json.dump(segs, open(out + "/segments.json", "w"), ensure_ascii=False)
print(len(segs))
PY
st "segments: $(python3 -c "import json;print(len(json.load(open('$OUT/segments.json'))))" 2>/dev/null)"

python3 - "$OUT" "$VIDEO" <<'PY'
import json, os, re, subprocess, sys
out, video = sys.argv[1], sys.argv[2]
segs = json.load(open(out + "/segments.json"))
lines = []
for ln in open(out + "/transcript.txt", encoding="utf-8", errors="replace"):
    m = re.match(r"\[(\d+):(\d+(?:\.\d+)?)\s*-->\s*(\d+):(\d+(?:\.\d+)?)\]\s*(.*)", ln.strip())
    if m:
        a = int(m.group(1)) * 60 + float(m.group(2))
        b = int(m.group(3)) * 60 + float(m.group(4))
        lines.append((a, b, m.group(5).strip()))
meta = open(out + "/meta.txt", encoding="utf-8", errors="replace").read().strip() if os.path.exists(out + "/meta.txt") else ""
md = ["# Разбор видео", "", "Источник: `%s`" % os.path.basename(video), "", meta, ""]
for i, (a, b, title) in enumerate(segs, 1):
    t = min(a + 2, max(a, b - 1))
    f = "frames/seg%02d_%04ds.jpg" % (i, int(t))
    subprocess.run(["ffmpeg", "-hide_banner", "-loglevel", "error", "-y", "-ss", "%.1f" % t, "-i", video, "-frames:v", "1", "-q:v", "2", os.path.join(out, f)], stderr=subprocess.DEVNULL)
    md.append("## %d. %s — [%02d:%02d–%02d:%02d]" % (i, title, int(a)//60, int(a)%60, int(b)//60, int(b)%60))
    md.append("")
    md.append("Кадр: `%s`" % f)
    md.append("")
    got = False
    for x, y, tx in lines:
        if a - 0.5 <= x < b - 0.5:
            md.append("- [%02d:%02d] %s" % (int(x)//60, int(x)%60, tx)); got = True
    if not got:
        md.append("(речи в этом куске нет)")
    md.append("")
open(out + "/report.md", "w", encoding="utf-8").write("\n".join(md) + "\n")
print("report ok")
PY
st "report ok"
echo "готово: $OUT/report.md"
