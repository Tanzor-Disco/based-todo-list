#!/bin/sh
set -eu

# Build locally first. Failed builds must not erase the previous output.
npm run build
test -f /app/dist/index.html

# /output is the dedicated frontend_dist volume. Stop nginx before updating it.
find /output -mindepth 1 -delete
cp -R /app/dist/. /output/
echo 'Frontend files copied to the shared volume.'
