#!/bin/bash
set -euo pipefail

# Keep the existing parsed-JSON entry point used by release workflows.
script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
exec node "${script_dir}/update_native_deps.mjs" "${1:?Pass the parsed dependencies JSON}"
