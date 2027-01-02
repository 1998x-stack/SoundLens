#!/bin/bash
# Record initial host conditions separately from the app's real pressure guard.
set -euo pipefail
cd "$(dirname "$0")/.."
umask 077
sysctl kern.memorystatus_vm_pressure_level
python3.12 App/lecture.py
