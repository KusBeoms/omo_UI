#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")/.."
source Support/sdk.sh
swift test ${test_args[@]+"${test_args[@]}"} "$@"
