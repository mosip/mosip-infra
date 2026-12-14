# Postgres installation on Kubernetes cluster

Scripts and values to install Postgres, create the MOSIP DBs, and upgrade them. Each step has its own folder and README.

| Folder | What it does | Run |
|---|---|---|
| this folder | Installs Postgres in the cluster, or [on VMs with Ansible](#option-2-external-postgresql-deployment-using-ansible) | `./install.sh` |
| [postgres-init](postgres-init/README.md) | Creates the MOSIP DBs, users and roles | `postgres-init/postgres-init.sh` |
| [postgres-upgrade](postgres-upgrade/README.md) | Upgrades or rolls back the DBs from one MOSIP version to another | `postgres-upgrade/postgres-upgrade.sh` |

In order, for a new install: `./install.sh`, then `postgres-init/postgres-init.sh`. For an upgrade: `postgres-upgrade/postgres-upgrade.sh`.

The scripts can be run from any folder: their default values files are the ones next to them. Each takes the namespace as `NS` (default `postgres`) and a kubeconfig as its first argument, for example:
```sh
NS=postgres ./postgres-init/postgres-init.sh
```
The MOSIP services read the DB Secrets and the `postgres-setup-config` ConfigMap from the `postgres` namespace, for example `mosip/config-server/copy_secrets.sh` and `external/iam/copy_secrets.sh`. Use another `NS` only for a Postgres of its own, such as one to test an upgrade.

| File in this folder | What it is |
|---|---|
| `install.sh` | Installs Postgres and its gateway |
| `delete.sh` | Deletes them, and Postgres's PVC |
| `values.yaml` | Postgres values |
| `istio-addons-values.yaml` | Gateway values, such as its host and port |
| `nginx/` | For an Nginx Ingress gateway instead of Istio |
| `ansible/` | Installs Postgres on a VM instead |

## Installation Options

### Option 1: Kubernetes-based Installation (Default)
```sh
./install.sh
```

Note:
  * A random password will get assigned for `postgres` user if you have not specified a password. The password may be obtained from Rancher console.
  * Make sure that values.yaml and istio-addons-values.yaml files are updated before installation.
  * Set these, if needed, in front of the command: `NS` (the namespace, default `postgres`), `VALUES` and `ISTIO_VALUES` (default: the files in this folder).


### Option 2: External PostgreSQL Deployment using Ansible

For production-grade external PostgreSQL deployment on dedicated VMs, use the **ansible** directory which provides automated, secure PostgreSQL installation with Kubernetes integration.

#### Quick Start (3 Simple Steps)
```bash
cd ansible/

# 1. Configure your VM inventory
./setup-vm-inventory.sh

# 2. Deploy PostgreSQL with secure setup
./run-postgresql-playbook.sh

# 3. Verify installation
./check-postgresql-status.sh
```

For detailed instructions and advanced configuration options, see: [`ansible/README.md`](ansible/README.md)

## Test
* Make sure docker is running from machine you are testing.
* Postgres is accessible over "internal" channel, i.e. over Wireguard.  Make sure you have the Wireguard setup along with credentials to connect to internal load balancer.
* Connect to postgres:
```sh
docker run -it --rm postgres psql -h <hostname pointing to load balancer> -U postgres -p 5432
```

## Initialize DB
See [postgres-init](postgres-init/README.md).

## Delete
Note that PVC and PV are not deleted after helm delete.  So if you would like to postgres again, make sure you delete PVC and PV.
```sh
./delete.sh
```

## DB export

* Export all DB's to a single file via below command:
  ```
  pg_dumpall -c --if-exists -h <HOSTNAME> -p <PORT-NUMBER> -U <USERNAME> -f <BACKUP_FILE_NAME>.dump
  ```

## DB import

* Import DB's from backup file via below command:
  ```
  psql -h <HOSTNAME> -p <PORT-NUMBER> -U <USERNAME> -f <BACKUP_FILE_NAME>.dump
  ```

## DB Upgrade
See [postgres-upgrade](postgres-upgrade/README.md).

## Troubleshooting
* If you face login issues even when the password entered is correct, it could be due to previous PVC, and PV.  Delete them, but exercise caution as this will delete all persistent data.
* If you face below error while importing db's.
  ```
  psql:all-db-backup.dump:139: ERROR:  option "locale" not recognized                                             
  LINE 1: ...late1 WITH TEMPLATE = template0 ENCODING = 'UTF8' LOCALE = '...
  ```
  Then replace `LOCALE` with `LC_COLLATE` in `<BACKUP_FILE_NAME>.dump` file via sed command.
  ```
  sed -i 's/LOCALE/LC_COLLATE/g' <BACKUP_FILE_NAME>.dump
  ```
