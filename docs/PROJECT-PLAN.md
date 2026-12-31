# Project Plan: TinyASR CLI for Termux

## Goal

A native Rust command-line tool that transcribes an audio file on a phone (Termux, Android), offline, with no Python and no browser.

## Repository

- Fork: `Roflsockie/tinyasr-termux` (fork of `dkaraush/tinyasr`, Apache 2.0)
- Branch: `main`
- Working folder: `/data/data/com.termux/files/home/tinyasr-termux` (clone to `/storage/emulated/0/Developer/tinyasr-termux` timed out; using `$HOME`, per task note)
- Crate: `tinyasr`, version 0.1.0, edition 2024, zero dependencies

## Environment facts

- Toolchain: `rustc 1.100.0`, `cargo 1.100.0`, `git`, `clang`, `gcc` installed in Termux. No `pkg install` unless a build fails.
- CPU: aarch64, 6 cores. Flags: `asimddp` (dotprod), NEON. `i8mm` is NOT present.
- Library API used:
  - `tinyasr::Models::load_file(asr_path, vad_path) -> Result<Models, &'static str>` (asr = uncompressed `.tzf`, vad = uncompressed `silero_vad.onnx`).
  - `Models::set_threads(&mut self, n: usize)`, `Models::langs(&self) -> Vec<&str>`.
  - `tinyasr::Transcription::new(&models, lang, beam) -> Result<Transcription, String>`, then `push(&mut self, pcm: &[f32])` (16 kHz mono, samples in -1..1), `finish(&mut self)`, and iterate: `Iterator<Item = Vec<Word>>`.
  - `tinyasr::Word { text: String, start: f32, end: f32, join: bool }`.
- Audio for test: `/sdcard/Developer/yt-tmp2/r9tQdoU5Frk.m4a` (15 min English talk). `ffmpeg` is installed in Termux.
- Models in repo, gzipped: `models/en-ru-uk.tzf.gz`, `models/silero_vad.onnx.gz`, `models/tinylid.bin.gz`, plus other `models/*.tzf.gz`.

## Stages

1. Docs and project config (docs only, no code) — DONE in this commit.
2. Environment check (no repo changes): toolchain versions, CPU flags, `cargo build --release --lib`.
3. CLI binary: add `src/bin/tinyasr.rs`, WAV PCM16 16 kHz mono parser, transcription, `--help`. Commit `feat: add tinyasr CLI for Termux`.
4. Test on the YouTube audio: gunzip models, ffmpeg to WAV, run CLI, report wall time, x realtime, first/last lines, word count.
5. README for Termux: `README-TERMUX.md`.

## What is done

- Stage 1: cloned fork into `$HOME/tinyasr-termux`; created `AGENTS.md`, `LESSONS.md`, `docs/PROJECT-PLAN.md`.
## 31.12.2026 23:30: статус tinyasr-parse (финальный тест JRjPBrET2ZA)
- Работает надёжно: скачивание yt-dlp, TinyASR --timestamps, OCR tesseract (eng+rus). Проверено на 50sh9BxlZjM: 82 кадра, 104 строки, ~3,5 мин.
- Не работает: на финальном ролике JRjPBrET2ZA (AV1 720p, 603 с) кадры ffmpeg scene>=0.35 дали 0 файлов, ошибок нет. Транскрипт и OCR по 0 кадрам есть, только аудио-разбор.
- Правка: в ffmpeg добавлены format=yuvj420p и -strict unofficial (ошибка mjpeg non full-range), но 0 кадров осталось. Причина не выяснена (AV1/сцена/порог?).
- Варианты решения: 1) понизить порог scene до 0.2 и проверить счёт кадров; 2) добавить fallback при 0 кадрах: fps=1/15 (кадр каждые 15 с) через metadata=print; 3) проверить scene-фильтр на AV1 отдельным ffmpeg прогоном с showinfo; 4) при необходимости заменить на готовый инструмент (watch-video keyframes/ffmpeg).
- Тест после правки: JRjPBrET2ZA, ждём >0 кадров, OCR, RESULT.md.
