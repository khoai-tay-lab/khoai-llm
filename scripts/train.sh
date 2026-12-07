#!/usr/bin/env bash
set -euo pipefail
if [ "$#" -lt 1 ]; then
  echo "usage: scripts/train.sh DATASET.jsonl [PROFILE] [MODE] [STEPS]" >&2
  exit 2
fi
DATASET=$1
PROFILE=${2:-dev}
MODE=${3:-sft}
STEPS=${4:-1500}
python3 trainer/train.py --data "$DATASET" --profile "$PROFILE" --mode "$MODE" --steps "$STEPS"
