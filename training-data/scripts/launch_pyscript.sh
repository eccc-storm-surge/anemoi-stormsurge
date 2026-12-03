#ord_soumet= -cpus 256 -cm 650G  -t 10800 -jn pyscript -mach ppp8

# cmd line launch example: 
#           
#           ord_soumet ./scripts/launch_pyscript.sh -args $(pwd) src/loadprogs/tools/merge_nemo_forcings.py 

. r.load.dot /fs/ssm/eccc/cmd/cmds/apps/pixi/202607/00/pixi_0.75.0_all

work_dir=${1:-"/home/olh001/Python/anemoi-stormsurge"}
pyscript=${2?"Path to the script should be passed as second arg"}
shift 2


echo "Launching ${pyscript} in ${work_dir}"

cd "${work_dir}" || exit 1

pixi run --offline python -u "${pyscript}" "$@"
