use std::{env, error::Error, fs, process, thread, time::Duration};

use rand::{seq::SliceRandom, Rng};
use serde::Deserialize;

const DEFAULT_CONFIG: &str = "number-station.toml";

#[derive(Deserialize)]
struct Config {
    code_words: Vec<String>,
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

fn load_config(path: &str) -> Result<Config, Box<dyn Error>> {
    let text = fs::read_to_string(path).map_err(|e| format!("cannot read {path}: {e}"))?;
    let config: Config = toml::from_str(&text).map_err(|e| format!("invalid {path}: {e}"))?;

    if config.code_words.is_empty() {
        return Err("code_words must not be empty".into());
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
    loop {
        // Each line is either a number or a code word, with even odds.
        if rng.gen_bool(0.5) {
            println!("{}", rng.gen_range(config.numbers.min..=config.numbers.max));
        } else {
            let word = config.code_words.choose(&mut rng).expect("code_words is not empty");
            println!("{word}");
        }

        let secs = rng.gen_range(config.interval.min_seconds..=config.interval.max_seconds);
        thread::sleep(Duration::from_secs(secs));
    }
}
