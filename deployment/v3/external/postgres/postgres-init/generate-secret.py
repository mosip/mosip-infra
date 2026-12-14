#!/usr/bin/env python3
"""Writes the two Secrets that the postgres-init and postgres-upgrade charts read, as YAML files to kubectl apply.

  postgres-postgresql.yaml   key postgres-password: the password of the Postgres superuser (or admin user)
  db-common-secrets.yaml     key db-dbuser-password: the password of the MOSIP DB users

Usage: NS=postgres-test python3 generate-secret.py   (NS defaults to postgres)

The files are written to the current folder.

The postgres-init chart creates db-common-secrets itself, so apply db-common-secrets.yaml only where postgres-init
isn't installed, for example to upgrade DBs that were created some other way.
"""
import base64
import getpass
import os

namespace = os.environ.get("NS", "postgres")


def write_secret(file_name, secret_name, key, prompt):
    password = getpass.getpass(prompt)
    if not password:
        raise SystemExit("The password can't be empty")
    encoded = base64.b64encode(password.encode()).decode()
    content = f"""apiVersion: v1
kind: Secret
metadata:
  name: {secret_name}
  namespace: {namespace}
type: Opaque
data:
  {key}: {encoded}
"""
    # Readable only by you, as it holds a password
    fd = os.open(file_name, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    os.fchmod(fd, 0o600)  # an existing file keeps its old mode otherwise
    with os.fdopen(fd, "w") as file:
        file.write(content)
    print(f"Wrote {file_name} (Secret {secret_name} in namespace {namespace})")


write_secret("db-common-secrets.yaml", "db-common-secrets", "db-dbuser-password", "Enter the db-dbuser-password: ")
write_secret("postgres-postgresql.yaml", "postgres-postgresql", "postgres-password", "Enter postgres user password: ")
