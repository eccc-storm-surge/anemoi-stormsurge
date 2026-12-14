#!/bin/bash

#PBS -N anemoi.create.surge.etas.v002
#PBS -l select=1:ncpus=120:mem=600gb
#PBS -l walltime=6:00:00
#PBS -o /home/osw001/data/ppp7/surge_anemoi_project/anemoi-stormsurge/training-data/merge_logs/create_surge_etas_v002_1993-2025.out
#PBS -e /home/osw001/data/ppp7/surge_anemoi_project/anemoi-stormsurge/training-data/merge_logs/create_surge_etas_v002_1993-2025.err
#PBS -W umask=0022

PROJECT_ROOT=/home/osw001/data/ppp7/surge_anemoi_project/anemoi-stormsurge
CONFIG="$PROJECT_ROOT/training-data/config/surge_etas_v002_1993-2025.yaml"
OUTPUT_DIR="$PROJECT_ROOT/training-data/combined_anemoi_zarr"
OUTPUT="$OUTPUT_DIR/surge_etas_v002_1993-2025_anemoi.zarr"
LOG_DIR="$PROJECT_ROOT/training-data/merge_logs"

. r.load.dot /fs/ssm/eccc/cmd/cmds/apps/pixi/202607/00/pixi_0.75.0_all

set -euo pipefail
set -x

export TMPDIR="$PROJECT_ROOT/training-data/tmp/etas_v002_${PBS_JOBID:-$$}"
mkdir -p "$OUTPUT_DIR" "$LOG_DIR" "$TMPDIR"

if [[ "${OVERWRITE:-0}" != 1 && -e "$OUTPUT" ]]; then
    printf 'Output exists; refusing to overwrite. Set OVERWRITE=1 to rebuild: %s\n' "$OUTPUT" >&2
    exit 1
fi

overwrite_args=()
if [[ "${OVERWRITE:-0}" == 1 ]]; then
    overwrite_args+=(--overwrite)
fi

cd "$PROJECT_ROOT"
pixi run --offline anemoi-datasets create \
    "$CONFIG" \
    "$OUTPUT" \
    "${overwrite_args[@]}" \
    --processes 30
