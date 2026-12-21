#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
exec bundle exec bundle-audit check --update
