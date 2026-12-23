#!/bin/bash
#PBS -N stormsurge_1110_all_connected_rollout_6_1_node_dropssht_etas_atm_bathymetry_mask_input_offset_m2_m1_0_output_offset1h_10years_pre_etas
#PBS -l select=1:ncpus=48:ngpus=4:ompthreads=2:vntype=gpu:mem=200gb
#PBS -l walltime=12:00:00
#PBS -W umask=0022
#PBS -o /home/osw001/data/ppp7/surge_anemoi_project/anemoi-stormsurge-017/train/train_logs/stormsurge_train_1110_all_connected_rollout_6_1_node_dropssht_etas_atm_bathymetry_mask_input_offset_m2_m1_0_output_offset1h_10years_pre_etas/
#PBS -e /home/osw001/data/ppp7/surge_anemoi_project/anemoi-stormsurge-017/train/train_logs/stormsurge_train_1110_all_connected_rollout_6_1_node_dropssht_etas_atm_bathymetry_mask_input_offset_m2_m1_0_output_offset1h_10years_pre_etas/


. r.load.dot /fs/ssm/eccc/cmd/cmds/apps/pixi/202607/00/pixi_0.75.0_all
set -euo pipefail

ulimit -v unlimited
export HYDRA_FULL_ERROR=1
export MLFLOW_ALLOW_FILE_STORE=true
export PATH=/opt/pbs/bin:${PATH}

TRAIN_DIR=/home/osw001/data/ppp7/surge_anemoi_project/anemoi-stormsurge-017/train

CONFIG_NAME=train_1110_all_connected_rollout_6_1_node_dropssht_etas_atm_bathymetry_mask_input_offset_m2_m1_0_output_offset1h_10years_pre_etas
CKPT_ROOT=${TRAIN_DIR}/output/etas_atm_bathymetry_mask_dropssht_global_1993_1110_all_connected_rollout_6_1_node_input_offset_m2_m1_0_output_offset1h_10years/checkpoint
RUN_ID_FILE=${TRAIN_DIR}/.1110_all_connected_rollout_6_1_node_dropssht_etas_atm_bathymetry_mask_input_offset_m2_m1_0_output_offset1h_10years_pre_etas_run_id.txt
START_MARKER=${TRAIN_DIR}/.1110_all_connected_rollout_6_1_node_dropssht_etas_atm_bathymetry_mask_input_offset_m2_m1_0_output_offset1h_10years_pre_etas_chain_started

cd "${TRAIN_DIR}"
mkdir -p "${CKPT_ROOT}"

# Run id of the chain: first job leaves a marker; later jobs adopt the newest checkpoint dir created after it.
if [[ ! -s "${RUN_ID_FILE}" ]]; then
    if [[ "${CHAIN_CONTINUATION:-0}" != "1" ]]; then
        touch "${START_MARKER}"
    elif [[ ! -f "${START_MARKER}" ]]; then
        touch "${START_MARKER}"
    fi

    FOUND_ID=$(find "${CKPT_ROOT}" -mindepth 2 -maxdepth 2 -type f -name last.ckpt -newer "${START_MARKER}" -printf '%T@ %h\n' \
        | sort -rn | awk 'NR == 1 { n = split($2, path, "/"); print path[n] }')
    # Write only a non-empty id; an empty file would block later adoption.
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

# Queue the successor before training so a walltime kill still continues the chain.
NEXT_JOB=$(qsub -v CHAIN_CONTINUATION=1 -W depend=afterany:"${PBS_JOBID}" "${TRAIN_DIR}/run_training_1110_all_connected_rollout_6_1_node_dropssht_etas_atm_bathymetry_mask_input_offset_m2_m1_0_output_offset1h_10years_pre_etas.sh")
echo "Queued successor: ${NEXT_JOB}"

EXTRA_ARGS=()
if [[ -n "${RUN_ID}" && -f "${LAST_CKPT}" ]]; then
    EXTRA_ARGS+=("training.run_id=${RUN_ID}")
    echo "Job ${PBS_JOBID}: RESUMING run_id=${RUN_ID} from ${LAST_CKPT}"
else
    echo "Job ${PBS_JOBID}: STARTING a new run (no run_id adopted yet)"
fi

# A real failure (not a walltime kill) must break the chain.
if ! pixi run --offline anemoi-training train --config-name="${CONFIG_NAME}" ${EXTRA_ARGS[@]+"${EXTRA_ARGS[@]}"}; then
    qdel "${NEXT_JOB}" || true
    exit 1
fi

# Exit 0 means max_epochs/max_steps was reached (a walltime kill never gets here), so end the chain.
qdel "${NEXT_JOB}" || true
