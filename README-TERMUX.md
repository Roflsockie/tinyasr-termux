# TinyASR on Termux (Android)

A native Rust command-line tool that transcribes an audio file on an Android phone,
offline, with no Python and no browser. This is the Termux build of the
`tinyasr` library.

## What you need

- Termux on Android (aarch64). Tested on POCO X3 Pro, Android 11, 6 cores.
- Rust toolchain: `rustc` and `cargo` 1.100.0 or newer.
- `ffmpeg` (to convert audio to 16 kHz mono PCM WAV).
- `git`, `clang` (already present in Termux).

No `pkg install` is needed beyond what is already installed; the library has zero
dependencies.

## Clone

```sh
git clone https://github.com/Roflsockie/tinyasr-termux.git
cd tinyasr-termux
```

## Build

`/sdcard` is mounted `noexec` on Android, so the binary cannot run from the
project folder. Build with a target directory on an exec-capable filesystem
(such as `$HOME`):

```sh
CARGO_TARGET_DIR=$HOME/.cache/tinyasr-target cargo build --release --bin tinyasr
```

The binary is then at `$HOME/.cache/tinyasr-target/release/tinyasr`.

If you build with the default target dir, `cargo build --release --bin tinyasr`
still succeeds and writes `target/release/tinyasr`, but running it in place fails
with "Permission denied" (exit 126) because of the `noexec` mount. Copy or move
the binary to `$HOME` to run it.

## Models

Models ship gzipped in `models/`. Gunzip them once:

```sh
mkdir -p "$HOME/tinyasr-models"
gunzip -c models/en-ru-uk.tzf.gz > "$HOME/tinyasr-models/en-ru-uk.tzf"
gunzip -c models/silero_vad.onnx.gz > "$HOME/tinyasr-models/silero_vad.onnx"
```

## Prepare audio

Convert any input audio to 16 kHz mono 16-bit PCM WAV:

```sh
ffmpeg -y -i input.m4a -ac 1 -ar 16000 -c:a pcm_s16le output.wav
```

The WAV must be PCM 16-bit, 16 kHz, mono. Other formats print a clear error
and exit with code 2.

## Run

```sh
tinyasr --model <file.tzf> --vad <silero_vad.onnx> --lang en \
        [--beam 4] [--threads N] [--timestamps] <audio.wav>
```

`--help` prints usage and exits 0.

Example with timestamps:

```sh
$HOME/.cache/tinyasr-target/release/tinyasr \
  --model "$HOME/tinyasr-models/en-ru-uk.tzf" \
  --vad "$HOME/tinyasr-models/silero_vad.onnx" \
  --lang en --threads 4 --timestamps \
  /sdcard/Developer/yt-tmp2/r9.wav > transcript.txt
```

`--help` prints usage and exits 0.

## Measured speed

On POCO X3 Pro (aarch64, 4 threads): 46 s wall time for 15 minutes of English
audio, about 19.6x realtime. Transcript: 68 lines.

## Known limits

- CPU has no `i8mm` flag (dotprod/NEON path is used instead).
- Audio must be 16 kHz mono 16-bit PCM WAV; no resampling is done by the tool.
- The binary cannot run from `/sdcard` because of the `noexec` mount; use
  `CARGO_TARGET_DIR` or copy the binary to `$HOME`.
- Only one language is passed per run (`--lang`).
- The `--timestamps` flag prints `[MM:SS.mmm --> MM:SS.mmm]` before each sentence
  with start and end times from the word array.

## tinyasr-parse: transcript with slide frames

A bash script (`scripts/tinyasr-parse.sh`) that wraps yt-dlp, ffmpeg, crv and
tinyasr to produce a markdown RESULT.md with slide-level timing.

### Quick usage

```sh
tinyasr-parse <url-or-file> [--lang en] [--threads 4] [--beam 4]
```

- If the argument is a YouTube URL, the script downloads the video with yt-dlp,
  extracts audio, converts it to 16 kHz mono WAV, runs crv to produce slide
  frames (image + timestamps per frame), then runs tinyasr with `--timestamps`
  to transcribe the audio. The RESULT.md file contains a list of slides, each
  with the frame image, the relative time interval, and the transcript sentences
  that fall inside that interval.

- If the argument is a local file (audio or video), the script converts the audio
  and runs crv; crv may not produce frames for audio‑only files, in which case
  RESULT.md contains the full transcript with a note that no slide frames were
  available.

Example:

```sh
tinyasr-parse https://www.youtube.com/watch?v=i29N3HB_o4Q --lang en --threads 4
```

The output `RESULT.md` in `$HOME/.cache/tinyasr-parse/<video-id>/` contains
sections:

- **Source / Title / Duration / Model / Threads / Beam / Language / Processing time**
- **Slides** (if crv returned frame timestamps) – each slide shows the frame
  file and the transcript sentences whose timestamps lie within the slide’s
  time interval.
- **Frames** – a note when crv could not return frame timestamps (e.g. audio‑only
  source), followed by the full transcript.

### Dependencies

- `yt-dlp` – to download YouTube video/audio.
- `crv` – claude-real-video for scene‑aware frame extraction (requires a video
  source; audio‑only files will not produce frames).
- `tinyasr` – the Rust CLI built above.

