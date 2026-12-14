#!/bin/bash
# Installs postgres inside the cluster
## Usage: ./install.sh [kubeconfig]
##   NS=postgres-test ./install.sh                     the namespace to install in (default: postgres)
##   VALUES=my-postgres-values.yaml ./install.sh       Postgres values (default: values.yaml next to this script)
##   ISTIO_VALUES=my-istio-values.yaml ./install.sh    gateway values, such as its host and port
##                                                     (default: istio-addons-values.yaml next to this script)

if [ $# -ge 1 ] ; then
  export KUBECONFIG=$1
fi

here="$(cd "$(dirname "$0")" && pwd)"   # the defaults are next to this script, wherever it is run from
NS="${NS:-postgres}"
VALUES="${VALUES:-$here/values.yaml}"
ISTIO_VALUES="${ISTIO_VALUES:-$here/istio-addons-values.yaml}"
ISTIO_ADDONS_CHART_VERSION=1.0.0

helm repo update
echo Create $NS namespace
kubectl create namespace $NS
kubectl label ns $NS istio-injection=enabled --overwrite

function installing_postgres() {
  echo Installing  Postgres
  helm -n $NS install postgres bitnami/postgresql --version 13.1.5 \
  -f "$VALUES" \
  --set image.repository=mosipid/postgresql \
  --set image.tag=14.2.0-debian-10-r70 \
  --set image.pullPolicy=Always \
  --wait
  echo Installed Postgres
  echo Installing gateways and virtual services
  helm -n $NS install istio-addons mosip/istio-addons --version $ISTIO_ADDONS_CHART_VERSION -f "$ISTIO_VALUES" --wait
  return 0
}

# set commands for error handling.
set -e
set -o errexit   ## set -e : exit the script if any statement returns a non-true return value
set -o nounset   ## set -u : exit the script if you try to use an uninitialised variable
set -o errtrace  # trace ERR through 'time command' and other functions
set -o pipefail  # trace ERR through pipes
installing_postgres   # calling function
