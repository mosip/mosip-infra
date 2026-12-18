# Keycloak

## Introduction
An organisation may use any OAuth 2.0 compliant Identity Access Management (IAM) system with MOSIP.  Here we provide k8s installation procedure for **Keycloak** which is the default supported IAM with MOSIP.

- It is recommended to have two seperate installations of keycloak;
  1. One for organisation wide access to Rancher in order to access different clusters there which is already installed [here](../../rancher/keycloak/README.md). It is installed in the rancher cluster the same will be only one throughout the organisation.
  1. Second installation of keycloak will be in the MOSIP cluster as external dependency for every MOSIP cluster. This will be used by MOSIP modules for authentication and authorization.

## Prerequisites
The `install.sh` script here assumes that configmap `global` is already there in the default namespace. 

## Install
* Use the `install.sh` provided in this directory. This will install Keycloak as bitnami helm chart. 
* To further configure `values.yaml` and for any other info, refer [here](https://github.com/bitnami/charts/tree/master/bitnami/keycloak). 
```
$ ./install.sh <kubeconfig file for this cluster>
```

Note: 
* Make sure that values.yaml and istio-addons-values.yaml files are updated before installation.
* Bitnami keycloak chart here installs postgres too.  If you already have an external postgres DB, point to the same while installing.
* For postgres persistence the chart uses default storage class available with the cluster.
* While deleting helm chart note that PVC, PV do not get removed for Statefulset. This also means that passwords will be same as before. Delete them explicity if you need to. CAUTION: all persistent data will be erased if you delete PV.
* To retain data even after PV deletion use a storage class that supports "Retain".  On AWS, you may install `gp2-retain` storage class given here and specify the same while installing Keycloak helm chart.

## External PostgreSQL Database
`install.sh` prompts for the database to use before installing the chart:
1. **Bundled in-cluster PostgreSQL** (default) -- unchanged behavior, installed as part of the `mosip/keycloak` chart.
2. **Existing shared external PostgreSQL server** -- points Keycloak at the same external Postgres server the rest of MOSIP's modules use (see [../postgres/README.md](../postgres/README.md)), instead of running a dedicated in-cluster Postgres pod for Keycloak.

If you choose option 2, you're then asked whether to reuse this cluster's existing DB host/port config and superuser credential (`postgres-setup-config` ConfigMap / `postgres-postgresql` Secret, copied from the `postgres` namespace via `copy_cm.sh`/`copy_secrets.sh`), or provide your own host/port/superuser details plus an existing Secret already present in the `keycloak` namespace. When reusing, the host/port are read from `mosip-database-hostname-override` / `mosip-database-port-override` (in-cluster Postgres chart) or, if those are absent, `postgres-host` / `postgres-port` (written by the Ansible external-Postgres playbook); the install aborts if the host or port is still empty. The copied `postgres-postgresql` superuser Secret is removed from the `keycloak` namespace when `install.sh` exits, whether it succeeds or fails.

Either way, the Keycloak database user gets a **dedicated password** -- it is never the same password shared by other MOSIP modules' database users (`db-common-secrets`). This is generated only once, the first time `install.sh` runs and finds no `keycloak-db-credentials` Secret in the `keycloak` namespace; every later run reuses whatever password is already in that Secret rather than regenerating it. There is no automatic credential rotation -- to rotate the password, delete the `keycloak-db-credentials` Secret yourself (the next `install.sh` run will then generate a new one and sync it to the database role via `keycloak-db-init`). `install.sh` uses `helm install`, so remove the existing release with `./delete.sh` before re-running it; the reinstall then starts Keycloak with the new password.

The database, role, and grants are then created via a one-shot Job (`keycloak-db-init-job.yaml`), which checks whether the database/role already exist and skips creating them if so (safe to re-run). `install.sh` waits up to 900 seconds for the Job (set `KEYCLOAK_DB_INIT_TIMEOUT` to change this) and aborts if the Job fails, its pod cannot start (a config error such as a wrong Secret key fails at once; an image-pull error after 2 minutes), or that time runs out. If this Job fails, it is left as `Failed` for inspection (`kubectl logs -n keycloak job/keycloak-db-init`) rather than the install script attempting to recover automatically -- same behavior as other one-shot init jobs in this repo.

The Job only creates an empty database, role, and grants -- it does not copy any existing data from the bundled PostgreSQL PVC.

### Migration from bundled PostgreSQL
Before selecting external PostgreSQL for an existing Keycloak installation:
1. Stop Keycloak so nothing writes to the database during the move, but keep the bundled PostgreSQL running for the export. Keep Keycloak stopped until step 7; any change made after the export (for example a password reset) would otherwise be lost.
   `kubectl scale` does not wait, so wait until every Keycloak pod is gone before exporting (a terminating pod can still commit a change):
   ```
   kubectl -n keycloak scale statefulset keycloak --replicas=0
   while kubectl -n keycloak get pods -l app.kubernetes.io/name=keycloak -o name | grep -q .; do sleep 5; done
   ```
2. Export the bundled Keycloak PostgreSQL database (custom format) into a file only you can read, since it holds realm data and credentials, e.g.:
   ```
   (umask 077; kubectl -n keycloak exec keycloak-postgresql-0 -- \
     bash -c 'PGPASSWORD="$POSTGRES_PASSWORD" pg_dump -U bn_keycloak -d bitnami_keycloak -Fc' > keycloak.dump)
   ```
3. On the external server, create the `bn_keycloak` role and an empty `bitnami_keycloak` database owned by it, as a superuser. The restore needs the role to exist; `install.sh` later sets the role's password from the `keycloak-db-credentials` Secret.
   ```
   CREATE ROLE bn_keycloak LOGIN;
   CREATE DATABASE bitnami_keycloak OWNER bn_keycloak ENCODING 'UTF8';
   ```
4. Restore the export as a superuser, making `bn_keycloak` the owner of every restored object (Keycloak must own its tables to run schema upgrades):
   ```
   pg_restore -h <external-host> -p <port> -U postgres -d bitnami_keycloak --no-owner --role=bn_keycloak keycloak.dump
   ```
5. Validate the restored Keycloak schema and required realm data.
6. Remove the existing Keycloak release with `./delete.sh` (`install.sh` uses `helm install` and fails if the `keycloak` release already exists).
7. Run `install.sh` with external PostgreSQL only after validation succeeds. This starts Keycloak again, now on the external database.
8. Delete `keycloak.dump` once the migration is confirmed (`shred -u keycloak.dump` or `rm -f keycloak.dump`).

## Existing Keycloak
* In case you have not installed Keycloak by above method, and already have an instance running, make sure Kubernetes configmap and secret is created in namespace `keycloak` as expected in [keycloak-init](https://github.com/mosip/mosip-helm/blob/develop/charts/keycloak-init/values.yaml):
  ```
  keycloak:
    host:
      existingConfigMap: keycloak-host
      key: keycloak-host-url
    admin:
      userName:
        existingConfigMap: keycloak-env-vars
        key: KEYCLOAK_ADMIN_USER
      secret:
        existingSecret: keycloak
        key: admin-password
  ```

## Secret change
In case you change admin password directly from console, then update the secret as well:
```
$ ./update_secret.sh <admin new password> <kubeconfig file for this cluster>
```
You may get the current admin password:
```
$ ./get_pwd.sh <kubeconfig file for this cluster>
```

## Keycloak docker version
TODO: The keycloak docker version in `values.yaml` is an older version as the version 12.04 (latest bitnami) was crashing for `userinfo` request for client (like mosip-prereg-client). Watch latest bitnami release and upgrade 13+ version when available.

## Keycloak Init
To populate base data of MOSIP, run Keycloak Init job:
```
$ ./keycloak_init.sh <kubeconfig file for mosip cluster>
```

## Frontend URL
- Navigate to keycloak admin console.
- Navigate to `Mosip` realm.
- Configure *Frontend URL* property in *Realm Settings* page. Value for the frontend url should be: `https://<mosip-iam-external-host>/auth`. Eg: `https://iam.sandbox.mosip.net/auth`.
- Save it.

Automated this as part of keycloak-init

## Enable Multi Languages in keycloak
- Navigate to the keycloak admin console.
- Navigate to `Mosip` realm.
- Navigate to `Realms Settings` ----> `Themes`.
- Enable `Internationalization Enabled`.
- Set languages in `Supported Locales`.
- Click on `Save`.
  ![keycloak-1.png](../../docs/images/keycloak-1.png)
- Confirm via checking languages in `Mosip` admin login page `https://iam.sandbox.xyz.net/auth/admin/mosip/console/`.
  ![img.png](../../docs/images/keycloak-2.png)

TODO: Automate this as part of keycloak-init

## EXPORT 

### Export from Jboss keycloak 9.0.0

* Copy `export.sh` to the console machine of the specific environment and run the `export.sh`. <br>
  Make sure the console has Kubernetes cluster access.
  ```sh
  ./export.sh
  ```
  ```
  Provide kubernetes cluster config file path : <k8s-cluster-config-file>
  Provide keycloak namespace ( Default namespace: default ) : <namespace-of-keycloak>
  Provide directory location for export files ( Default Location: current directory ) : <path-to-export-keycloak-files>
  Created Export Directory : <path-to-export-keycloak-files>
  Provide "No of users per file" ( Default: 1000, Recommended value: total number of users ) : <total-no-of-keycloak-users>
  ```
* Press `ctrl+c` once after `Export finished successfully` displayed.
  ```
  18:07:06,903 INFO  [org.keycloak.services] (ServerService Thread Pool -- 62) KC-SERVICES0035: Export finished successfully
  ```
* Copy exports files from console machine to your local.

### Export from Bitnami keycloak ( Helm/chart Version: 7.1.18 )
* Set the `KEYCLOAK_EXTRA_ARGS` as an environmental variable in "keycloak" statefulSets to export realm & its users.
* Set the value for `-Dkeycloak.migration.usersPerFile` ( Recommended value: total number of users ) to the below environmental variable value.
  ```
  name: KEYCLOAK_EXTRA_ARGS
  value: '-Dkeycloak.profile.feature.upload_scripts=enabled -Dkeycloak.migration.action=export -Dkeycloak.migration.provider=dir -Dkeycloak.migration.realmName=mosip -Dkeycloak.migration.usersExportStrategy=DIFFERENT_FILES -Dkeycloak.migration.usersPerFile=<TOTAL-NUMBER-OF-USERS> -Dkeycloak.migration.file=/'
  ```
* Wait till the application is up and running.
* Keycloak will be exported to location `/opt/bitnami/keycloak/standalone/keycloak-export/`.
* Copy the `keycloak-export` directory from the above location to your local via the `kubectl cp` command.

## IMPORT

### Import to Bitnami Keycloak ( Helm chart version: 7.1.18 )
* If already existing keycloak is running, set the environmental variable `KEYCLOAK_EXTRA_ARGS=-Dkeycloak.profile.feature.upload_scripts=enabled` to enable the import feature.
* Run `install.sh` to deploy keycloak with the import feature enabled.
  ```sh
  ./install.sh
  ```

### Import Realm via Keycloak UI
* Login to keycloak Admin console, Navigate `Master` realm and Click on `Add Realm`.
* Click on the `select file` to Import the keycloak realm. Select keycloak exported realm JSON file.
* Set realm name to `mosip` and click on `create`.
  ![keycloak-4.png](../../docs/images/keycloak-4.png)

### Import Users via Keycloak UI
* Login to keycloak Admin console, Navigate to `Mosip` realm.
* Click on `Import` ---> Select `Exported json file` and click on `Import`.
  ![keycloak-3.png](../../docs/images/keycloak-3.png)

### IMPORT INIT

* Update realm, roles, clients, & service account client roles details in `import-init-values.yaml`.
* run `import-init.sh`
  ```sh
  ./import-init.sh
  ```
