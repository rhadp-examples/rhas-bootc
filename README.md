`# rhas-bootc
A starter project for building RHIVOS/AutoSD bootc images

```shell
# Option 1: environment variables (simplest; use a GitHub PAT with write:packages)
export REGISTRY_USERNAME=<github-user> REGISTRY_PASSWORD=<PAT>

# Option 2: log in, then point caib at the file explicitly
podman login ghcr.io --authfile ~/.config/containers/auth.json
```

```shell
caib image build manifests/number-station.aib.yml -n number-station \
    --arch arm64 --disk \
    --push ghcr.io/rhadp-examples/number-station:latest \
    --push-disk ghcr.io/rhadp-examples/number-station:disk \
    --registry-auth-file ~/.config/containers/auth.json
```
## Inspecting the QM partition

On images built from `manifests/bootc-qm.aib.yml`, running `podman ps` and
`podman images` on the host shows nothing. That is expected: it does not mean
QM failed to start.

- `qmc launch` starts QM with `crun` directly, not through podman, so host
  podman has no record of a `qm` container. `systemctl status qm` shows
  whether QM is running.
- The application containers (number-station) run inside QM, under QM's own
  systemd and podman, and use QM's container storage. Their logs go to QM's
  journal, not the host's.

To look inside, enter the namespaces of QM's init process with `nsenter`. Its
PID changes between boots, so look it up each time:

```shell
QM_PID=$(pgrep -f '^/sbin/init systemd.getty_auto=no' | head -1)

nsenter -t "$QM_PID" -a /bin/bash

nsenter -t "$QM_PID" -a podman ps
nsenter -t "$QM_PID" -a journalctl -u number-station -f

```

`crun --root /run/qm/crun exec qm <cmd>` is not a substitute: QM runs with a
terminal, so the command's output goes to a pseudo-terminal and nothing is
printed.
