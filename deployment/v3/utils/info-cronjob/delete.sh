#!/bin/bash
# Uninstalls the info CronJob + dashboard
## Usage: ./delete.sh [kubeconfig]

if [ $# -ge 1 ] ; then
  export KUBECONFIG=$1
fi

NS=info
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

function deleting_info_cronjob() {
  read -p "Are you sure you want to delete the info CronJob, dashboard and the '$NS' namespace? (y/N) " yn || yn=""
  if [[ "$yn" =~ ^[Yy]$ ]]; then
    kubectl delete -k "$DIR/base" --ignore-not-found
    kubectl -n $NS delete configmap info-output --ignore-not-found
    # install.sh creates the namespace itself; the kustomization only sets it
    # on resources, so `delete -k` leaves it behind.
    kubectl delete namespace $NS --ignore-not-found
  else
    echo "Aborted. Nothing was deleted."
  fi
  return 0
}

# set commands for error handling.
set -e
set -o errexit   ## set -e : exit the script if any statement returns a non-true return value
set -o nounset   ## set -u : exit the script if you try to use an uninitialised variable
set -o errtrace  # trace ERR through 'time command' and other functions
set -o pipefail  # trace ERR through pipes
deleting_info_cronjob   # calling function
