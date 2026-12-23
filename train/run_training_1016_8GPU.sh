#!/bin/bash
#PBS -N stormsurge_train_smoketest_1016
##PBS -l select=2:ncpus=48:ngpus=4:ompthreads=2:vntype=h100:mem=200gb #moira
#PBS -l select=2:ncpus=48:ngpus=4:ompthreads=2:vntype=gpu:mem=200gb
#PBS -l place=scatter
#PBS -l walltime=03:00:00
#PBS -W umask=0022
##PBS -o /home/osw001/data/ppp7/surge_anemoi_project/anemoi-stormsurge/train/train_logs/stormsurge_train_smoketest_land_weights_0_graph_rollout_1016_8GPU.out
##PBS -e /home/osw001/data/ppp7/surge_anemoi_project/anemoi-stormsurge/train/train_logs/stormsurge_train_smoketest_land_weights_0_graph_rollout_1016_8GPU.err
#PBS -o /home/osw001/data/ppp7/surge_anemoi_project/anemoi-stormsurge/train/train_logs/stormsurge_train_smoketest_land_weights_0_graph_rollout_1021_8GPU/
#PBS -e /home/osw001/data/ppp7/surge_anemoi_project/anemoi-stormsurge/train/train_logs/stormsurge_train_smoketest_land_weights_0_graph_rollout_1021_8GPU/
##PBS -k oed


. r.load.dot /fs/ssm/eccc/cmd/cmds/apps/pixi/202607/00/pixi_0.75.0_all
set -euo pipefail

PIXI_BIN=$(command -v pixi)
echo "PIXI_BIN=${PIXI_BIN}"

ulimit -v unlimited
export HYDRA_FULL_ERROR=1
export MLFLOW_ALLOW_FILE_STORE=true
export PATH=/opt/pbs/bin:${PATH}

TRAIN_DIR=/home/osw001/data/ppp7/surge_anemoi_project/anemoi-stormsurge/train
# 1016: rollout config, output dir and chain marker files.
CONFIG_NAME=train_1016__land_weights_0_graph_rollout_smoketest.yaml
CKPT_ROOT=${TRAIN_DIR}/output/ssh_atmos_global_1993_land_weights_0_graph_rollout/checkpoint
RUN_ID_FILE=${TRAIN_DIR}/.smoketest_1016_run_id
START_MARKER=${TRAIN_DIR}/.smoketest_1016_chain_started

cd "${TRAIN_DIR}"

# ---------- NEW: record and check the allocation ----------
mapfile -t NODES < <(awk '!seen[$0]++' "${PBS_NODEFILE}")   # unique nodes, in order
NUM_NODES=${#NODES[@]}
MASTER_ADDR=${NODES[0]}
MASTER_PORT=29500
echo "Nodes (${NUM_NODES}): ${NODES[*]}"
echo "MASTER_ADDR=${MASTER_ADDR} MASTER_PORT=${MASTER_PORT}"
nvidia-smi -L
if [[ "${NUM_NODES}" -ne 2 ]]; then
    echo "ERROR: expected 2 nodes, got ${NUM_NODES}" >&2
    exit 1   # exits before queueing a successor, so the chain stops
fi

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
NEXT_JOB=$(qsub -W depend=afterany:"${PBS_JOBID}" "${TRAIN_DIR}/run_training_1016_8GPU.sh")
echo "Queued successor: ${NEXT_JOB}"

EXTRA_ARGS=()
[[ -n "${RUN_ID}" && -f "${LAST_CKPT}" ]] && EXTRA_ARGS+=("training.run_id=${RUN_ID}")

# ---------- NEW: per-node launcher (same command, run once on each node) ----------
NODE_LAUNCHER=${TRAIN_DIR}/.node_launch_1016_smoketest.sh
cat > "${NODE_LAUNCHER}" <<'EOF'
#!/bin/bash
# args: NODE_RANK MASTER_ADDR MASTER_PORT RC_FILE CONFIG_NAME PIXI_BIN [hydra overrides...]
set -uo pipefail
ulimit -v unlimited
export HYDRA_FULL_ERROR=1
export MLFLOW_ALLOW_FILE_STORE=true
# ---------- INSERTED: CUDA / NCCL debug settings ----------
# Force CUDA to block and report the exact failing line of code
export CUDA_LAUNCH_BLOCKING=1
# Enable Device-Side Assertions for stricter error checking
export TORCH_USE_CUDA_DSA=1
# Turn on detailed NCCL logging to see if it's a network/timeout issue
export NCCL_DEBUG=INFO
export NCCL_DEBUG_SUBSYS=ALL
# ---------- END INSERTED ----------
export NODE_RANK=$1 MASTER_ADDR=$2 MASTER_PORT=$3
RC_FILE=$4; CONFIG_NAME=$5; PIXI_BIN=$6; shift 6
export PATH=/opt/pbs/bin:$(dirname "${PIXI_BIN}"):${PATH}
cd "$(dirname "$0")"
echo "[$(hostname)] NODE_RANK=${NODE_RANK} MASTER_ADDR=${MASTER_ADDR} PIXI_BIN=${PIXI_BIN} HOME=${HOME:-unset} USER=${USER:-unset}"
echo "[$(hostname)] $(nvidia-smi -L | wc -l) GPUs"
nvidia-smi -L | sed "s/^/[$(hostname)] /"
if [[ ! -x "${PIXI_BIN}" ]]; then
    echo "[$(hostname)] pixi not executable: ${PIXI_BIN}" >&2
    echo 127 > "${RC_FILE}"; exit 127
fi
"${PIXI_BIN}" run --offline anemoi-training train --config-name="${CONFIG_NAME}" "$@"
rc=$?
echo "${rc}" > "${RC_FILE}"
exit "${rc}"
EOF
chmod +x "${NODE_LAUNCHER}"

# ---------- NEW: launch once per node ----------
RC_DIR=${TRAIN_DIR}/train_logs
PIDS=()
for i in "${!NODES[@]}"; do
    rm -f "${RC_DIR}/rc_${PBS_JOBID}_${i}"
    pbsdsh -n "${i}" -- bash -l "${NODE_LAUNCHER}" \
    "${i}" "${MASTER_ADDR}" "${MASTER_PORT}" "${RC_DIR}/rc_${PBS_JOBID}_${i}" \
    "${CONFIG_NAME}" "${PIXI_BIN}" "${EXTRA_ARGS[@]}" &
    PIDS+=($!)
done

# Wait for both nodes; stop early if either fails.
FAILED=0
while :; do
    DONE=0
    for i in "${!NODES[@]}"; do
        f="${RC_DIR}/rc_${PBS_JOBID}_${i}"
        if [[ -f "${f}" ]]; then
            DONE=$((DONE+1))
            [[ "$(<"${f}")" != "0" ]] && FAILED=1
        elif ! kill -0 "${PIDS[$i]}" 2>/dev/null; then
            echo "launcher for node ${i} exited without a result" >&2
            FAILED=1
        fi
    done
    (( FAILED == 1 || DONE == NUM_NODES )) && break
    sleep 20
done

# A real failure (not a walltime kill) must break the chain.
if (( FAILED )); then
    qdel "${NEXT_JOB}" || true
    exit 1   # PBS cleans up whatever is still running on the other node
fi

# Both nodes exited 0: max_epochs/max_steps was reached, so end the chain.
wait "${PIDS[@]}" || true
qdel "${NEXT_JOB}" || true