#!/bin/bash
# Uninstalls the info CronJob + dashboard
## Usage: ./delete.sh [kubeconfig]

if [ $# -ge 1 ] ; then
  export KUBECONFIG=$1
fi

NS=info
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

function deleting_info_cronjob() {
  read -p "Are you sure you want to delete the info CronJob and dashboard (and the '$NS' namespace if it holds nothing else)? (y/N) " yn || yn=""
  if [[ "$yn" =~ ^[Yy]$ ]]; then
    # Foreground cascade: return only once owned Jobs/Pods are gone too, so
    # the leftover check below sees just what does not belong to us.
    kubectl delete -k "$DIR/base" --ignore-not-found --cascade=foreground
    kubectl -n $NS delete configmap info-output --ignore-not-found
    # The kustomization does not include the namespace, so `delete -k` leaves
    # it behind. Remove it only if install.sh created it (label) or nothing
    # else is left in it; otherwise keep it and say what is still there.
    if kubectl get ns $NS >/dev/null 2>&1; then
      created_by=$(kubectl get ns $NS -o jsonpath='{.metadata.labels.mosip\.io/created-by}')
      if [ "$created_by" = "info-cronjob" ]; then
        kubectl delete namespace $NS --ignore-not-found
      else
        # Not labelled (e.g. created by an older install): delete only if every
        # namespaced resource type is empty, ignoring what Kubernetes/Istio put
        # in every namespace (events, the default ServiceAccount, the CA
        # ConfigMaps). If any query fails, keep the namespace.
        if ! types=$(kubectl api-resources --namespaced=true --verbs=list -o name | grep -vE '^(events|events\.events\.k8s\.io)$' | paste -sd, -) \
           || ! leftover=$(kubectl -n $NS get "$types" -o name --ignore-not-found); then
          echo "Keeping namespace $NS: could not check what is left in it."
        else
          leftover=$(grep -vxE 'serviceaccount/default|configmap/(kube-root-ca\.crt|istio-ca-root-cert)' <<< "$leftover" || true)
          if [ -z "$leftover" ]; then
            kubectl delete namespace $NS --ignore-not-found
          else
            echo "Keeping namespace $NS: it was not created by install.sh and still contains:"
            echo "$leftover"
          fi
        fi
      fi
    fi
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
