#!/bin/bash
# Script to initialize the DB. 
## Usage: ./postgres-init.sh [kubeconfig]
##   NS=postgres-test ./postgres-init.sh           the namespace of Postgres (default: postgres)
##   VALUES=my-values.yaml ./postgres-init.sh      the values file (default: values.yaml next to this script)

if [ $# -ge 1 ] ; then
  export KUBECONFIG=$1
fi

here="$(cd "$(dirname "$0")" && pwd)"   # the default values file is next to this script, wherever it is run from

# Fail if any `host:` / `port:` line in the values file does not hold the
# expected value afterwards (e.g. a line in a format the sed patterns don't
# match, such as an unquoted host or a trailing comment), instead of
# reporting success with some entries left on the old host.
function verify_init_values() {
  local want_host=$1 want_port=$2 bad
  bad=$(grep -nE '^[[:space:]]*(host|port):' "$VALUES" \
        | grep -vE "^[0-9]+:[[:space:]]*host: \"${want_host//./\\.}\"\$" \
        | grep -vE "^[0-9]+:[[:space:]]*port: ${want_port}\$" || true)
  if [ -n "$bad" ]; then
    echo "Error: these $VALUES_NAME lines were not updated (unexpected format). Fix them by hand and re-run:"
    echo "$bad"
    exit 1
  fi
}

function initialize_db() {
  NS="${NS:-postgres}"
  VALUES="${VALUES:-$here/values.yaml}"
  VALUES_NAME="${VALUES#"$here"/}"   # for messages: the default file by its name alone
  CHART_VERSION=1.3.0
  helm repo update
  
  # Ask user about PostgreSQL deployment type
  echo ""
  echo "PostgreSQL Deployment Configuration:"
  echo "1. Container-based PostgreSQL (deployed in Kubernetes)"
  echo "2. External PostgreSQL (deployed outside Kubernetes)"
  echo ""
  
  while true; do
      read -p "Which type of PostgreSQL deployment are you using? (1/2): " deployment_type
      case $deployment_type in
          1)
              echo "Using container-based PostgreSQL."
              echo "Updating $VALUES_NAME with container PostgreSQL configuration:"
              echo "  Host: postgres-postgresql.$NS"
              echo "  Port: 5432 (default)"
              
              # Update all host entries to container default
              sed -i 's/^\([[:space:]]*host:\) "[^"]*"[[:space:]]*$/\1 "postgres-postgresql.'"$NS"'"/' "$VALUES"
              
              # Update all port entries to container default
              sed -i 's/^\([[:space:]]*port:\) [0-9][0-9]*[[:space:]]*$/\1 5432/' "$VALUES"
              verify_init_values "postgres-postgresql.$NS" 5432
              
              echo "✓ Updated $VALUES_NAME with container PostgreSQL settings"
              echo ""
              break
              ;;
          2)
              echo ""
              echo "You are using external PostgreSQL."
              echo "Please provide the connection details for your external PostgreSQL server."
              echo "Current configuration in $VALUES_NAME:"
              echo "  Host: postgres-postgresql.$NS"
              echo "  Port: 5432"
              echo ""
              read -p "Enter your external PostgreSQL host (e.g., 192.168.1.100 or postgres.example.com): " external_host
              
              if [ -z "$external_host" ]; then
                  echo "Error: Host cannot be empty. Please run the script again and provide a valid host."
                  exit 1
              fi
              # Hostname / IPv4 / IPv6 characters only: anything else (quotes,
              # spaces, '/', '&', '\\') would break the YAML or the sed below.
              if ! [[ "$external_host" =~ ^[A-Za-z0-9._:-]+$ ]]; then
                  echo "Error: Invalid host '$external_host'. Use a hostname or IP address (letters, digits, '.', '-', ':')."
                  exit 1
              fi
              
              echo ""
              read -p "Enter your external PostgreSQL port [5432]: " external_port
              
              # Set default port if empty
              if [ -z "$external_port" ]; then
                  external_port=5432
                  echo "Using default port: 5432"
              fi
              
              # Validate port number
              if ! [[ "$external_port" =~ ^[0-9]{1,5}$ ]] || [ $((10#$external_port)) -lt 1 ] || [ $((10#$external_port)) -gt 65535 ]; then
                  echo "Error: Invalid port number. Port must be a number between 1 and 65535."
                  exit 1
              fi
              external_port=$((10#$external_port))
              
              echo ""
              echo "Updating $VALUES_NAME with external PostgreSQL configuration:"
              echo "  Host: $external_host"
              echo "  Port: $external_port"
              
              # Update all host entries in the values file. Patterns are anchored to
              # the whole `host:` / `port:` line so they cannot hit other keys or values.
              # Escape sed replacement metacharacters (defence in depth; the host was
              # already validated above).
              external_host_sed=$(printf '%s' "$external_host" | sed -e 's/[\\/&]/\\&/g')
              sed -i "s/^\([[:space:]]*host:\) \"[^\"]*\"[[:space:]]*\$/\1 \"$external_host_sed\"/" "$VALUES"

              # Update all port entries in the values file
              sed -i "s/^\([[:space:]]*port:\) [0-9][0-9]*[[:space:]]*\$/\1 $external_port/" "$VALUES"
              verify_init_values "$external_host" "$external_port"
              
              echo "✓ Updated $VALUES_NAME with external PostgreSQL host: $external_host and port: $external_port"
              echo ""
              break
              ;;
          *)
              echo "Invalid option. Please enter 1 or 2."
              ;;
      esac
  done
  
  while true; do
      read -p "CAUTION: all existing data in namespace $NS will be lost. Are you sure?(Y/n)" yn
      if [ $yn = "Y" ]
        then
          echo Removing any existing installation
          helm -n $NS delete postgres-init || true
          echo Initializing DB
          helm -n $NS install postgres-init mosip/postgres-init -f "$VALUES" --version $CHART_VERSION --wait --wait-for-jobs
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
initialize_db   # calling function
