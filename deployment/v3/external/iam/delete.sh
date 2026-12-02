#!/bin/bash
# Uninstalls Keycloak
## Usage: ./delete.sh [kubeconfig]

if [ $# -ge 1 ] ; then
  export KUBECONFIG=$1
fi

function deleting_keycloak() {
  NS=keycloak
  while true; do
      read -p "Are you sure you want to delete Keyclaok? This is DANGEROUS! (Y/n) " yn
      if [ "$yn" = "Y" ]
        then
          # Skip releases that are not installed (e.g. keycloak-init was never
          # run), so the remaining releases are still removed.
          for release in keycloak keycloak-init istio-addons; do
            if helm -n $NS status "$release" >/dev/null 2>&1; then
              helm -n $NS delete "$release"
            else
              echo "Release $release not found in $NS, skipping."
            fi
          done
          break
        else
          break
      fi
  done
  return 0
}

# set commands for error handling.
set -e
set -o errexit   ## set -e : exit the script if any statement returns a non-true return value
set -o nounset   ## set -u : exit the script if you try to use an uninitialised variable
set -o errtrace  # trace ERR through 'time command' and other functions
set -o pipefail  # trace ERR through pipes
deleting_keycloak   # calling function
