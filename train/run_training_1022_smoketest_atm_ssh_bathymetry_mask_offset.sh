#!/bin/bash
#PBS -N stormsurge_smoketest_1022_all_connected_ssh_atm_bathymetry_mask_offset_t2
#PBS -l select=1:ncpus=48:ngpus=4:ompthreads=2:vntype=gpu:mem=200gb
#PBS -l walltime=03:00:00
#PBS -W umask=0022
#PBS -o /home/osw001/data/ppp7/surge_anemoi_project/anemoi-stormsurge/train/train_logs/stormsurge_train_smoketest_all_connected_ssh_atm_bathymetry_mask_1022_offset_t2/
#PBS -e /home/osw001/data/ppp7/surge_anemoi_project/anemoi-stormsurge/train/train_logs/stormsurge_train_smoketest_all_connected_ssh_atm_bathymetry_mask_1022_offset_t2/


. r.load.dot /fs/ssm/eccc/cmd/cmds/apps/pixi/202607/00/pixi_0.75.0_all
set -euo pipefail

ulimit -v unlimited
export HYDRA_FULL_ERROR=1
export MLFLOW_ALLOW_FILE_STORE=true
export PATH=/opt/pbs/bin:${PATH}

TRAIN_DIR=/home/osw001/data/ppp7/surge_anemoi_project/anemoi-stormsurge/train

CONFIG_NAME=train_1022_all_connected_rollout_smoketest_1_node_ssh_atm_bathymetry_mask_offset.yaml
CKPT_ROOT=${TRAIN_DIR}/output/ssh_atm_bathymetry_mask_global_1993_all_connected_rollout_offset_t2/checkpoint
RUN_ID_FILE=${TRAIN_DIR}/.smoketest_1022_ssh_atm_bathy_mask_offset_t2_run_id
START_MARKER=${TRAIN_DIR}/.smoketest_1022_ssh_atm_bathy_mask_offset_t2_chain_started

cd "${TRAIN_DIR}"

# Run id of the chain: first job leaves a marker; later jobs adopt the newest checkpoint dir created after it.
if [[ ! -s "${RUN_ID_FILE}" ]]; then
    if [[ -f "${START_MARKER}" ]]; then
        FOUND_ID=$(find "${CKPT_ROOT}" -mindepth 1 -maxdepth 1 -type d -newer "${START_MARKER}" -printf '%T@ %f\n' \
            | sort -rn | head -n1 | cut -d' ' -f2 || true)
        # Write only a non-empty id; an empty file would block later adoption.
        [[ -n "${FOUND_ID}" ]] && echo "${FOUND_ID}" > "${RUN_ID_FILE}"
    else
        touch "${START_MARKER}"
    fi
fi
RUN_ID=""
[[ -s "${RUN_ID_FILE}" ]] && RUN_ID=$(<"${RUN_ID_FILE}")
LAST_CKPT="${CKPT_ROOT}/${RUN_ID}/last.ckpt"

# Queue the successor before training so a walltime kill still continues the chain.
NEXT_JOB=$(qsub -W depend=afterany:"${PBS_JOBID}" "${TRAIN_DIR}/run_training_1022_smoketest_atm_ssh_bathymetry_mask_offset.sh")
echo "Queued successor: ${NEXT_JOB}"

EXTRA_ARGS=()
[[ -n "${RUN_ID}" && -f "${LAST_CKPT}" ]] && EXTRA_ARGS+=("training.run_id=${RUN_ID}")

# A real failure (not a walltime kill) must break the chain.
if ! pixi run --offline anemoi-training train --config-name="${CONFIG_NAME}" ${EXTRA_ARGS[@]+"${EXTRA_ARGS[@]}"}; then
    qdel "${NEXT_JOB}" || true
    exit 1
fi

# Exit 0 means max_epochs/max_steps was reached (a walltime kill never gets here), so end the chain.
qdel "${NEXT_JOB}" || true
