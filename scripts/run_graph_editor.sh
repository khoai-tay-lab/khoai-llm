#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/.."
python3 -m trainer.data.graph_editor.server