#!/usr/bin/env bash

REGISTRY=ghcr.io
ORG=rhadp-examples
NUMBER_STATION_APP_IMAGE=$REGISTRY/$ORG/number-station-app

echo "export NUMBER_STATION_APP_REVISION=`skopeo inspect --format '{{index .Labels "org.opencontainers.image.revision"}}' docker://$NUMBER_STATION_APP_IMAGE:latest`" > inventory.txt

source inventory.txt
gomplate -f manifests/bootc-qm.tmpl.yml -o manifests/bootc-qm.aib.yml

cat manifests/bootc-qm.aib.yml