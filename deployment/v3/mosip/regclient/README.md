# Regclient 

## Introduction
The chart here installs a regclient downloader accessed over an http URL. 

## Install
* Make sure global configmap contains the url for regclient host e.g. `regclient.sandbox.xyz.net`.
* The url must point to your internal loadbalancer as regclient will typically not be open to public.
* To install registration-client.
```sh
./install.sh
```
* `install.sh` asks for `regclient.lastUpdated` (see below). Press Enter to use the default (current date/time on the operator machine) or enter a value in `yyyyMMddHHmmss` format. Invalid values are rejected (after a few attempts the script exits).
* If the same `regclient.version` is already deployed, the existing `lastUpdated` is kept. To override it (fix a typo, or backdate to force an update), set `REGCLIENT_LAST_UPDATED=yyyyMMddHHmmss` before running `install.sh`.
* Non-interactive / CI runs: set `REGCLIENT_LAST_UPDATED=yyyyMMddHHmmss`, or let the script use the default (now, or the stored date on same-version redeploy) when stdin is not a TTY.

## regclient.lastUpdated
`regclient.lastUpdated` is published as `<lastUpdated>` in `/registration-client/maven-metadata.xml`, served to clients by the upgrade server. It is the date from which the version is considered available.

Impact on `mosip.registration.softwareUpdateCheck_configured_frequency` (in `registration-default.properties`, in days):
* When the server `<version>` differs from the client version, the client counts the days since `lastUpdated`.
* If fewer days than `softwareUpdateCheck_configured_frequency` have passed, the operator can choose "Update later" and continue registrations.
* Once that many days have passed, the update is forced: "Update later" is ignored and registrations (New, UIN update, Lost UIN, Correction) are blocked until the client is updated.

Timezone:
* The registration client parses the 14 digits with `Calendar.getInstance()` (each machine's **local** timezone), not UTC.
* Treat `lastUpdated` as a **wall-clock** timestamp in the clients' timezone (usually the country's civil time). The install default is `date +%Y%m%d%H%M%S` on the operator machine; run the install from a host in the same timezone as the clients, or enter the intended local wall-clock value explicitly.

Choosing the value:
* Use the date from which clients are expected to start updating, normally the deployment date (the default). Operators then get the full `softwareUpdateCheck_configured_frequency` days of grace.
* An older date shortens the grace period. A date older than `softwareUpdateCheck_configured_frequency` days forces the update immediately. A country can use this deliberately for a mandatory update.
* Do not leave it hard-coded or very old, or every client is forced to update at once. Redeploying the same version must not change it, otherwise the grace period restarts. `install.sh` preserves it for you (override with `REGCLIENT_LAST_UPDATED`).
* `regclient.version` (chart default, optional `values.yaml`, or `--set`) must exactly match the client build version (e.g. `1.3.0` vs `1.3.0-SNAPSHOT`). Any mismatch is treated as an update.
* **First install:** the chart fails if `regclient.lastUpdated` is empty or not exactly 14 digits. Use `--set-string regclient.lastUpdated=20260101000000`. In a values file, quote it (`lastUpdated: "20260101000000"`); an unquoted number is rendered in scientific notation and is rejected.
* **Same-version upgrade without the value:** the chart may reuse `<lastUpdated>` from the existing ConfigMap (via Helm `lookup`). On a version change, explicitly supply a new `lastUpdated`; the chart may otherwise reuse the existing date. Fresh installs and `helm template` without a cluster still require the value.
* Deployments done with older charts carry the legacy value `20200729125958`. The chart and `install.sh` reject that value and require a new date.
* Chart version stays `12.0.3` (branch convention). Published `12.0.3` still hard-codes legacy `lastUpdated` until a chart republished with registration-client #849 is available; `install.sh` fails closed if the resolved chart does not render the selected date. After that publish, first installs must pass `regclient.lastUpdated`; same-version upgrades can omit it; on a version change, supply a new date.
* The existing date is read from the release ConfigMap (label `app.kubernetes.io/instance=<release>`). If the release is deleted (`delete.sh`), it is lost and asked again on the next install.

## Restart
* To restart registration-client.
```sh
./restart.sh
```
## Delete
* To delete registration-client.
```sh
./delete.sh
```
## Download
The download URL will be available at `https://your-reglient-host`. Example: `https://reglient.sandbox.xyz.net`.

## Customization
Optional `values.yaml` (from `values.yaml.sample`) is picked up automatically by `install.sh` when present (`-f values.yaml`). For `install.sh`, set `regclient.version` in that file and use `REGCLIENT_LAST_UPDATED` for the timestamp. Only direct Helm commands, such as the example below, accept `--set` / `--set-string` overrides.

1. Add variables in the `extraEnvVars` section of `values.yaml.sample`.
2. Rename `values.yaml.sample` to `values.yaml`.
3. Run `./install.sh` (or the helm example below).

```
# Set REGCLIENT_LAST_UPDATED explicitly before running (yyyyMMddHHmmss wall-clock).
# Fresh install / version change: e.g. REGCLIENT_LAST_UPDATED=$(date +%Y%m%d%H%M%S)
# Same-version redeploy: set it to the stored ConfigMap <lastUpdated> (do not default to date(1)).
: "${REGCLIENT_LAST_UPDATED:?Set the stored date for a same-version redeploy, or a new date for a new version}"
helm -n $NS upgrade --install regclient mosip/regclient \
  --set regclient.upgradeServerUrl=https://$INTERNAL_HOST \
  --set regclient.healthCheckUrl=$HEALTH_URL \
  --set regclient.hostName=$INTERNAL_HOST \
  --set-string regclient.lastUpdated="$REGCLIENT_LAST_UPDATED" \
  --set istio.host=$REGCLIENT_HOST \
  --wait \
  -f values.yaml \
  --version $CHART_VERSION
```
  
## Set up of regclient
Follow the guide [here](https://github.com/mosip/registration-client/blob/develop/README.md)
