#!/bin/bash
# Installs regclient Downloader
## Usage: ./install.sh [kubeconfig]
#
# Optional env:
#   REGCLIENT_LAST_UPDATED  If set (yyyyMMddHHmmss), used as lastUpdated without prompting.
#                           On same-version redeploy this overrides the stored date (e.g. to backdate a force update).

if [ $# -ge 1 ] ; then
  export KUBECONFIG=$1
fi

NS=regclient
CHART_VERSION=12.0.3
RELEASE_NAME=regclient

echo Create $NS namespace
kubectl create ns $NS

# Value hard-coded by older charts; it must never be carried over on redeploy (it forces every update).
LEGACY_LAST_UPDATED=20200729125958

# Reads .regclient.version from a YAML file (block/flow mappings and tagged scalars).
# Requires yq v4 or python3 with PyYAML when values.yaml is present. Returns non-zero on failure.
function yaml_get_regclient_version() {
  local file=$1
  local out=""
  if command -v yq >/dev/null 2>&1; then
    if ! out=$(yq eval -r '.regclient.version // ""' "$file" 2>/dev/null); then
      echo "ERROR: cannot parse $file as YAML; EXITING." >&2
      return 1
    fi
    [[ "$out" == "null" ]] && out=""
    printf '%s' "$out"
    return 0
  fi
  if python3 -c 'import yaml' >/dev/null 2>&1; then
    if ! out=$(python3 - "$file" <<'PY'
import sys
import yaml
path = sys.argv[1]
try:
    with open(path) as fh:
        data = yaml.safe_load(fh)
except Exception as exc:
    print(f"ERROR: cannot parse {path}: {exc}", file=sys.stderr)
    sys.exit(1)
if data is None:
    print("")
    sys.exit(0)
if not isinstance(data, dict):
    print(f"ERROR: {path} root must be a mapping; EXITING.", file=sys.stderr)
    sys.exit(1)
reg = data.get("regclient")
if reg is None:
    print("")
    sys.exit(0)
if not isinstance(reg, dict):
    print(f"ERROR: regclient in {path} must be a mapping; EXITING.", file=sys.stderr)
    sys.exit(1)
version = reg.get("version")
print("" if version is None else str(version))
PY
); then
      return 1
    fi
    printf '%s' "$out"
    return 0
  fi
  echo "ERROR: parsing $file requires yq (v4) or python3 with PyYAML; EXITING." >&2
  return 1
}

# Chart defaults from `helm show values` are block-form; awk is enough (skips YAML tags like !!str).
function chart_default_regclient_version() {
  local tmp version=""
  tmp=$(mktemp)
  if ! helm show values mosip/regclient --version "$CHART_VERSION" >"$tmp" 2>/dev/null; then
    rm -f "$tmp"
    echo "ERROR: cannot read chart defaults for mosip/regclient --version $CHART_VERSION; EXITING." >&2
    return 1
  fi
  version=$(awk '
    /^regclient:/ {r=1; next}
    r && /^[^[:space:]#]/ {r=0}
    r && /^[[:space:]]+version:/ {
      for (i=2; i<=NF; i++) {
        if ($i ~ /^!!/) continue
        gsub(/["'\''\r]/, "", $i)
        if ($i != "") { print $i; exit }
      }
    }' "$tmp")
  rm -f "$tmp"
  printf '%s' "$version"
}

# Target version Helm will deploy: chart default, overridden by optional values.yaml.
# Does not fall back to the currently deployed version.
function resolve_target_regclient_version() {
  local version="" override=""
  version=$(chart_default_regclient_version) || return 1
  if [[ -f values.yaml ]]; then
    if ! override=$(yaml_get_regclient_version values.yaml); then
      return 1
    fi
    if [[ -n "$override" ]]; then
      version=$override
    fi
  fi
  printf '%s' "$version"
}

# Validates a yyyyMMddHHmmss timestamp without GNU/BSD-specific date flags.
function is_valid_last_updated() {
  local v=$1
  # Also reject the legacy hard-coded chart value so the prompt can retry before Helm fails.
  [[ "$v" =~ ^[0-9]{14}$ && "$v" != "$LEGACY_LAST_UPDATED" ]] || return 1
  local y=$((10#${v:0:4})) m=$((10#${v:4:2})) d=$((10#${v:6:2}))
  local H=$((10#${v:8:2})) M=$((10#${v:10:2})) S=$((10#${v:12:2}))
  (( y >= 1970 && m >= 1 && m <= 12 && d >= 1 && H <= 23 && M <= 59 && S <= 59 )) || return 1
  local mdays=(0 31 28 31 30 31 30 31 31 30 31 30 31)
  if (( m == 2 )) && (( (y % 4 == 0 && y % 100 != 0) || (y % 400 == 0) )); then
    mdays[2]=29
  fi
  (( d <= mdays[m] ))
}

# Prompts for lastUpdated. Uses DEFAULT when the user presses Enter, REGCLIENT_LAST_UPDATED when set,
# or DEFAULT on non-interactive stdin / EOF. Exits after too many invalid attempts.
function prompt_last_updated() {
  local version=$1
  local default=$2
  local attempt=0
  local max_attempts=5
  local input=""

  if [[ -n "${REGCLIENT_LAST_UPDATED:-}" ]]; then
    if is_valid_last_updated "$REGCLIENT_LAST_UPDATED"; then
      LAST_UPDATED=$REGCLIENT_LAST_UPDATED
      echo "Using REGCLIENT_LAST_UPDATED=$LAST_UPDATED"
      return 0
    fi
    echo "ERROR: REGCLIENT_LAST_UPDATED='$REGCLIENT_LAST_UPDATED' is not a valid yyyyMMddHHmmss date; EXITING."
    exit 1
  fi

  if [[ ! -t 0 ]]; then
    LAST_UPDATED=$default
    echo "Non-interactive stdin; using lastUpdated=$LAST_UPDATED"
    return 0
  fi

  while (( attempt < max_attempts )); do
    attempt=$((attempt + 1))
    input=""
    if ! read -r -p "Enter lastUpdated (yyyyMMddHHmmss, client local wall-clock) for version $version [$default]: " input; then
      LAST_UPDATED=$default
      echo
      echo "No input (EOF); using lastUpdated=$LAST_UPDATED"
      return 0
    fi
    LAST_UPDATED=${input:-$default}
    if is_valid_last_updated "$LAST_UPDATED"; then
      return 0
    fi
    echo "Invalid value. Expected a valid date in yyyyMMddHHmmss format (14 digits), not the legacy 20200729125958. Attempt $attempt/$max_attempts."
  done
  echo "ERROR: too many invalid lastUpdated attempts; EXITING."
  exit 1
}

function installing_regclient() {
  echo Istio label
  kubectl label ns $NS istio-injection=enabled --overwrite
  helm repo update

  echo Copy configmaps
  sed -i 's/\r$//' copy_cm.sh
  ./copy_cm.sh

  REGCLIENT_HOST=$(kubectl get cm global -o jsonpath={.data.mosip-regclient-host})
  INTERNAL_HOST=$(kubectl get cm global -o jsonpath={.data.mosip-api-internal-host})
  HEALTH_URL=https://$INTERNAL_HOST/v1/syncdata/actuator/health

  VALUES_FILE_ARGS=""
  if [[ -f values.yaml ]]; then
    VALUES_FILE_ARGS="-f values.yaml"
  fi

  # lastUpdated is published in maven-metadata.xml and is the start date from which the client
  # counts mosip.registration.softwareUpdateCheck_configured_frequency days before forcing the update.
  # The client parses the 14 digits with Calendar.getInstance() (each machine's local timezone).
  if ! CURRENT_METADATA=$(kubectl -n "$NS" get cm -l "app.kubernetes.io/instance=${RELEASE_NAME}" -o jsonpath='{range .items[*]}{.data.maven-metadata\.xml}{end}'); then
    echo "ERROR: cannot read deployed regclient ConfigMap metadata; EXITING." >&2
    exit 1
  fi
  if [[ -z "$CURRENT_METADATA" ]]; then
    if ! CURRENT_METADATA=$(kubectl -n "$NS" get cm "$RELEASE_NAME" --ignore-not-found -o jsonpath='{.data.maven-metadata\.xml}'); then
      echo "ERROR: cannot read deployed regclient ConfigMap metadata; EXITING." >&2
      exit 1
    fi
  fi
  CURRENT_VERSION=$(echo "$CURRENT_METADATA" | sed -n 's:.*<version>\(.*\)</version>.*:\1:p' | head -1)
  CURRENT_LAST_UPDATED=$(echo "$CURRENT_METADATA" | sed -n 's:.*<lastUpdated>\([0-9]*\)</lastUpdated>.*:\1:p' | head -1)

  NEW_VERSION=$(resolve_target_regclient_version) || exit 1
  # Keep the stored date only when we know Helm will deploy the same version.
  # If the target version is unknown, do not assume it matches CURRENT_VERSION.
  VERSION_LABEL=${NEW_VERSION:-"(unknown version)"}

  if [[ -n "$NEW_VERSION" && -n "$CURRENT_VERSION" && "$CURRENT_VERSION" == "$NEW_VERSION" && "$CURRENT_LAST_UPDATED" != "$LEGACY_LAST_UPDATED" ]] && is_valid_last_updated "$CURRENT_LAST_UPDATED"; then
    if [[ -n "${REGCLIENT_LAST_UPDATED:-}" ]]; then
      prompt_last_updated "$VERSION_LABEL" "$CURRENT_LAST_UPDATED"
    else
      LAST_UPDATED=$CURRENT_LAST_UPDATED
      echo "Version $NEW_VERSION is already deployed; keeping existing lastUpdated=$LAST_UPDATED"
      echo "(Set REGCLIENT_LAST_UPDATED to override, e.g. to backdate and force the update.)"
    fi
  else
    DEFAULT_LAST_UPDATED=$(date +%Y%m%d%H%M%S)
    prompt_last_updated "$VERSION_LABEL" "$DEFAULT_LAST_UPDATED"
  fi

  # Published 12.0.3 still hard-codes legacy lastUpdated. Fail closed unless the
  # resolved chart actually renders the selected date (registration-client #849).
  RENDERED=$(helm -n "$NS" template "$RELEASE_NAME" mosip/regclient \
    $VALUES_FILE_ARGS \
    --set regclient.upgradeServerUrl=https://$REGCLIENT_HOST \
    --set regclient.healthCheckUrl=$HEALTH_URL \
    --set regclient.hostName=$INTERNAL_HOST \
    --set-string regclient.lastUpdated="$LAST_UPDATED" \
    --set istio.host=$REGCLIENT_HOST \
    --version "$CHART_VERSION") || {
    echo "ERROR: helm template failed for mosip/regclient --version $CHART_VERSION; EXITING." >&2
    exit 1
  }
  # Avoid `echo | grep -q` under pipefail: grep -q can SIGPIPE on large renders.
  if [[ "$RENDERED" != *"<lastUpdated>${LAST_UPDATED}</lastUpdated>"* ]]; then
    echo "ERROR: chart mosip/regclient:$CHART_VERSION does not honour regclient.lastUpdated=$LAST_UPDATED (legacy hard-coded date?). Use a chart published with registration-client #849; EXITING." >&2
    exit 1
  fi

  echo Installing reg client downloader. This may take a few minutes ..
  helm -n $NS upgrade --install $RELEASE_NAME mosip/regclient \
    $VALUES_FILE_ARGS \
    --set regclient.upgradeServerUrl=https://$REGCLIENT_HOST \
    --set regclient.healthCheckUrl=$HEALTH_URL \
    --set regclient.hostName=$INTERNAL_HOST \
    --set-string regclient.lastUpdated="$LAST_UPDATED" \
    --set istio.host=$REGCLIENT_HOST \
    --wait \
    --version $CHART_VERSION

  echo Get your download url from here
  echo https://$REGCLIENT_HOST/
  return 0
}

# set commands for error handling.
set -e
set -o errexit   ## set -e : exit the script if any statement returns a non-true return value
set -o nounset   ## set -u : exit the script if you try to use an uninitialised variable
set -o errtrace  # trace ERR through 'time command' and other functions
set -o pipefail  # trace ERR through pipes
installing_regclient   # calling function
