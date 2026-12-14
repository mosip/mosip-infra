#!/bin/bash
# Upgrades (or rolls back) the DBs listed in upgrade.csv.
## Usage: ./postgres-upgrade.sh [kubeconfig]
##   NS=postgres-test ./postgres-upgrade.sh          the namespace of Postgres and its Secrets (default: postgres)
##   CSV=rollback.csv ./postgres-upgrade.sh          the file of hops to run (default: upgrade.csv next to this script)
##   VALUES=my-values.yaml ./postgres-upgrade.sh     the values file (default: values.yaml next to this script)

if [ $# -ge 1 ] ; then
  export KUBECONFIG=$1
fi

here="$(cd "$(dirname "$0")" && pwd)"   # the default files are next to this script, wherever it is run from

function upgrade_db() {
  NS="${NS:-postgres}"
  CSV="${CSV:-$here/upgrade.csv}"
  VALUES="${VALUES:-$here/values.yaml}"
  # For messages: a default file by its name alone, a file given in CSV or VALUES as given
  CSV_NAME="${CSV#"$here"/}"
  VALUES_NAME="${VALUES#"$here"/}"
  [ -s "$CSV" ] || { echo "$CSV_NAME is missing or empty"; exit 1; }
  CHART_VERSION=0.0.1-develop
  helm repo add mosip https://mosip.github.io/mosip-helm
  helm repo update
  read -p "CAUTION: take a DB backup first. Namespace $NS: are $CSV_NAME and $VALUES_NAME set correctly, with only the hops to run?(Y/n) " yn
  if [ "$yn" = "Y" ]
    then
      echo "Checking $CSV_NAME. The DBs are not touched."
      # The check and the upgrade read the same copies of the files, so that a change to them while the question
      # below waits can't add hops, or another host, that the check didn't see.
      RUN_DIR="$(mktemp -d)"
      trap 'rm -rf "$RUN_DIR"' EXIT
      cp "$CSV" "$RUN_DIR/upgrade.csv"
      cp "$VALUES" "$RUN_DIR/values.yaml"
      CSV="$RUN_DIR/upgrade.csv"
      VALUES="$RUN_DIR/values.yaml"
      # A release of its own, since switching planOnly on and off in postgres-upgrade would repeat finished upgrades.
      # The changing "planRun" makes the check run again each time, even for a database whose "attempt" is set.
      PLAN=postgres-upgrade-plan
      PLAN_OK=true
      helm -n $NS upgrade --install $PLAN mosip/postgres-upgrade -f "$VALUES" --set-file upgradeCsv="$CSV" --set planOnly=true --set-string planRun="$(date +%s)" --set activeDeadlineSeconds=600 --version $CHART_VERSION --wait --wait-for-jobs --timeout 10m || PLAN_OK=false
      kubectl -n $NS logs -l app.kubernetes.io/instance=$PLAN --prefix --tail=-1 --max-log-requests 20 || true
      if [ "$PLAN_OK" = false ]; then
        echo "The check failed, so nothing was upgraded. See the logs above."
        exit 1
      fi
      read -p "The check passed. Run the hops listed above in $NS?(Y/n) " yn
      [ "$yn" = "Y" ] || return 0
      echo Upgrading DB
      # A Job still running when Helm stops waiting is stopped too, so that it doesn't keep holding locks.
      UPGRADE_OK=true
      helm -n $NS upgrade --install postgres-upgrade mosip/postgres-upgrade -f "$VALUES" --set-file upgradeCsv="$CSV" --set activeDeadlineSeconds=3600 --version $CHART_VERSION --wait --wait-for-jobs --timeout 60m || UPGRADE_OK=false
      kubectl -n $NS logs -l app.kubernetes.io/instance=postgres-upgrade --prefix --tail=-1 --max-log-requests 20 || true
      if [ "$UPGRADE_OK" = false ]; then
        echo "The upgrade failed. See the logs above, and the chart README's \"If an upgrade fails\"."
        exit 1
      fi
  fi
  return 0
}

# set commands for error handling.
set -e
set -o errexit   ## set -e : exit the script if any statement returns a non-true return value
set -o nounset   ## set -u : exit the script if you try to use an uninitialised variable
set -o errtrace  # trace ERR through 'time command' and other functions
set -o pipefail  # trace ERR through pipes
upgrade_db   # calling function
