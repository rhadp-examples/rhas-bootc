#!/usr/bin/env bash

set -euo pipefail

NAMESPACE="auto-platform"

if [ "$#" -ne 2 ]; then
  echo "Usage: $(basename "$0") GITHUB_USERNAME GITHUB_PAT" >&2
  echo "  GITHUB_USERNAME: the GitHub username to use for setting up the buildspace." >&2
  echo "  GITHUB_PAT: the GitHub Personal Access Token to use for setting up the buildspace." >&2
  exit 1
fi

# get the GitHub username and PAT from the command line
GIT_USERNAME=$1
GIT_PAT=$2

# create the github config secret used by devspaces
if oc get secret git-pac -n "$NAMESPACE" &>/dev/null; then
  oc delete secret git-pac -n "$NAMESPACE"
  echo "Waiting for secret git-pac to be deleted..."
  sleep 10
fi

oc create -f - <<-EOF
kind: Secret
apiVersion: v1
metadata:
  name: git-pac
  namespace: $NAMESPACE
  labels:
    app.kubernetes.io/part-of: rhas
type: Opaque
stringData:
  .gitconfig: |
    [credential "https://github.com"]
      helper = store
  .git-credentials: |
    https://${GIT_USERNAME}:${GIT_PAT}@github.com
EOF
