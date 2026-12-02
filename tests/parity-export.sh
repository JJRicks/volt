#!/usr/bin/env bash
# Rewrites the iPhone parity cases (ios/Parity/*.json) from Volt's Java code: tests/run.sh's compile, then
# ParityExport --write. Run it after a deliberate change to Protocol, Telemetry, AdvertisedIdentity or
# ModelRegistry.resolve, port the change to ios/VoltKit, and commit both. tests/run.sh checks the files match.
set -euo pipefail
VOLT_PARITY_WRITE=1 exec bash "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/run.sh"
