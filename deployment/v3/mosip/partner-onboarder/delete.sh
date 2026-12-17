#!/bin/bash
# Uninstalls partner-onboarder helm
## Usage: ./delete.sh [kubeconfig]

if [ $# -ge 1 ] ; then
  export KUBECONFIG=$1
fi

function deleting_onboarder() {
  NS=onboarder
  while true; do
      read -p "Are you sure you want to delete all partner-onboarder ?(Y/n) " yn
      if [[ $yn = "Y" ]] || [[ $yn = "y" ]]; then
        # abis-onboarder runs ABIS separately (see install.sh); older installs don't have it.
        # helm list prints nothing for a missing release and fails if the cluster can't be
        # reached; set -e then stops the script, so a lookup error isn't taken as "not there".
        for release in abis-onboarder partner-onboarder; do
          found=$(helm -n $NS list -a -q -f "^${release}\$")
          if [ -n "$found" ]; then
            echo Deleting $release helm
            helm -n $NS delete $release
          else
            echo "$release helm not installed; skipping"
          fi
        done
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
deleting_onboarder   # calling function
