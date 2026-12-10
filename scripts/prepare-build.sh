#!/usr/bin/env bash

REGISTRY=ghcr.io
ORG=rhadp-examples
NUMBER_STATION_APP_IMAGE=$REGISTRY/$ORG/number-station-app

# create the env file and source it
echo "export NUMBER_STATION_APP_REVISION=`skopeo inspect --format '{{index .Labels "org.opencontainers.image.revision"}}' docker://$NUMBER_STATION_APP_IMAGE:latest`" > inventory.txt
source inventory.txt

# generate the aib manifests
gomplate -f manifests/bootc-qm.tmpl.yml -o manifests/bootc-qm.aib.yml
gomplate -f manifests/bootc-noqm.tmpl.yml -o manifests/bootc-noqm.aib.yml
