use std::process::exit;

const USAGE: &str = "Usage: tinyasr --model <file.tzf> --vad <silero_vad.onnx> --lang <code> [--beam N] [--threads N] [--timestamps] <audio.wav>\n\nOptions:\n  --model <file.tzf>   Recognizer model (.tzf, uncompressed).\n  --vad <file.onnx>    Silero VAD model (silero_vad.onnx).\n  --lang <code>        Language code, e.g. en.\n  --beam N             Beam width (default 4; 1 = greedy).\n  --threads N          Worker threads (default 1).\n  --timestamps         Print [MM:SS.mmm --> MM:SS.mmm] before each sentence.\n  --help               Print this help and exit.\n";

struct WavErr {
    code: i32,
    msg: String,
}

fn fail(e: WavErr) -> ! {
    eprintln!("error: {}", e.msg);
    exit(e.code);
}

fn parse_args() -> (String, String, String, usize, usize, bool, String) {
    let args: Vec<String> = std::env::args().collect();
    let mut model = None;
    let mut vad = None;
    let mut lang = None;
    let mut beam: usize = 4;
    let mut threads: usize = 1;
    let mut audio = None;
    let mut timestamps = false;
    let mut i = 1;
    while i < args.len() {
        match args[i].as_str() {
            "--help" | "-h" => {
                print!("{}", USAGE);
                exit(0);
            }
            "--model" => {
                i += 1;
                if i >= args.len() { eprintln!("error: --model needs a value"); exit(2); }
                model = Some(args[i].clone());
            }
            "--vad" => {
                i += 1;
                if i >= args.len() { eprintln!("error: --vad needs a value"); exit(2); }
                vad = Some(args[i].clone());
            }
            "--lang" => {
                i += 1;
                if i >= args.len() { eprintln!("error: --lang needs a value"); exit(2); }
                lang = Some(args[i].clone());
            }
            "--beam" => {
                i += 1;
                if i >= args.len() { eprintln!("error: --beam needs a value"); exit(2); }
                beam = args[i].parse().unwrap_or_else(|_| { eprintln!("error: bad --beam value"); exit(2); });
            }
            "--threads" => {
                i += 1;
                if i >= args.len() { eprintln!("error: --threads needs a value"); exit(2); }
                threads = args[i].parse().unwrap_or_else(|_| { eprintln!("error: bad --threads value"); exit(2); });
            }
            "--timestamps" => {
                timestamps = true;
            }
            s if s.starts_with("--model=") => model = Some(s["--model=".len()..].to_string()),
            s if s.starts_with("--vad=") => vad = Some(s["--vad=".len()..].to_string()),
            s if s.starts_with("--lang=") => lang = Some(s["--lang=".len()..].to_string()),
            s if s.starts_with("--beam=") => beam = s["--beam=".len()..].parse().unwrap_or_else(|_| { eprintln!("error: bad --beam value"); exit(2); }),
            s if s.starts_with("--threads=") => threads = s["--threads=".len()..].parse().unwrap_or_else(|_| { eprintln!("error: bad --threads value"); exit(2); }),
            s if s == "--timestamps" => timestamps = true,
            s if s.starts_with('-') => {
                eprintln!("error: unknown option {}", s);
                exit(2);
            }
            other => {
                if audio.is_some() {
                    eprintln!("error: unexpected extra argument {}", other);
                    exit(2);
                }
                audio = Some(other.to_string());
            }
        }
        i += 1;
    }
    let model = model.unwrap_or_else(|| { eprintln!("error: --model is required"); exit(2); });
    let vad = vad.unwrap_or_else(|| { eprintln!("error: --vad is required"); exit(2); });
    let lang = lang.unwrap_or_else(|| { eprintln!("error: --lang is required"); exit(2); });
    let audio = audio.unwrap_or_else(|| { eprintln!("error: audio.wav is required"); exit(2); });
    (model, vad, lang, beam.max(1), threads.max(1), timestamps, audio)
}

fn read_wav(path: &str) -> Result<Vec<f32>, WavErr> {
    let bytes = std::fs::read(path).map_err(|e| WavErr { code: 1, msg: format!("cannot read {}: {}", path, e) })?;
    if bytes.len() < 12 || &bytes[0..4] != b"RIFF" || &bytes[8..12] != b"WAVE" {
        return Err(WavErr { code: 2, msg: format!("{}: not a RIFF/WAVE file", path) });
    }
    let mut i = 12;
    let mut channels: u16 = 0;
    let mut bits: u16 = 0;
    let mut sample_rate: u32 = 0;
    let mut audio_format: u16 = 0;
    let mut fmt_seen = false;
    let mut data: Option<&[u8]> = None;
    while i + 8 <= bytes.len() {
        let id = &bytes[i..i + 4];
        let size = u32::from_le_bytes(bytes[i + 4..i + 8].try_into().unwrap()) as usize;
        let chunk_start = i + 8;
        let chunk_end = chunk_start + size;
        if chunk_end > bytes.len() {
            return Err(WavErr { code: 2, msg: format!("{}: truncated WAV chunk", path) });
        }
        if id == b"fmt " {
            if size < 16 {
                return Err(WavErr { code: 2, msg: format!("{}: bad fmt chunk", path) });
            }
            audio_format = u16::from_le_bytes(bytes[chunk_start..chunk_start + 2].try_into().unwrap());
            channels = u16::from_le_bytes(bytes[chunk_start + 2..chunk_start + 4].try_into().unwrap());
            sample_rate = u32::from_le_bytes(bytes[chunk_start + 4..chunk_start + 8].try_into().unwrap());
            bits = u16::from_le_bytes(bytes[chunk_start + 14..chunk_start + 16].try_into().unwrap());
            fmt_seen = true;
        } else if id == b"data" {
            data = Some(&bytes[chunk_start..chunk_end]);
        }
        i = chunk_end;
        if size % 2 == 1 { i += 1; }
    }
    if !fmt_seen {
        return Err(WavErr { code: 2, msg: format!("{}: missing fmt chunk", path) });
    }
    let data = data.ok_or_else(|| WavErr { code: 2, msg: format!("{}: missing data chunk", path) })?;
    if audio_format != 1 {
        return Err(WavErr { code: 2, msg: format!("{}: not PCM (format {})", path, audio_format) });
    }
    if bits != 16 {
        return Err(WavErr { code: 2, msg: format!("{}: not 16-bit PCM ({} bits)", path, bits) });
    }
    if channels != 1 {
        return Err(WavErr { code: 2, msg: format!("{}: not mono ({} channels)", path, channels) });
    }
    if sample_rate != 16000 {
        return Err(WavErr { code: 2, msg: format!("{}: not 16 kHz ({} Hz)", path, sample_rate) });
    }
    let n = data.len() / 2;
    let mut out = Vec::with_capacity(n);
    for k in 0..n {
        let v = i16::from_le_bytes(data[2 * k..2 * k + 2].try_into().unwrap());
        out.push(v as f32 / 32768.0);
    }
    Ok(out)
}

fn fmt_time(sec: f32) -> String {
    let total_ms = (sec * 1000.0).round() as i64;
    let ms = total_ms.rem_euclid(1000);
    let total_s = total_ms.div_euclid(1000);
    let s = total_s.rem_euclid(60);
    let m = total_s / 60;
    format!("{:02}:{:02}.{:03}", m, s, ms)
}

fn main() {
    let (model_path, vad_path, lang, beam, threads, timestamps, audio_path) = parse_args();

    let mut models = match tinyasr::Models::load_file(&model_path, &vad_path) {
        Ok(m) => m,
        Err(e) => {
            eprintln!("error: failed to load models: {}", e);
            exit(1);
        }
    };
    if threads > 1 {
        models.set_threads(threads);
    }

    let pcm = match read_wav(&audio_path) {
        Ok(v) => v,
        Err(e) => fail(e),
    };

    let mut t = match tinyasr::Transcription::new(&models, &lang, beam) {
        Ok(t) => t,
        Err(e) => {
            eprintln!("error: {}", e);
            exit(1);
        }
    };

    t.push(&pcm);
    t.finish();

    for words in t {
        let mut line = String::new();
        for w in &words {
            if !line.is_empty() && !w.join {
                line.push(' ');
            }
            line.push_str(&w.text);
        }
        if timestamps && !words.is_empty() {
            let start = words.first().unwrap().start;
            let end = words.last().unwrap().end;
            println!("[{} --> {}] {}", fmt_time(start), fmt_time(end), line);
        } else {
            println!("{}", line);
        }
    }
}
