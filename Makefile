# Default registry and namespace
REGISTRY ?= ghcr.io
ORG ?= rhadp-examples

# Build tool
CONTAINER_TOOL ?= podman

# Image name and tag
NUMBER_STATION_APP_IMAGE := $(REGISTRY)/$(ORG)/number-station-app
CONTAINERS := $(NUMBER_STATION_APP_IMAGE)

TAG ?= latest

# Build arguments
BUILD_ARGS ?= --build-arg TARGETARCH=$(shell uname -m | sed 's/x86_64/amd64/')

VERSION := 0.1
GIT_REV := $(shell git rev-parse --short HEAD 2>/dev/null || echo unknown)

# Fork of Jumstarter with some patches not yet on upstream
JUMPSTARTER_REPO ?= https://github.com/mickume/jumpstarter
JUMPSTARTER_VERSION ?= develop

.PHONY: clean local-venv build-local number-station number-station-image

clean:
	rm -f bin/*.rpm bin/*.tar.gz
	rm -f images/*.qcow2 images/*.raw images/*.gz
	rm -rf .pytest_cache tests/__pycache__

local-venv:
	uv venv --clear venv
	source venv/bin/activate && \
	uv pip install "git+$(JUMPSTARTER_REPO)@$(JUMPSTARTER_VERSION)#subdirectory=python/packages/jumpstarter-all"

build-local: clean
	mkdir -p bin

# Build the number-station demo app into bin/
number-station:
	cargo build --release --manifest-path src/number-station/Cargo.toml
	mkdir -p bin
	cp src/number-station/target/release/number-station bin/

# Build the number-station container image
number-station-image:
	$(CONTAINER_TOOL) build $(BUILD_ARGS) \
		-t $(NUMBER_STATION_APP_IMAGE):$(TAG) \
		-f src/number-station/Containerfile src/number-station

# create an inventory file of all the containers and their revisions
inventory:
	echo "NUMBER_STATION_APP_REVISION=`skopeo inspect --format '{{index .Labels "org.opencontainers.image.revision"}}' docker://$(NUMBER_STATION_APP_IMAGE):latest`" > inventory.txt
	source inventory.txt
	gomplate -f manifests/bootc-qm.aib.yml