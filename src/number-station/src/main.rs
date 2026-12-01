use std::{
    env,
    error::Error,
    fs,
    io::{self, Write},
    process, thread,
    time::Duration,
};

use rand::{seq::SliceRandom, Rng};
use serde::Deserialize;

const DEFAULT_CONFIG: &str = "number-station.toml";

#[derive(Deserialize)]
struct Config {
    code_words: Vec<String>,
    /// Share of transmissions that are numbers; the rest are code words.
    #[serde(default = "default_number_ratio")]
    number_ratio: f64,
    numbers: Range,
    interval: Interval,
}

#[derive(Deserialize)]
struct Range {
    min: u64,
    max: u64,
}

#[derive(Deserialize)]
struct Interval {
    min_seconds: u64,
    max_seconds: u64,
}

fn default_number_ratio() -> f64 {
    0.5
}

fn load_config(path: &str) -> Result<Config, Box<dyn Error>> {
    let text = fs::read_to_string(path).map_err(|e| format!("cannot read {path}: {e}"))?;
    let config: Config = toml::from_str(&text).map_err(|e| format!("invalid {path}: {e}"))?;

    if config.code_words.is_empty() {
        return Err("code_words must not be empty".into());
    }
    if !(0.0..=1.0).contains(&config.number_ratio) {
        return Err("number_ratio must be between 0.0 and 1.0".into());
    }
    if config.numbers.min > config.numbers.max {
        return Err("numbers.min must not be greater than numbers.max".into());
    }
    if config.interval.min_seconds > config.interval.max_seconds {
        return Err("interval.min_seconds must not be greater than interval.max_seconds".into());
    }
    Ok(config)
}

fn main() {
    // Config path: first argument, else number-station.toml in the current directory.
    let path = env::args().nth(1).unwrap_or_else(|| DEFAULT_CONFIG.to_string());

    let config = load_config(&path).unwrap_or_else(|e| {
        eprintln!("number-station: {e}");
        process::exit(1);
    });

    let mut rng = rand::thread_rng();
    let mut stdout = io::stdout();
    loop {
        // Each transmission is either a number or a code word, weighted by number_ratio.
        let text = if rng.gen_bool(config.number_ratio) {
            rng.gen_range(config.numbers.min..=config.numbers.max).to_string()
        } else {
            let word = config.code_words.choose(&mut rng).expect("code_words is not empty");
            word.clone()
        };

        // Overwrite the previous transmission on the same line: return to the
        // start of the line, print, and clear whatever is left of a longer one.
        let _ = write!(stdout, "\r{text}\x1b[K");
        let _ = stdout.flush();

        let secs = rng.gen_range(config.interval.min_seconds..=config.interval.max_seconds);
        thread::sleep(Duration::from_secs(secs));
    }
}

// end of file ...