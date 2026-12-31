#!/bin/sh
# Builds and starts the signer and its web server on a Linux machine with Docker. Run it again after changing anything here.
#
# signer.env, next to this file, stays on that machine:
#   ORIGIN=https://<worker>.<account>.workers.dev   where worker/ is deployed
#   KEY=<openssl rand -hex 32>                      the secret part of the install page's address, ORIGIN/KEY/
#   CERTS=/path/to/certs                            Distribution.p12, password.txt and an ad hoc Distribution.mobileprovision
#   NETWORK=<docker network>  ADDRESS=<ip in it>    where a Cloudflare tunnel reaches port 8080, for the Workers VPC service
# On GitHub, the secret SIGNER is ORIGIN. Without it a release is found within five minutes instead of at once.
# `docker logs poyotv-signer` says what was signed, or why not.
set -e
cd "$(dirname "$0")"
. ./signer.env
mkdir -p out asked && chmod 755 out && chmod 700 asked && chmod 600 signer.env
docker build -q -t poyotv-signer .
docker rm -f poyotv-signer poyotv-server >/dev/null 2>&1 || true
export ORIGIN KEY   # by name below, so that they are not on a command line that others on the machine can read
start() {
  name=$1; shift
  docker run -d --name "$name" --restart unless-stopped --user "$(id -u):$(id -g)" -e ORIGIN -e KEY --read-only --cap-drop ALL \
    --security-opt no-new-privileges:true --pids-limit 64 --cpus 1 --log-driver json-file --log-opt max-size=1m --log-opt max-file=2 "$@"
}
start poyotv-signer --memory 1g --tmpfs /tmp:size=512m,mode=1777,noexec,nosuid,nodev \
  -v "$CERTS:/certs:ro" -v "$PWD/out:/out" -v "$PWD/asked:/asked:ro" poyotv-signer python -I -u /app/sign.py
# The one that faces the internet never sees the certificate.
start poyotv-server --memory 128m --network "$NETWORK" --ip "$ADDRESS" \
  -v "$PWD/out:/out:ro" -v "$PWD/asked:/asked" poyotv-signer python -I -u /app/serve.py
