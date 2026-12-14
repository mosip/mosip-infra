# Postgres init

Creates the MOSIP DBs, their users and roles, with the [postgres-init chart](https://github.com/mosip/postgres-init/tree/develop/helm/postgres-init). Postgres must be running first: see [Postgres](../README.md).

| File | What it is |
|---|---|
| `postgres-init.sh` | Installs the chart, which runs one Job per DB |
| `values.yaml` | Which DBs to create, and where |
| `generate-secret.py` | Writes the Secrets that the charts read, see [below](#db-commons-secret-and-postgres-postgresql-secret-creation) |
| `sql/` | `drop.sql` and `terminate_sessions.sql`: SQL to drop the DBs and roles, or end the sessions of a DB, by hand. **For development and testing only** |

## Initialize DB
* Review `values.yaml` for which DBs you would like to initialize.
* Run init postgres helm chart to create necessary DB, users, roles etc:
```sh
./postgres-init.sh
```
Be aware of version of helm chart corresponding to mosip version.

The script asks whether Postgres runs in the cluster or outside it, and sets `host` and `port` of every DB in `values.yaml` to match: `postgres-postgresql.<namespace>` and 5432, or the host and port you give.

Set these, if needed, in front of the command: `NS` (the namespace of Postgres, default `postgres`) and `VALUES` (default: `values.yaml` in this folder).

## Init a specific DB
`postgres-init.sh` reinstalls the chart. With `dbUserPasswords.dbuserPassword` empty, the chart writes a new random password to `db-common-secrets`, but the DBs that you don't initialize keep the old one, and the services read the Secret. So first keep the current password:
1. Read it, from the namespace of Postgres (`NS`, default `postgres`):
   ```sh
   kubectl -n "${NS:-postgres}" get secret db-common-secrets -o jsonpath='{.data.db-dbuser-password}' | base64 -d
   ```
1. Set it as `dbUserPasswords.dbuserPassword` in `values.yaml`.
1. Disable init of all other DBs in `values.yaml` by setting `enabled: true` -> `false`, and run `postgres-init.sh`.
1. Remove the password from `values.yaml` afterwards. Don't commit it.

## DB Commons secret and postgres-postgresql secret creation
`generate-secret.py` asks for two passwords, without showing them, and writes the Secrets that the charts read as YAML files, readable only by you:
* `postgres-postgresql.yaml`: key `postgres-password`, the password of the Postgres superuser (or admin user).
* `db-common-secrets.yaml`: key `db-dbuser-password`, the password of the MOSIP DB users.

It needs Python 3. Run it, and apply the files, in the namespace that the other scripts use (`NS`, default `postgres`):
```
export NS=postgres
python3 generate-secret.py
kubectl create ns "$NS"
kubectl apply -f postgres-postgresql.yaml
kubectl apply -f db-common-secrets.yaml   # only where postgres-init isn't installed, see below
rm postgres-postgresql.yaml db-common-secrets.yaml
```
* `postgres-postgresql` is created by [`install.sh`](../README.md) when Postgres is installed in the cluster, and the [Ansible setup](../ansible/README.md) writes it for Postgres on a VM. Apply it yourself only for another external Postgres.
* `db-common-secrets` is created by the `postgres-init` chart, from `dbUserPasswords.dbuserPassword` in `values.yaml`, or a random password. If you apply it first, installing `postgres-init` fails, as the Secret already exists. Apply it only to upgrade DBs that were created without this chart.
