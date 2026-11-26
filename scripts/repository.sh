#!/usr/bin/env bash

set -euo pipefail

BUILDER_NAMESPACE="automotive-dev-operator-system"
JUMPSTARTER_NAMESPACE="auto-jumpstarter"

if [ "$#" -ne 1 ]; then
  echo "Usage: $(basename "$0") GITHUB_PAT" >&2
  echo "  GITHUB_PAT: the GitHub Personal Access Token to use for setting up the buildspace." >&2
  exit 1
fi

# get the GitHub Personal Access Token from the command line
GIT_PAT=$1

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

# create the Repository CR
REPOSITORY_NAME=$NAMESPACE-pac

if oc get repository $REPOSITORY_NAME -n "$NAMESPACE" &>/dev/null; then
  oc delete repository $REPOSITORY_NAME -n "$NAMESPACE"
  echo "Waiting for repository $REPOSITORY_NAME to be deleted..."
  sleep 10
fi

oc create -f - <<EOF
apiVersion: "pipelinesascode.tekton.dev/v1alpha1"
kind: Repository
metadata:
  name: $REPOSITORY_NAME
  namespace: ${NAMESPACE}
spec:
  url: "https://github.com/${GIT_REPO}"
  git_provider:
    secret:
      name: "github-webhook-config"
      key: "provider.token" # Set this if you have a different key in your secret
    webhook_secret:
      name: "github-webhook-config"
      key: "webhook.secret" # Set this if you have a different key for your secret
EOF
