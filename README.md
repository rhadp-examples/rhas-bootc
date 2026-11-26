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