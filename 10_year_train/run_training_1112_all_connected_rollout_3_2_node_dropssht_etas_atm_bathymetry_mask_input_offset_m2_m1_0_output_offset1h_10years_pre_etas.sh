#!/bin/bash
#PBS -N stormsurge_1112_all_connected_rollout_3_2_node_dropssht_etas_atm_bathymetry_mask_input_offset_m2_m1_0_output_offset1h_10years_pre_etas
#PBS -l select=2:ncpus=48:ngpus=4:ompthreads=2:vntype=gpu:mem=200gb
#PBS -l walltime=12:00:00
#PBS -W umask=0022
#PBS -o /home/osw001/data/ppp7/surge_anemoi_project/anemoi-stormsurge-017/train/train_logs/stormsurge_train_1112_all_connected_rollout_3_2_node_dropssht_etas_atm_bathymetry_mask_input_offset_m2_m1_0_output_offset1h_10years_pre_etas/
#PBS -e /home/osw001/data/ppp7/surge_anemoi_project/anemoi-stormsurge-017/train/train_logs/stormsurge_train_1112_all_connected_rollout_3_2_node_dropssht_etas_atm_bathymetry_mask_input_offset_m2_m1_0_output_offset1h_10years_pre_etas/

. r.load.dot /fs/ssm/eccc/cmd/cmds/apps/pixi/202607/00/pixi_0.75.0_all
set -euo pipefail

ulimit -v unlimited
export HYDRA_FULL_ERROR=1
export MLFLOW_ALLOW_FILE_STORE=true
export PATH=/opt/pbs/bin:${PATH}

TRAIN_DIR=/home/osw001/data/ppp7/surge_anemoi_project/anemoi-stormsurge-017/train
SCRIPT_PATH="${TRAIN_DIR}/run_training_1112_all_connected_rollout_3_2_node_dropssht_etas_atm_bathymetry_mask_input_offset_m2_m1_0_output_offset1h_10years_pre_etas.sh"
WORKER_SCRIPT="${TRAIN_DIR}/multinode_node_worker.sh"
CONFIG_NAME=train_1112_all_connected_rollout_3_2_node_dropssht_etas_atm_bathymetry_mask_input_offset_m2_m1_0_output_offset1h_10years_pre_etas
CKPT_ROOT="${TRAIN_DIR}/output/etas_atm_bathymetry_mask_dropssht_global_1993_1112_all_connected_rollout_3_2_node_input_offset_m2_m1_0_output_offset1h_10years/checkpoint"
RUN_ID_FILE="${TRAIN_DIR}/.1112_all_connected_rollout_3_2_node_dropssht_etas_atm_bathymetry_mask_input_offset_m2_m1_0_output_offset1h_10years_pre_etas_run_id.txt"
START_MARKER="${TRAIN_DIR}/.1112_all_connected_rollout_3_2_node_dropssht_etas_atm_bathymetry_mask_input_offset_m2_m1_0_output_offset1h_10years_pre_etas_chain_started"
NNODES=2
NPROC_PER_NODE=4

cd "${TRAIN_DIR}"
mkdir -p "${CKPT_ROOT}"

if [[ ! -s "${RUN_ID_FILE}" ]]; then
    if [[ "${CHAIN_CONTINUATION:-0}" != "1" || ! -f "${START_MARKER}" ]]; then
        touch "${START_MARKER}"
    fi

    FOUND_ID=$(find "${CKPT_ROOT}" -mindepth 2 -maxdepth 2 -type f -name last.ckpt -newer "${START_MARKER}" -printf '%T@ %h\n' \
        | sort -rn | awk 'NR == 1 { n = split($2, path, "/"); print path[n] }')
    if [[ -n "${FOUND_ID}" ]]; then
        printf '%s\n' "${FOUND_ID}" > "${RUN_ID_FILE}"
    fi
fi

RUN_ID=""
[[ -s "${RUN_ID_FILE}" ]] && RUN_ID=$(<"${RUN_ID_FILE}")
LAST_CKPT="${CKPT_ROOT}/${RUN_ID}/last.ckpt"
if [[ -n "${RUN_ID}" && ! -f "${LAST_CKPT}" ]]; then
    echo "Saved run ID ${RUN_ID} has no checkpoint at ${LAST_CKPT}; refusing to start a new run." >&2
    exit 1
fi
if [[ "${CHAIN_CONTINUATION:-0}" == "1" && -z "${RUN_ID}" ]]; then
    echo "No checkpoint created by the previous job was found in ${CKPT_ROOT}; refusing to start a new run." >&2
    exit 1
fi

if [[ -z "${PBS_NODEFILE:-}" || ! -f "${PBS_NODEFILE}" ]]; then
    echo "PBS_NODEFILE is missing; cannot launch the two-node job." >&2
    exit 1
fi
mapfile -t NODES < <(awk 'NF && !seen[$0]++' "${PBS_NODEFILE}")
if [[ "${#NODES[@]}" -ne "${NNODES}" ]]; then
    echo "Expected ${NNODES} allocated nodes, found ${#NODES[@]}." >&2
    exit 1
fi
MASTER_ADDR=$(getent hosts "${NODES[0]}" | awk 'NR == 1 {print $1}')
if [[ -z "${MASTER_ADDR}" ]]; then
    echo "Could not resolve master node ${NODES[0]}." >&2
    exit 1
fi
MASTER_PORT="${MASTER_PORT:-$(shuf -i 20000-50000 -n 1)}"

STATUS_DIR=$(mktemp -d "${TRAIN_DIR}/.worker-status-${PBS_JOBID}.XXXXXX")
cleanup_status() {
    local node_rank
    for node_rank in "${!NODES[@]}"; do
        rm -f -- "${STATUS_DIR}/node-${node_rank}"
    done
    rmdir -- "${STATUS_DIR}" || echo "Could not remove worker status directory ${STATUS_DIR}." >&2
}
trap cleanup_status EXIT

NEXT_JOB=$(qsub -v CHAIN_CONTINUATION=1 -W "depend=afterany:${PBS_JOBID}" "${SCRIPT_PATH}")
echo "Queued successor: ${NEXT_JOB}"
echo "Launching ${NNODES} nodes with ${NPROC_PER_NODE} GPUs per node."
echo "Master: ${MASTER_ADDR}:${MASTER_PORT}"

WORKER_PIDS=()
for node_rank in "${!NODES[@]}"; do
    pbsdsh -n "${node_rank}" \
        "${WORKER_SCRIPT}" \
        "${TRAIN_DIR}" \
        "${node_rank}" \
        "${NNODES}" \
        "${NPROC_PER_NODE}" \
        "${MASTER_ADDR}" \
        "${MASTER_PORT}" \
        "${CONFIG_NAME}" \
        "${RUN_ID}" \
        "${STATUS_DIR}" &
    WORKER_PIDS+=("$!")
done

TRAIN_FAILED=0
for worker_pid in "${WORKER_PIDS[@]}"; do
    if ! wait "${worker_pid}"; then
        TRAIN_FAILED=1
    fi
done

for node_rank in "${!NODES[@]}"; do
    status_file="${STATUS_DIR}/node-${node_rank}"
    if [[ ! -f "${status_file}" ]]; then
        echo "Node ${node_rank} did not report an exit status." >&2
        TRAIN_FAILED=1
    elif [[ $(<"${status_file}") != 0 ]]; then
        echo "Node ${node_rank} failed with status $(<"${status_file}")." >&2
        TRAIN_FAILED=1
    fi
done

if [[ "${TRAIN_FAILED}" -ne 0 ]]; then
    echo "At least one node failed; cancelling successor ${NEXT_JOB}." >&2
    qdel "${NEXT_JOB}" || echo "Failed to cancel successor ${NEXT_JOB}." >&2
    exit 1
fi

echo "Training completed successfully; cancelling successor ${NEXT_JOB}."
qdel "${NEXT_JOB}" || { echo "Failed to cancel successor ${NEXT_JOB}." >&2; exit 1; }
