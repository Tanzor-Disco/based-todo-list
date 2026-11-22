#!/bin/sh

set -eu

mkdir -p nginx/certs
umask 077
for host in localhost second.localhost; do
    base="nginx/certs/$host"
    if [ -f "$base.key" ] && [ -f "$base.crt" ]; then
        echo "Keeping existing certificate for $host"
        continue
    fi
    if [ -e "$base.key" ] || [ -e "$base.crt" ]; then
        echo "Incomplete certificate pair for $host" >&2
        exit 1
    fi
    names="DNS:$host"
    if [ "$host" = localhost ]; then
        names="$names,IP:127.0.0.1"
    fi
    MSYS_NO_PATHCONV=1 openssl req -x509 -newkey rsa:2048 -sha256 -nodes \
        -days 365 -keyout "$base.key" -out "$base.crt" \
        -subj "/CN=$host" -addext "subjectAltName=$names"
done
