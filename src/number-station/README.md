# number-station

A small demo app that prints either a random number or a random code word to
stdout (in a configurable ratio), then waits a random number of seconds,
forever (stop it with Ctrl-C). Each transmission overwrites the previous one
on the same line (a carriage return, the text, then an ANSI clear-to-end-of-line),
so no newlines are printed:

```
48213   ->   DELTA   ->   907   ->   ALPHA     (all on one line)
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
`/etc/number-station/number-station.toml`. Build it from the repository root:

```sh
make number-station-image   # tags ghcr.io/rhadp-examples/number-station:latest
make number-station-image TAG=0.1 ORG=my-org CONTAINER_TOOL=docker
```

The container starts number-station through
[`start.sh`](start.sh) (installed as `/usr/bin/start-number-station`), which
reads the config from `NUMBER_STATION_CONFIG`, by default
`/etc/number-station/number-station.toml`:

```sh
podman run --rm number-station
podman run --rm -v ./my.toml:/my.toml:Z -e NUMBER_STATION_CONFIG=/my.toml number-station
```

`podman stop` and Ctrl-C stop it at once: the script passes the signals on.

## Configuration

See [`number-station.toml`](number-station.toml) for a sample. All ranges are
inclusive; `code_words` must not be empty.

| Key | Meaning |
|---|---|
| `code_words` | Words to pick from (the sample uses the NATO alphabet) |
| `number_ratio` | Share of transmissions that are numbers, `0.0` to `1.0` (default `0.5`); the rest are code words |
| `numbers.min`, `numbers.max` | Range of the printed number |
| `interval.min_seconds`, `interval.max_seconds` | Range of the pause between transmissions |

