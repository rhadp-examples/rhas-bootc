# number-station

A small demo app that prints either a random number or a random code word to
stdout (even odds), then waits a random number of seconds, forever (stop it
with Ctrl-C):

```
48213
DELTA
907
ALPHA
```

## Build

From the repository root:

```sh
make number-station   # builds bin/number-station
```

## Run

```sh
bin/number-station                    # reads ./number-station.toml
bin/number-station path/to/config.toml
```

## Configuration

See [`number-station.toml`](number-station.toml) for a sample. All ranges are
inclusive; `code_words` must not be empty.

| Key | Meaning |
|---|---|
| `code_words` | Words to pick from |
| `numbers.min`, `numbers.max` | Range of the printed number |
| `interval.min_seconds`, `interval.max_seconds` | Range of the pause between lines |
