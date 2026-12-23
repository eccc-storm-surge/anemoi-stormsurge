#!/bin/bash
set -euo pipefail

if [[ $# -ne 9 ]]; then
    echo "Usage: multinode_node_worker.sh TRAIN_DIR NODE_RANK NNODES NPROC_PER_NODE MASTER_ADDR MASTER_PORT CONFIG_NAME RUN_ID STATUS_DIR" >&2
    exit 2
fi

TRAIN_DIR="$1"
NODE_RANK="$2"
NNODES="$3"
NPROC_PER_NODE="$4"
MASTER_ADDR="$5"
MASTER_PORT="$6"
CONFIG_NAME="$7"
RUN_ID="$8"
STATUS_DIR="$9"

record_status() {
    local status=$?
    trap - EXIT
    if ! printf '%s\n' "${status}" > "${STATUS_DIR}/node-${NODE_RANK}"; then
        echo "Could not write status for node ${NODE_RANK} to ${STATUS_DIR}." >&2
        exit 1
    fi
    exit "${status}"
}
trap record_status EXIT

PIXI_ROOT=/fs/ssm/eccc/cmd/cmds/apps/pixi/202607/00/pixi_0.75.0_all
. "${PIXI_ROOT}/etc/profile.d/pixi_0.75.0_all.sh"
export HYDRA_FULL_ERROR=1
export MLFLOW_ALLOW_FILE_STORE=true
cd "${TRAIN_DIR}"

TORCHRUN_ARGS=(
    "--nnodes=${NNODES}"
    "--nproc_per_node=${NPROC_PER_NODE}"
    "--node_rank=${NODE_RANK}"
    "--master_addr=${MASTER_ADDR}"
    "--master_port=${MASTER_PORT}"
    -m anemoi.training.train.train
    "--config-path=${TRAIN_DIR}"
    "--config-name=${CONFIG_NAME}"
)

if [[ -n "${RUN_ID}" ]]; then
    TORCHRUN_ARGS+=("training.run_id=${RUN_ID}")
fi

"${PIXI_ROOT}/bin/pixi" run --offline torchrun "${TORCHRUN_ARGS[@]}"
