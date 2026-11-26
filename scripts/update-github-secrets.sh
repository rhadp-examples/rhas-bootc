#!/usr/bin/env bash

set -euo pipefail

BUILDER_NAMESPACE="automotive-dev-operator-system"
JUMPSTARTER_NAMESPACE="auto-jumpstarter"

if [ "$#" -ne 2 ]; then
  echo "Usage: $(basename "$0") GITHUB_USERNAME GITHUB_PAT" >&2
  echo "  GITHUB_USERNAME: the GitHub username to use for setting up the buildspace." >&2
  echo "  GITHUB_PAT: the GitHub Personal Access Token to use for setting up the buildspace." >&2
  exit 1
fi

# get the GitHub username and PAT from the command line
GIT_USERNAME=$1
GIT_PAT=$2

# get the GitHub repository name from the remote URL
GIT_REMOTE_URL=$(git remote get-url origin)
GIT_REPO=${GIT_REMOTE_URL#*github.com[:/]}
GIT_REPO=${GIT_REPO%.git}

# some endpoints
CONSOLE_URL=$(oc whoami --show-console)
BASE_URL=${CONSOLE_URL#https://console-openshift-console.}

# create the namespace first

# NAMESPACE normalization for use in kubernetes
NAMESPACE=buildspace-$(echo "$GIT_REPO" | tr '[:upper:]' '[:lower:]' | sed 's/[^a-zA-Z0-9-]/-/g; s/-\+/-/g; s/^-//; s/-$//' | cut -c1-63)

echo "NAMESPACE: $NAMESPACE"

# create the github auth config secret used by the pipeline to clone the repository
if oc get secret github-auth-config -n "$NAMESPACE" &>/dev/null; then
  oc delete secret github-auth-config -n "$NAMESPACE"
  echo "Waiting for secret github-auth-config to be deleted..."
  sleep 10
fi

oc create -f - <<-EOF
kind: Secret
apiVersion: v1
metadata:
  name: github-auth-config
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

# create the github container registry secret used by the pipeline to pull the container images
if oc get secret ghcr-auth-secret -n "$NAMESPACE" &>/dev/null; then
  oc delete secret ghcr-auth-secret -n "$NAMESPACE"
  echo "Waiting for secret gghcr-auth-secret to be deleted..."
  sleep 10
fi

oc create -f - <<-EOF
kind: Secret
apiVersion: v1
metadata:
  name: ghcr-auth-secret
  namespace: $NAMESPACE
  labels:
    app.kubernetes.io/part-of: rhas
type: Opaque
stringData:
  .dockerconfigjson: |
      {
        "auths": {
          "ghcr.io": {
            "auth": "${GIT_USERNAME}:${GIT_PAT}"
          }
        }
      }

# "$(echo -n "${GIT_USERNAME}:${GIT_PAT}" | base64)"