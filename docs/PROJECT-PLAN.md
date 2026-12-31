# План проекта: TinyASR под Termux

## Цель
CLI-бинарь на Rust для Termux: читает аудиофайл и печатает текст. Без python и браузера, офлайн.

## Среда (проверено 31.12.2026)
aarch64, 6 ядер, 24 ГБ свободно. Стоят rustc 1.100.0, cargo 1.100.0, git, clang, gcc. CPU: asimddp (dotprod), NEON; i8mm нет.

## Факты репозитория
- `Cargo.toml`: tinyasr 0.1.0, edition 2024, ноль зависимостей, фичи std и c-api, только lib.
- Модели в репо: `models/en-ru-uk.tzf.gz`, `models/silero_vad.onnx.gz`, `models/tinylid.bin.gz`, другие `models/*.tzf.gz`.
- API: `Models::load_file(asr, vad)`, `Transcription::new(&models, lang, beam)`, `push(&pcm f32)`, `finish()`, итератор `Vec<Word>`; `Word { text, start, end, join }`.
- Тестовый звук на телефоне: `/sdcard/Developer/yt-tmp2/r9tQdoU5Frk.m4a` (15 мин, английский).

## Этапы
1. Доки и конфиг проекта: `AGENTS.md`, `LESSONS.md`, `docs/PROJECT-PLAN.md` — сделано 31.12.2026.
2. Проверка среды: версии, `cargo build --release --lib`, время и ошибки.
3. CLI `src/bin/tinyasr.rs`: WAV PCM16 16кГц моно, вывод текста, `--help`, без новых зависимостей.
4. Тест на ролике: gunzip моделей, ffmpeg в WAV, запуск, время и качество.
5. `README-TERMUX.md`: установка, сборка, запуск, ограничения.

## Полная задача
`/sdcard/Developer/TINYASR-TERMUX-TASK.md` на телефоне Ogi.
