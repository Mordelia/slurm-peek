# slurm-peek

Read-only view of your Slurm jobs, as stable JSON from one dependency-free Python
file, plus a small Quickshell panel for Wayland (Hyprland). The panel is
primarily built for **Caelestia** — it reuses its palette, font and Material
icons — while the CLI works with any Slurm cluster.

No daemon, no socket, no scheduler calls: it runs `squeue`/`sinfo` over one SSH
round trip, prints JSON, exits. The panel polls it while open and stops it when
closed. It never submits, cancels or modifies anything.

![slurm-peek panel](assets/preview.png)

## Requirements

- Python 3.8+ (standard library only)
- OpenSSH client with key-based auth
- Optional: Quickshell 0.3+ for the panel

## Install

```sh
git clone <this-repo> slurm-peek
ln -s "$PWD/slurm-peek/slurm-peek" ~/.local/bin/slurm-peek
```

## CLI

```sh
slurm-peek --host mycluster --json   # query a cluster over SSH
slurm-peek --json                    # run squeue/sinfo locally (login node)
slurm-peek --offline sample.json     # serve a saved payload (UI work)
```

SSH uses `BatchMode`, `ConnectTimeout=5`, and an internal
ControlMaster/ControlPersist (60 s) socket under `$XDG_RUNTIME_DIR`, so a 10 s
poll does not open a new handshake every time. It never edits `~/.ssh/config`.

### Output

```json
{
  "jobs": [
    {
      "id": "852542",
      "name": "example-job",
      "partition": "short",
      "state": "RUNNING",
      "reason": null,
      "elapsed": 6214,
      "time_limit": 28800,
      "remaining": 22586,
      "nodes": 2,
      "nodelist": "node-a[024-025]",
      "gres": "gpu:h100:8",
      "cpus": 64,
      "mem": "750G"
    }
  ],
  "gpu_free": [
    {"partition": "instant", "gres": "gpu:h100:4", "features": "gpu", "free": 73},
    {"partition": "long", "gres": "gpu:h100:4", "features": "gpu", "free": 60},
    {"partition": "short", "gres": "gpu:h100:4", "features": "gpu", "free": 65}
  ],
  "resources": [
    {"partition": "instant", "features": "gpu", "gres": "gpu:h100:4",
     "gpu_model": "h100", "nodes": 58, "nodes_free": 17,
     "cpus": 16704, "cpus_free": 12974, "gpus": 232, "gpus_free": 73},
    {"partition": "instant", "features": "cpu", "gres": "", "gpu_model": "",
     "nodes": 44, "nodes_free": 12, "cpus": 8448, "cpus_free": 3442,
     "gpus": 0, "gpus_free": 0}
  ],
  "fetched_at": "2026-12-07T14:00:00Z",
  "error": null
}
```

(`resources` lists every partition × GRES group; truncated here.)

| Field | Meaning |
|---|---|
| `elapsed`, `time_limit`, `remaining` | seconds; `null` when unlimited or unknown |
| `reason` | pending reason (`Resources`, `Dependency`, …); `null` when running |
| `gres` | GPUs allocated to the job, e.g. `gpu:h100:8` |
| `mem` | memory per node, Slurm style (`750G`) |
| `gpu_free` | convenience subset: partitions that have GPUs |
| `resources[]` | per `partition` × `gres`: `nodes`, `nodes_free`, `cpus`, `cpus_free`, `gpus`, `gpus_free` |
| `resources[].features` | node features label (`gpu`, `cpu`, `avx512`, …), first non-empty value of the group |
| `resources[].gpu_model` | GPU type(s) in `gres` (`h100`, `a100+h100`), empty for CPU-only rows |
| `error` | `null` on success, short message on transport/parse failure |

On a transport error the JSON is still printed (`jobs: []`, `error: "..."`) and
the exit code stays `0`; usage errors (missing offline file, bad config) exit
`2` on stderr.

### Sources and fallbacks

- Jobs: `squeue --me --json`.
- Resources: `sinfo --json`, aggregated per `(partition, gres, state)` group;
  CPUs and nodes come from the same entries, GPUs from `gres.total`/`gres.used`.
  Grouping by GRES keeps GPU nodes, CPU-only nodes and different GPU models on
  separate rows, without assuming any cluster-specific feature name.
- If `--json` is unsupported (Slurm < 23.11): jobs fall back to
  `squeue -h -o "%i|%j|%P|%T|%r|%M|%l|%D|%N|%b|%C|%m"` and resources to
  `scontrol show node -o`.
- If the JSON is present but its shape is not understood, the CLI retries once
  with the text format (same SSH connection).
- One SSH call runs both commands, separated by markers; no temp files on the
  cluster.

### Any Slurm cluster

Nothing is hard-coded for a specific cluster: no partition, host, GPU model or
feature name. The JSON field names used here are identical in Slurm 23.11,
24.05 and 25.05 (checked against the upstream `data_parser` sources); older
releases use the text fallback. A cluster with no GPUs simply gets `gpus: 0`
rows and `—` in the GPU column.

`resources` groups nodes by `(partition, gres)`, so GPU nodes and CPU-only nodes
end up on separate rows without relying on feature names. A node with
`gres: "gpu:a100:4"` becomes a row with `gpu_model: "a100"`; a node without GPUs
has `gres: ""` and `gpu_model: ""`. The `features` field is only a label.

`examples/cluster.json` shows a generic SSH alias; `examples/local.json` runs
`squeue`/`sinfo` directly on a login node.

## Config

Optional, `~/.config/slurm-peek/config.json` (or `--config FILE`). Command-line
flags win. Relative `offline` paths are resolved next to the config file.

```json
{"host": "mycluster", "timeout": 15}
```

Three examples are in `examples/`:

- `examples/cluster.json` — query any cluster through an SSH alias
- `examples/local.json` — run `squeue`/`sinfo` locally (login node)
- `examples/offline.json` — serve `tests/fixtures/offline.json`

## Quickshell panel

```sh
./slurm-peek-panel          # start on first use, then toggle
```

`slurm-peek-panel` starts the Quickshell instance if it is not running, waits
for its IPC target, then opens the panel. Later calls just toggle it. The
cluster comes from `~/.config/slurm-peek/config.json` (the CLI's default
config path):

```json
{"host": "mycluster", "timeout": 15}
```

Environment:

| Variable | Effect |
|---|---|
| `SLURM_PEEK_HOST` | SSH alias passed as `--host` (overrides the config) |
| `SLURM_PEEK_CONFIG` | config file passed as `--config` |
| `SLURM_PEEK_BIN` | CLI path (defaults to `<repo>/slurm-peek`) |
| `SLURM_PEEK_FONT` | font file (defaults to Caelestia's Google Sans Flex) |

The panel is a standalone Quickshell instance with its own layer-shell surface.
It polls every 10 s while open and kills the process when closed. Clicking a job
copies its id. IPC target: `slurm-peek` with `toggle()`, `showPanel()`,
`hide()`, `isOpen()`.

It looks native because it reads Caelestia's live palette from
`~/.local/state/caelestia/scheme.json` (surface containers, `onSurface`,
`primary`/`tertiary`/`error`, `outline`), uses the same Google Sans Flex font,
Material Symbols icons, and the same radii/padding (28 px panel, 16 px cards,
16 px padding). Without Caelestia it falls back to a dark M3 palette. Wallpaper
changes are picked up through the file watcher, no restart needed.

Bind it in Hyprland after the fact (Caelestia 2.5 uses Lua):

```lua
-- ~/.config/caelestia/hypr-user.lua
hl.bind("SUPER + J", hl.dsp.exec_cmd(
    "/path/to/slurm-peek/slurm-peek-panel"))
```

Classic `hyprland.conf`:

```ini
bind = SUPER, J, exec, /path/to/slurm-peek/slurm-peek-panel
```

`hyprctl reload` re-runs the Lua config, so the bind is picked up without
restarting Hyprland. The panel does not need to be started separately.

`show` is reserved by the `qs ipc` CLI, hence `showPanel`.

## Tests

```sh
python3 -m unittest discover -s tests -v
```

Fixtures in `tests/fixtures/` come from Slurm 23.11.10, trimmed to the fields
the parser uses; job names are anonymized. Synthetic fixtures cover a
generic CPU-only cluster and a node with two GPU models.

## Limits

- Read-only: no `sbatch`, no `scancel`, no `sacct` history.
- Only active jobs (`squeue`), not finished ones.
- One cluster at a time, SSH key auth only.
- `resources` counts a node in every partition it belongs to; a node shared by
  `instant`, `short` and `long` is therefore counted three times, once per
  partition. Down/drained nodes are excluded from free counts but stay in
  `nodes`/`cpus` totals.
- `nodes_free` counts fully idle nodes only; a `mixed` node still contributes
  its free CPUs and GPUs to `cpus_free`/`gpus_free`.
- Free figures are per partition, not reservations: a free H100 in `instant`
  is also counted as free in `short` and `long`.
- `resources[].features` is a display label, not a grouping key. If nodes in a
  group have different features, the first non-empty value is kept.
- Text fallback only knows the GPU model when `%b` carries it (`gres/gpu:h100:4`);
  otherwise the job `gres` is `gpu:8` instead of `gpu:h100:8`.
- Slurm 26.x JSON was not tested; an unknown shape triggers the text retry.
- No CI, no packaging, no notifications.

## License

MIT. See `LICENSE`.
