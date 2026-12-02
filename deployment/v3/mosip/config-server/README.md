# Config server

## Introduction
Config server serves all properties required by MOSIP modules. This must be installed before any other MOSIP modules.

## Pre-requisites
* `conf-secrets` MOSIP module.

## Install
* Review `values.yaml` and make sure git repository parameters are as per your installation.
* To install config-server
```sh
./install.sh
```
## Delete
* To delete config-server.
```sh
./delete.sh
```
## Restart
* To restart config-server.
```sh
./restart.sh
```
## Enable config-server to pull configurations from local git repository.

Enable Config-server to Pull Configurations from Local Repository:
* While running the install script the user is asked to select the configuration source:
  1. Remote Git repositories defined in `values.yaml` (default)
  2. Local repository (NFS)
  3. Both remote Git and local NFS
* With option 2 or 3, the chart creates a PersistentVolumeClaim for the local repository using the StorageClass set in `volume.storageClass` in `values.yaml` (default: `nfs-csi`).

### StorageClass prerequisite (options 2 and 3)
* A StorageClass named `nfs-csi` (ReadWriteMany) must exist in the cluster before installing. Check with:
  ```sh
  kubectl get storageclass
  ```
* If your cluster uses a different NFS StorageClass (for example `nfs-client`), set `volume.storageClass` in `values.yaml` to that name before running `./install.sh`.
* Option 1 does not create a volume, so no StorageClass is needed.

Note: 
* Before choosing to pull configurations from a local repository (NFS) the user must clone the config repository manually into the NFS volume where the configurations can be maintained.
* And checkout to the specific branch from where the configurations need to be taken.
