# DB Upgrade

Upgrades or rolls back the MOSIP DBs with the [postgres-upgrade chart](https://github.com/mosip/postgres-init/tree/develop/helm/postgres-upgrade).

| File | What it is |
|---|---|
| `postgres-upgrade.sh` | Checks the hops, then runs them after you confirm |
| `values.yaml` | Which DBs may run, the DB host, and the Secrets |
| `upgrade.csv` | The hops to run |

* Used to upgrade the schemas and required data from one MOSIP version to another.
* The upgrade script facilitates the upgrade process from the previous version (n-1) to the current version (n). It follows the upgrade path if you are two versions away from the current version (n-2).
* Install in required Kubernetes cluster using below mentioned steps:
## Pre-requisites for upgrade
* Take a backup of the DBs.
* Plan a maintenance window and scale down the services that use the DBs: each hop ends all connections to its DB, and the DBs are upgraded at the same time.
* The cluster can reach the git repos that hold the upgrade scripts (GitHub, or an internal mirror set as `repoUrl`).
* Once a DB's hops are done, remove its lines from `upgrade.csv`. Nothing checks the version a DB is at, and a hop that is run twice can damage it. See [Running hops again](https://github.com/mosip/postgres-init/blob/develop/helm/postgres-upgrade/README.md#running-hops-again).
* Secrets `postgres-postgresql` and `db-common-secrets` exist in the namespace the upgrade runs in: `postgres`, or the one given with `NS`.
* Prepare `upgrade.csv` as described [below](#prepare-upgradecsv).
* In `values.yaml`, review the DB host, port and primary language, and which DBs are enabled. A DB is upgraded only if it is `enabled: true` there **and** has lines in `upgrade.csv`; otherwise it is skipped without a message. See the [chart README](https://github.com/mosip/postgres-init/blob/develop/helm/postgres-upgrade/README.md).
* If an upgrade fails, refer to the [chart README](https://github.com/mosip/postgres-init/blob/develop/helm/postgres-upgrade/README.md#if-an-upgrade-fails).
## Prepare upgrade.csv
`upgrade.csv` lists the hops to run, one per line, as `<database>,<from>,<to>,<upgrade|rollback>`, oldest first. A rollback's lines are the upgrade's with the action changed, and are run from the last line up. The one here is for MOSIP 1.2.1.0 to 1.2.1.1 (13 hops), made with `list-hops.sh -o upgrade.csv -t 1.2.1.0 all -t 1.2.1.1` and tested as described in [the test README](https://github.com/mosip/postgres-init/blob/develop/postgres-upgrade/test/README.md). Prepare your own with [`list-hops.sh`](https://github.com/mosip/postgres-init/blob/develop/postgres-upgrade/list-hops.sh), from the postgres-init repo:
```sh
git clone --depth 1 -b develop https://github.com/mosip/postgres-init /tmp/postgres-init
```
It runs on Linux, or on macOS with bash 4+, and needs `git` 2.25+, `curl` and access to GitHub.

### How list-hops.sh works
* **With `all`**, the from version of each DB is read from the postgres-init values in [mosip-infra](https://github.com/mosip/mosip-infra) (`deployment/v3/external/postgres/init_values.yaml` up to MOSIP 1.2.1.1, now `postgres-init/values.yaml` next to this folder), at the tag given with `-t` (such as `-t 1.2.1.0`) or the branch given with `-b` (such as `-b release-1.2.2.x`). One of them is needed. Each DB has its own version in a platform release: in MOSIP 1.2.1.0, `mosip_kernel` is at 1.3.0 and `mosip_pms` at 1.2.2.2.
  * The to release, if given, is read the same way, with `-t` or `-b` after `all`: `-t 1.2.1.0 all -t 1.2.1.1`, or `-t 1.2.1.0 all -b release-1.2.2.x`.
  * The scripts of each DB are read from its repo (see the table below), at the tag of its to version. Without a to release, at the latest release tag of the repo; for a rollback, at the tag of the version it starts from.
* **With a DB name**, `-t` before it is the version the DB is at now, and `-t` after it the version to go to. The scripts are read from the tag of the to version, or the latest release tag if no to version is given. To go to the newest version in a branch of its repo instead, for example to list hops that are not released yet, give `-b` after it:
  ```sh
  /tmp/postgres-init/postgres-upgrade/list-hops.sh -t 1.3.0 mosip_kernel -b release-1.3.x
  /tmp/postgres-init/postgres-upgrade/list-hops.sh -t 1.3.0 mosip_kernel -t 1.3.1
  ```
  A repo can have moved on from a branch: `keymanager` has `release-1.3.x`, but its current line is `release-1.4.x`. Check `TO` against the DB's latest release. To upgrade from a branch, set it for the DB in `values.yaml`, as the upgrade job reads the tag of the newest version by default:
  ```yaml
  databases:
    mosip_kernel:
      branch: release-1.3.x
  ```
* It works out the hops from the names of the SQL files, `<from>_to_<to>_<upgrade|rollback>.sql`. Where there is more than one route, it uses the one with the most hops, since a file that skips versions may leave out what the versions in between do.
* It checks that each upgrade hop has a rollback script, and prints the hops and a table of the results. With `-o`, it writes the hops to a file instead of printing them.
* It also checks for scripts that a developer may have missed, and marks the DB `CHECK`:
  * an upgrade hop with no rollback script;
  * no hop to the latest release of the repo, when no target is given;
  * a hop that skips a release of the repo which has scripts of its own. For example, `registration` v1.3.1 goes from 1.2.1.2 straight to 1.3.0, but its release v1.2.1.3 has `1.2.1.2_to_1.2.1.3`. Check that the hop includes those changes. A DB that took such a release (is at 1.2.1.3) has no hop onward.

  A hop that is missing altogether, on the way to the target, is an `ERROR`.
* It doesn't know which modular releases a DB has taken since the platform release. That is for you to check, in step 3 below.
* Without a target, upgrades go to the latest release of each DB's repo. That can be newer than any platform release. **For a real upgrade, always give the target platform release.** The latest is for preparing the `upgrade.csv` of a new release.

### Steps

1. **List the hops and verify them.** Without `-o`, nothing is written: the hops are printed, then a table of the results.
   ```sh
   cd deployment/v3/external/postgres/postgres-upgrade
   /tmp/postgres-init/postgres-upgrade/list-hops.sh -t 1.2.1.0 all -t 1.2.1.1      # upgrade from one MOSIP release (a tag of mosip-infra) to another
   /tmp/postgres-init/postgres-upgrade/list-hops.sh -t 1.2.1.0 all -b release-1.2.2.x   # upgrade from a MOSIP release to the DB versions on a branch of mosip-infra
   /tmp/postgres-init/postgres-upgrade/list-hops.sh -b release-1.2.2.x all      # upgrade from the DB versions on a branch of mosip-infra, to the latest release of each DB
   /tmp/postgres-init/postgres-upgrade/list-hops.sh -t 1.2.2.3 mosip_pms           # upgrade one DB, from its own version
   /tmp/postgres-init/postgres-upgrade/list-hops.sh -r -t 1.2.1.0 all -t 1.2.1.1   # roll back from 1.2.1.1 to 1.2.1.0: both releases, older first
   ```
   * Every row of the table must be `OK` (or `LATEST`, when there is nothing to do). Fix any `ERROR`, and resolve any `CHECK`.
   * `FROM` is the version of each DB in the platform release. Note any DB that has taken a modular release since, and is therefore ahead of it: its extra hops are removed in step 3.
   * Check that `TO` is the version that you want, and that `TAG` is the release to take the scripts from. Upgrades go to the latest release of each DB unless a target is given.
1. **If all is good, run the same command with `-o`** to write the file. It is written only if no DB has an `ERROR`.
   ```sh
   /tmp/postgres-init/postgres-upgrade/list-hops.sh -o upgrade.csv -t 1.2.1.0 all -t 1.2.1.1
   ```
1. **Check the values in `upgrade.csv`.**
   * Each DB's hops must match the table. The lines are listed oldest first, for a rollback too:
     * **Upgrade:** the first line starts at the version the DB is at now, and the last line ends at the version you want.
     * **Rollback:** the last line ends at the version the DB is at now, and the first line starts at the version you want. The hops run from the last line up.
   * **Delete the hops that a DB is already past.** A DB that has taken a modular release since the platform release is ahead of the version the file starts it at. For example, if `mosip_pms` was at 1.2.2.2 in the platform release and has since been upgraded to 1.2.2.3, delete its `1.2.2.2,1.2.2.3` line. If it is already at the target version, delete all its lines. For a rollback, delete the last lines instead: those of hops above the version the DB is at now. **A hop that is run twice can damage the DB.**
   * Remove all the lines of DBs that you don't want to upgrade or roll back.
   * A rollback of `mosip_otp` to 1.2.0.1 (from before MOSIP 1.2.1.0) drops the DB, as it didn't exist in 1.2.0.1. Remove its lines unless that is what you want.
   * Commit or keep the file: it records what was run.
1. **Run the upgrade** as described in [Install Upgrade](#install-upgrade). It checks the file again, without touching the DBs, before it asks you to go ahead.

To check a DB's scripts yourself, open `db_upgrade_scripts/<database>/sql` in its repo at the tag in the table:

| Database | Repo |
|---|---|
| `mosip_master`, `mosip_hotlist` | [admin-services](https://github.com/mosip/admin-services) |
| `mosip_audit` | [audit-manager](https://github.com/mosip/audit-manager) |
| `mosip_kernel` | [commons](https://github.com/mosip/commons) |
| `mosip_digitalcard` | [digital-card-service](https://github.com/mosip/digital-card-service) |
| `mosip_ida` | [id-authentication](https://github.com/mosip/id-authentication) |
| `mosip_credential`, `mosip_idmap`, `mosip_idrepo` | [id-repository](https://github.com/mosip/id-repository) |
| `mosip_keymgr` | [keymanager](https://github.com/mosip/keymanager) |
| `mosip_toolkit` | [mosip-compliance-toolkit](https://github.com/mosip/mosip-compliance-toolkit) |
| `mosip_otp` | [otp-manager](https://github.com/mosip/otp-manager) |
| `mosip_pms` | [partner-management-services](https://github.com/mosip/partner-management-services) |
| `mosip_prereg` | [pre-registration](https://github.com/mosip/pre-registration) |
| `mosip_regprc` | [registration](https://github.com/mosip/registration) |
| `mosip_resident` | [resident-services](https://github.com/mosip/resident-services) |

## Install Upgrade
```
./postgres-upgrade.sh [kubeconfig]
```
It first checks `upgrade.csv`, without touching the DBs, and lists the hops. The DBs are upgraded (or rolled back) only if all the checks pass and you confirm.

Set these, if needed, in front of the command:
| Variable | What it sets | Default |
|---|---|---|
| `NS` | The namespace of Postgres and its Secrets. The upgrade runs in it. | `postgres` |
| `CSV` | The file of hops to run | `upgrade.csv` in this folder |
| `VALUES` | The values file | `values.yaml` in this folder |

For example, for a Postgres in the `postgres-upgrade` namespace, with the hops in `rollback.csv`:
```
NS=postgres-upgrade CSV=rollback.csv ./postgres-upgrade.sh
```
Without a kubeconfig, the current context of `kubectl` is used.
## Delete Upgrade
```
helm delete postgres-upgrade postgres-upgrade-plan -n <namespace>
```
