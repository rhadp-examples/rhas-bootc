# Default registry and namespace
REGISTRY ?= ghcr.io
ORG ?= rhadp-examples

# Build tool
CONTAINER_TOOL ?= podman

# Image name and tag
QM_CONTAINER_IMAGE := ghcr.io/$(ORG)/rhas-bootc-qm

TAG ?= latest

# Build arguments
BUILD_ARGS ?= --build-arg TARGETARCH=$(shell uname -m | sed 's/x86_64/amd64/')

VERSION := 0.1
GIT_REV := $(shell git rev-parse --short HEAD 2>/dev/null || echo unknown)

# Fork of Jumstarter with some patches not yet on upstream
JUMPSTARTER_REPO ?= https://github.com/mickume/jumpstarter
JUMPSTARTER_VERSION ?= develop

.PHONY: clean local-venv build-local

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
