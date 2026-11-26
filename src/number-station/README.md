# number-station

A small demo app that prints either a random number or a random code word to
stdout (in a configurable ratio), then waits a random number of seconds,
forever (stop it with Ctrl-C):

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

## Container image

The [`Containerfile`](Containerfile) builds the app in
`ghcr.io/rhadp/builder` and installs it on `ghcr.io/rhadp/autosd`:
the binary as `/usr/bin/number-station`, the sample config as
`/etc/number-station/number-station.toml`. Build it from this directory:

```sh
podman build -t number-station -f Containerfile .
```

Inside the image, run it with the config path:

```sh
number-station /etc/number-station/number-station.toml
```

## Configuration

See [`number-station.toml`](number-station.toml) for a sample. All ranges are
inclusive; `code_words` must not be empty.

| Key | Meaning |
|---|---|
| `code_words` | Words to pick from (the sample uses the NATO alphabet) |
| `number_ratio` | Share of lines that are numbers, `0.0` to `1.0` (default `0.5`); the rest are code words |
| `numbers.min`, `numbers.max` | Range of the printed number |
| `interval.min_seconds`, `interval.max_seconds` | Range of the pause between lines |
