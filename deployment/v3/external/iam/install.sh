#!/bin/bash
## Point config to your cluster on which you are installing IAM.
## "Usage: ./install.sh [kube_config_file]"

if [ $# -ge 1 ]; then
  export KUBECONFIG=$1
fi
NS=keycloak
SERVICE_NAME=keycloak
ISTIO_ADDONS_CHART_VERSION=1.0.0

# Check if user has updated istio-addons-values.yaml with correct host
echo "=============================================="
echo "Pre-installation validation"
echo "=============================================="
echo ""
echo "Before proceeding with the installation, please ensure you have updated"
echo "the 'istio-addons-values.yaml' file with the correct host configuration."
echo ""
echo "Current host configuration:"
current_host=$(grep -A1 "host:" istio-addons-values.yaml | grep -v "serviceHost" | head -1 | cut -d: -f2 | tr -d ' ')
echo "Host: $current_host"
echo ""

while true; do
    if [[ "$current_host" == "iam.sandbox.xyz.net" ]]; then
        echo "⚠️  WARNING: You are using the default placeholder host 'iam.sandbox.xyz.net'"
        echo "   This needs to be updated with your actual domain name."
        echo ""
        echo "Options:"
        echo "1. Update the host configuration now"
        echo "2. I have already updated it manually"
        echo "3. Exit to update manually"
        echo ""
        echo "Enter your choice (1/2/3):"
        read -r choice

        case "$choice" in
            1)
                echo ""
                echo "Enter your domain name for IAM (e.g., iam.yourdomain.com):"
                read -r new_host
                if [[ -n "$new_host" && "$new_host" != "iam.sandbox.xyz.net" ]]; then
                    # Update the host in the YAML file
                    sed -i "s/host: $current_host/host: $new_host/" istio-addons-values.yaml

                    echo "Host updated to: $new_host"
                    echo ""
                    break
                else
                    echo "Invalid domain name. Please provide a valid domain."

                    echo ""
                    continue
                fi
                ;;
            2)
                # Re-read the current host to verify
                current_host=$(grep -A1 "host:" istio-addons-values.yaml | grep -v "serviceHost" | head -1 | cut -d: -f2 | tr -d ' ')
                if [[ "$current_host" == "iam.sandbox.xyz.net" ]]; then

                    echo "The configuration still shows the default host. Please update it first."
                    echo ""
                    continue
                else
                    echo "Configuration verified. Current host: $current_host"
                    echo ""
                    break
                fi
                ;;
            3)

                echo "Installation cancelled."

                echo "Please update the 'istio-addons-values.yaml' file with the correct host configuration and run the script again."
                echo "Edit the file and change the host value from 'iam.sandbox.xyz.net' to your actual domain."
                exit 1
                ;;
            *)

                echo "Invalid choice. Please enter 1, 2, or 3."

                echo ""
                ;;
        esac
    else
        echo "Host configuration appears to be updated: $current_host"
        echo ""
        echo "Do you want to proceed with this configuration? (yes/no):"
        read -r user_response

        case "$user_response" in
            [Yy]|[Yy][Ee][Ss])
                echo "Continuing with installation..."
                echo ""
                break
                ;;
            [Nn]|[Nn][Oo])

                echo "Installation cancelled."

                echo "Please update the 'istio-addons-values.yaml' file with the correct host configuration and run the script again."
                exit 1
                ;;
            *)

                echo "Invalid response. Please enter 'yes' or 'no'."

                echo ""
                ;;
        esac
    fi
done

echo Creating $NS namespace
kubectl create ns $NS

copied_superuser_secret=false
function cleanup_copied_superuser_secret() {
  if [ "$copied_superuser_secret" = true ]; then
    echo "Removing copied superuser Secret ${SU_SECRET_NAME:-postgres-postgresql} from $NS namespace."
    # Clear the flag only once the Secret is really gone. On failure, return
    # non-zero: mid-install this stops the script (set -e), and the EXIT trap
    # then retries the deletion.
    if kubectl delete secret "${SU_SECRET_NAME:-postgres-postgresql}" -n $NS --ignore-not-found; then
      copied_superuser_secret=false
    else
      echo "ERROR: could not delete copied superuser Secret ${SU_SECRET_NAME:-postgres-postgresql} from $NS -- delete it manually." >&2
      return 1
    fi
  fi
}

function configuring_keycloak_db() {
  HELM_DB_FLAGS=""

  echo ""
  echo "Keycloak Database Configuration:"
  echo "1. Bundled in-cluster PostgreSQL (default, current behavior)"
  echo "2. Existing shared external PostgreSQL server"
  read -p "Choose (1/2) [1]: " db_choice
  db_choice=${db_choice:-1}

  if [ "$db_choice" == "2" ]; then
    DB_NAME="bitnami_keycloak"
    DB_USER="bn_keycloak"
    SU_SECRET_NAME="postgres-postgresql"
    SU_SECRET_KEY="postgres-password"
    copied_superuser_secret=false

    read -p "Reuse this cluster's existing DB host/port config and superuser credential (postgres-setup-config / postgres-postgresql)? (Y/n): " reuse
    if [[ "$reuse" =~ ^[Yy]|^$ ]]; then
      ./copy_cm.sh
      # copy_secrets.sh deletes and re-creates postgres-postgresql here, and
      # the cleanup below then deletes it. Never do that to a Secret that is
      # already in this namespace (e.g. one an operator put there): stop and
      # let the operator decide, before anything is overwritten.
      # --ignore-not-found makes "absent" a success with empty output, so a
      # failed lookup (API/RBAC error) is never mistaken for "no Secret".
      if ! existing_su_secret=$(kubectl get secret "$SU_SECRET_NAME" -n $NS --ignore-not-found -o name); then
        echo "ERROR: could not check for an existing $SU_SECRET_NAME Secret in the $NS namespace. Check cluster access, then re-run. Aborting install."
        exit 1
      fi
      if [ -n "$existing_su_secret" ]; then
        echo "ERROR: Secret $SU_SECRET_NAME already exists in the $NS namespace."
        echo "       The reuse option copies it from the postgres namespace and removes the copy afterwards,"
        echo "       which would overwrite and then delete the existing Secret. Either delete it first if it is"
        echo "       a leftover copy (kubectl -n $NS delete secret $SU_SECRET_NAME), or re-run and answer 'n'"
        echo "       to the reuse question to use it as your own superuser Secret. Aborting install."
        exit 1
      fi
      # Remove the copied superuser Secret on every exit path (success,
      # validation error, Job failure/timeout, Ctrl+C). Set the flag and traps
      # right before copy_secrets.sh, so a failure or Ctrl+C inside it is
      # covered too, while a copy_cm.sh failure above never touches a Secret.
      # (copy_secrets.sh itself deletes and re-creates postgres-postgresql in
      # this namespace, so from here on the Secret is always our copy.)
      copied_superuser_secret=true
      trap cleanup_copied_superuser_secret EXIT
      trap 'exit 130' INT
      trap 'exit 143' TERM
      ./copy_secrets.sh
      # The in-cluster postgres chart (external/postgres/values.yaml) writes
      # mosip-database-hostname-override / -port-override, while the Ansible
      # external-Postgres setup (external/postgres/ansible/postgresql-setup.yml)
      # writes postgres-host / postgres-port. Accept either.
      DB_HOST=$(kubectl get configmap postgres-setup-config -n $NS -o jsonpath='{.data.mosip-database-hostname-override}')
      [ -n "$DB_HOST" ] || DB_HOST=$(kubectl get configmap postgres-setup-config -n $NS -o jsonpath='{.data.postgres-host}')
      DB_PORT=$(kubectl get configmap postgres-setup-config -n $NS -o jsonpath='{.data.mosip-database-port-override}')
      [ -n "$DB_PORT" ] || DB_PORT=$(kubectl get configmap postgres-setup-config -n $NS -o jsonpath='{.data.postgres-port}')
      SU_USER="postgres"
    else
      read -p "External DB host: " DB_HOST
      read -p "External DB port [5432]: " DB_PORT
      DB_PORT=${DB_PORT:-5432}
      read -p "Superuser username [postgres]: " SU_USER
      SU_USER=${SU_USER:-postgres}
      read -p "Existing Secret name in '$NS' ns holding the superuser password: " SU_SECRET_NAME
      read -p "Key within that secret: " SU_SECRET_KEY
    fi

    # An empty host makes psql fall back to a local Unix socket inside the Job
    # pod, which fails with a misleading error -- refuse it up front.
    if [ -z "$DB_HOST" ]; then
      echo "ERROR: External DB host is empty. If reusing postgres-setup-config, it must contain"
      echo "       mosip-database-hostname-override or postgres-host. Aborting install."
      exit 1
    fi
    # These values are substituted into the Job manifest with sed; anything
    # beyond hostname/IP characters ('/', '&', quotes, spaces) would break the
    # sed or the YAML.
    if ! [[ "$DB_HOST" =~ ^[A-Za-z0-9._:-]+$ ]]; then
      echo "ERROR: Invalid DB host '$DB_HOST'. Use a hostname or IP address (letters, digits, '.', '-', ':'). Aborting install."
      exit 1
    fi
    if ! [[ "$SU_USER" =~ ^[A-Za-z0-9_.\$-]+$ && "$SU_SECRET_NAME" =~ ^[a-z0-9]([-a-z0-9.]*[a-z0-9])?$ && "$SU_SECRET_KEY" =~ ^[-._A-Za-z0-9]+$ ]]; then
      echo "ERROR: Invalid superuser name, Secret name or Secret key ('$SU_USER' / '$SU_SECRET_NAME' / '$SU_SECRET_KEY'). Aborting install."
      exit 1
    fi
    if ! [[ "$DB_PORT" =~ ^[0-9]{1,5}$ ]] || [ $((10#$DB_PORT)) -lt 1 ] || [ $((10#$DB_PORT)) -gt 65535 ]; then
      echo "ERROR: External DB port '$DB_PORT' is empty or invalid (expected 1-65535). If reusing"
      echo "       postgres-setup-config, it must contain mosip-database-port-override or postgres-port. Aborting install."
      exit 1
    fi
    DB_PORT=$((10#$DB_PORT))

    # Always generate a dedicated password for the Keycloak DB user -- never
    # reused from db-common-secrets or any other MOSIP module's DB password.
    DBUSER_SECRET_NAME="keycloak-db-credentials"
    DBUSER_SECRET_KEY="password"
    if ! kubectl get secret "$DBUSER_SECRET_NAME" -n $NS >/dev/null 2>&1; then
      KC_DB_PWD=$(openssl rand -base64 24)
      # Pass the password on stdin (printf adds no trailing newline), so it never
      # appears in kubectl's process arguments.
      printf '%s' "$KC_DB_PWD" | kubectl create secret generic "$DBUSER_SECRET_NAME" -n $NS \
        --from-file="$DBUSER_SECRET_KEY=/dev/stdin"
    else
      echo "Secret $DBUSER_SECRET_NAME already exists in $NS, reusing it as-is."
    fi

    echo "Running one-shot job to ensure Keycloak DB/user/grants exist (safe to re-run -- skips what already exists)..."
    kubectl delete job keycloak-db-init -n $NS --ignore-not-found
    sed -e "s/__DB_HOST__/$DB_HOST/g" \
        -e "s/__DB_PORT__/$DB_PORT/g" \
        -e "s/__DB_NAME__/$DB_NAME/g" \
        -e "s/__DB_USER__/$DB_USER/g" \
        -e "s/__SU_USER__/$SU_USER/g" \
        -e "s/__SU_SECRET_NAME__/$SU_SECRET_NAME/g" \
        -e "s/__SU_SECRET_KEY__/$SU_SECRET_KEY/g" \
        -e "s/__DBUSER_SECRET_NAME__/$DBUSER_SECRET_NAME/g" \
        -e "s/__DBUSER_SECRET_KEY__/$DBUSER_SECRET_KEY/g" \
        keycloak-db-init-job.yaml | kubectl apply -n $NS -f -
    # Pods of the previous Job may still be terminating (the delete above does
    # not wait for them) and carry the same job-name label. Select pods by this
    # Job's UID so a leftover pod's error cannot mark the new Job as stuck.
    JOB_UID=$(kubectl get job keycloak-db-init -n $NS -o jsonpath='{.metadata.uid}')

    # The Job itself is left in place either way (no auto-cleanup, no retry)
    # for inspection, same as other one-shot jobs in this repo. But the
    # install must NOT proceed past a failed initialization -- an
    # incompletely provisioned database is not safe to point Keycloak at,
    # and the copied superuser Secret below must only be removed on success.
    #
    # Poll the Job's own status until it is Complete or Failed. A fixed short
    # `kubectl wait` timeout is not enough: on a fresh node the image pull plus
    # a remote DB connection can take minutes, and the Job would still be
    # running (and later succeed) when the script gave up. Only an actual
    # Failed Job -- or a very long overall timeout -- aborts the install.
    DB_INIT_TIMEOUT=${KEYCLOAK_DB_INIT_TIMEOUT:-900}
    if ! [[ "$DB_INIT_TIMEOUT" =~ ^[0-9]+$ ]] || [ "$DB_INIT_TIMEOUT" -lt 1 ]; then
      echo "ERROR: KEYCLOAK_DB_INIT_TIMEOUT must be a whole number of seconds (got '$DB_INIT_TIMEOUT'). Aborting install."
      exit 1
    fi
    DB_INIT_TIMEOUT=$((10#$DB_INIT_TIMEOUT))   # decimal, so "08" is 8s rather than an octal error
    # A pod stuck on a config or image error (e.g. a mistyped Secret key, or an
    # image that cannot be pulled) never gets a Failed condition, so detect
    # those from the container's waiting reason instead of waiting out the
    # whole timeout. Config errors fail at once; image-pull errors get a short
    # grace period, as they can be transient.
    PULL_ERROR_GRACE=120
    echo "Waiting up to ${DB_INIT_TIMEOUT}s for keycloak-db-init to finish (override with KEYCLOAK_DB_INIT_TIMEOUT)..."
    job_state=""
    waiting_reason=""
    pull_error_since=""
    # Deadline on elapsed wall-clock time (bash $SECONDS), so the time spent in
    # the kubectl queries counts too. Each query is capped with
    # --request-timeout, and the status is always checked once more after the
    # last sleep, so a Job that finishes right at the deadline is not reported
    # as timed out.
    deadline=$((SECONDS + DB_INIT_TIMEOUT))
    while :; do
      job_conditions=$(kubectl get job keycloak-db-init -n $NS --request-timeout=10s \
        -o jsonpath='{range .status.conditions[?(@.status=="True")]}{.type}{" "}{end}' 2>/dev/null || true)
      case " $job_conditions " in
        *" Complete "*) job_state=complete; break ;;
        *" Failed "*)   job_state=failed; break ;;
      esac
      waiting_reason=$(kubectl get pods -n $NS -l controller-uid="$JOB_UID" --request-timeout=10s \
        -o jsonpath='{.items[*].status.containerStatuses[*].state.waiting.reason}' 2>/dev/null || true)
      case " $waiting_reason " in
        *" CreateContainerConfigError "*|*" CreateContainerError "*|*" InvalidImageName "*)
          job_state=stuck; break ;;
        *" ErrImagePull "*|*" ImagePullBackOff "*)
          pull_error_since=${pull_error_since:-$SECONDS}
          if [ $((SECONDS - pull_error_since)) -ge "$PULL_ERROR_GRACE" ]; then job_state=stuck; break; fi ;;
        *)
          pull_error_since="" ;;
      esac
      remaining=$((deadline - SECONDS))
      [ "$remaining" -gt 0 ] || break
      sleep $(( remaining < 5 ? remaining : 5 ))
    done

    if [ "$job_state" != "complete" ]; then
      if [ "$job_state" = "failed" ]; then
        echo "ERROR: keycloak-db-init failed -- check 'kubectl logs -n $NS job/keycloak-db-init'."
      elif [ "$job_state" = "stuck" ]; then
        echo "ERROR: keycloak-db-init pod cannot start (${waiting_reason## }) -- check 'kubectl describe pod -n $NS -l job-name=keycloak-db-init'."
      else
        echo "ERROR: keycloak-db-init did not finish within ${DB_INIT_TIMEOUT}s -- check 'kubectl logs -n $NS job/keycloak-db-init'."
      fi
      echo "The Job has been left in place for troubleshooting. Aborting install."
      exit 1
    fi
    echo "keycloak-db-init completed."
    # Superuser credential is no longer needed; remove it now rather than
    # waiting for the EXIT trap (the helm install below can take a while).
    cleanup_copied_superuser_secret

    HELM_DB_FLAGS="--set postgresql.enabled=false \
      --set externalDatabase.host=$DB_HOST \
      --set externalDatabase.port=$DB_PORT \
      --set externalDatabase.database=$DB_NAME \
      --set externalDatabase.user=$DB_USER \
      --set externalDatabase.existingSecret=$DBUSER_SECRET_NAME \
      --set externalDatabase.existingSecretPasswordKey=$DBUSER_SECRET_KEY"
  fi
  return 0
}

function installing_keycloak() {
  echo Istio label
  ## TODO: enable istio injection after testing well.
  kubectl label ns $NS istio-injection=disabled --overwrite
  helm repo add bitnami https://charts.bitnami.com/bitnami
  helm repo add mosip https://mosip.github.io/mosip-helm
  helm repo update

  configuring_keycloak_db

  echo Installing
  helm -n $NS install $SERVICE_NAME mosip/keycloak \
  --version "7.1.18" \
  --set image.repository=mosipid/mosip-artemis-keycloak \
  --set image.tag=1.3.0 \
  --set image.pullPolicy=Always \
  --set postgresql.image.repository=mosipid/postgresql \
  --set postgresql.image.tag=14.2.0-debian-10-r70 \
  $HELM_DB_FLAGS \
  -f values.yaml \
  --wait

  echo Install Istio gateway, virtual service
  helm -n $NS install istio-addons mosip/istio-addons --version $ISTIO_ADDONS_CHART_VERSION -f istio-addons-values.yaml
  return 0
}

# set commands for error handling.
set -e
set -o errexit   ## set -e : exit the script if any statement returns a non-true return value
set -o nounset   ## set -u : exit the script if you try to use an uninitialised variable
set -o errtrace  # trace ERR through 'time command' and other functions
set -o pipefail  # trace ERR through pipes
installing_keycloak   # calling function
