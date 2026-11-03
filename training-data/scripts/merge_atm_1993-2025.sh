#!/bin/bash

#PBS -N anemoi.concat.surge.atmos
#PBS -l select=1:ncpus=120:mem=300gb
#PBS -l walltime=06:00:00
#PBS -o /home/osw001/data/ppp7/surge_anemoi_project/anemoi-stormsurge/training-data/merge_logs/merge_atmos_1993-2025.out
#PBS -e /home/osw001/data/ppp7/surge_anemoi_project/anemoi-stormsurge/training-data/merge_logs/merge_atmos_1993-2025.err
#PBS -W umask=0022

set -x

PROJECT_ROOT=/home/osw001/data/ppp7/surge_anemoi_project/anemoi-stormsurge
CONFIG="$PROJECT_ROOT/training-data/config/surge_atmos_1993-2025.yaml"
OUTPUT_DIR="$PROJECT_ROOT/training-data/combined_anemoi_zarr"
OUTPUT="$OUTPUT_DIR/surge_atm_1993-2025_anemoi.zarr"

. r.load.dot /fs/ssm/eccc/cmd/cmds/apps/pixi/202607/00/pixi_0.75.0_all
set -euo pipefail

export TMPDIR="$PROJECT_ROOT/training-data/tmp/atmos_${PBS_JOBID:-$$}"
mkdir -p "$OUTPUT_DIR" "$TMPDIR"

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
    --processes 10