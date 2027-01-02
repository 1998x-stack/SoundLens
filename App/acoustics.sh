#!/bin/bash
# Recheck real native speech, rendered session controls.
set -euo pipefail
cd "$(dirname "$0")/.."
umask 077
bash App/regression.sh
