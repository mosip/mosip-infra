#!/bin/bash
# Script to initialize the DB. 
## Usage: ./init_db.sh [kubeconfig]

if [ $# -ge 1 ] ; then
  export KUBECONFIG=$1
fi

# Fail if any `host:` / `port:` line in init_values.yaml does not hold the
# expected value afterwards (e.g. a line in a format the sed patterns don't
# match, such as an unquoted host or a trailing comment), instead of
# reporting success with some entries left on the old host.
function verify_init_values() {
  local want_host=$1 want_port=$2 bad
  bad=$(grep -nE '^[[:space:]]*(host|port):' init_values.yaml \
        | grep -vE "^[0-9]+:[[:space:]]*host: \"${want_host//./\\.}\"\$" \
        | grep -vE "^[0-9]+:[[:space:]]*port: ${want_port}\$" || true)
  if [ -n "$bad" ]; then
    echo "Error: these init_values.yaml lines were not updated (unexpected format). Fix them by hand and re-run:"
    echo "$bad"
    exit 1
  fi
}

function initialize_db() {
  NS=postgres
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
              echo "Updating init_values.yaml with container PostgreSQL configuration:"
              echo "  Host: postgres-postgresql.postgres"
              echo "  Port: 5432 (default)"
              
              # Update all host entries to container default
              sed -i 's/^\([[:space:]]*host:\) "[^"]*"[[:space:]]*$/\1 "postgres-postgresql.postgres"/' init_values.yaml
              
              # Update all port entries to container default
              sed -i 's/^\([[:space:]]*port:\) [0-9][0-9]*[[:space:]]*$/\1 5432/' init_values.yaml
              verify_init_values "postgres-postgresql.postgres" 5432
              
              echo "✓ Updated init_values.yaml with container PostgreSQL settings"
              echo ""
              break
              ;;
          2)
              echo ""
              echo "You are using external PostgreSQL."
              echo "Please provide the connection details for your external PostgreSQL server."
              echo "Current configuration in init_values.yaml:"
              echo "  Host: postgres-postgresql.postgres"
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
              echo "Updating init_values.yaml with external PostgreSQL configuration:"
              echo "  Host: $external_host"
              echo "  Port: $external_port"
              
              # Update all host entries in init_values.yaml. Patterns are anchored to
              # the whole `host:` / `port:` line so they cannot hit other keys or values.
              # Escape sed replacement metacharacters (defence in depth; the host was
              # already validated above).
              external_host_sed=$(printf '%s' "$external_host" | sed -e 's/[\\/&]/\\&/g')
              sed -i "s/^\([[:space:]]*host:\) \"[^\"]*\"[[:space:]]*\$/\1 \"$external_host_sed\"/" init_values.yaml

              # Update all port entries in init_values.yaml
              sed -i "s/^\([[:space:]]*port:\) [0-9][0-9]*[[:space:]]*\$/\1 $external_port/" init_values.yaml
              verify_init_values "$external_host" "$external_port"
              
              echo "✓ Updated init_values.yaml with external PostgreSQL host: $external_host and port: $external_port"
              echo ""
              break
              ;;
          *)
              echo "Invalid option. Please enter 1 or 2."
              ;;
      esac
  done
  
  while true; do
      read -p "CAUTION: all existing data will be lost. Are you sure?(Y/n)" yn
      if [ $yn = "Y" ]
        then
          echo Removing any existing installation
          helm -n $NS delete postgres-init || true
          echo Initializing DB
          helm -n $NS install postgres-init mosip/postgres-init -f init_values.yaml --version $CHART_VERSION --wait --wait-for-jobs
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
