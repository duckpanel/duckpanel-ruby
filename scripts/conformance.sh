#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
contract=${DUCKPANEL_CONTRACT:-$(./scripts/contract.sh)}

echo "Device conformance"
node "$contract/dist/cli.js" --adapter 'bundle exec ruby conformance/adapter.rb'
echo "Server conformance"
node "$contract/dist/cli.js" --adapter 'bundle exec ruby conformance/server_adapter.rb'
