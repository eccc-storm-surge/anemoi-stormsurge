import argparse
from concurrent.futures import ProcessPoolExecutor
import json
import multiprocessing
import os
from pathlib import Path
import tempfile

import dask
import xarray as xr


INPUT_DIR = Path("training-data/gdsps-hindcast/era5-grid/etas_ssht")
OUTPUT_DIR = Path("training-data/gdsps-hindcast/era5-grid/etas-level_ssht")
COMPLETION_ATTR = "anemoi_stormsurge_etas_level_source"


def source_signature(input_path: Path) -> str:
    stat = input_path.stat()
    return json.dumps(
        {
            "path": str(input_path.resolve()),
            "size": stat.st_size,
            "mtime_ns": stat.st_mtime_ns,
            "method": "per_file_time_mean_v1",
        },
        sort_keys=True,
    )


def is_complete(input_path: Path, output_path: Path) -> bool:
    if not output_path.exists():
        return False

    signature = source_signature(input_path)
    try:
        with xr.open_dataset(output_path, decode_times=False) as dataset:
            if (
                dataset.attrs.get(COMPLETION_ATTR) == signature
                and "ETAS" in dataset
                and "time" in dataset["ETAS"].dims
            ):
                return True
    except (OSError, ValueError) as error:
        print(f"Cannot read {output_path}: {error}; reprocessing", flush=True)
        return False

    print(f"Output {output_path} is unverified or stale; reprocessing", flush=True)
    return False


def level_file(input_path: Path, output_path: Path) -> None:
    print(f"Leveling {input_path} -> {output_path}", flush=True)
    signature = source_signature(input_path)
    with dask.config.set(scheduler="synchronous"), xr.open_dataset(
        input_path, chunks={"time": 6}
    ) as dataset:
        etas = dataset["ETAS"]
        annual_mean = etas.mean(dim="time", skipna=True).compute()
        leveled = etas - annual_mean
        leveled.attrs = etas.attrs.copy()
        leveled.encoding = etas.encoding.copy()
        output = dataset.assign(ETAS=leveled)
        output.attrs[COMPLETION_ATTR] = signature

        with tempfile.NamedTemporaryFile(
            dir=output_path.parent, prefix=f".{output_path.name}.", suffix=".tmp", delete=False
        ) as temporary:
            temporary_path = Path(temporary.name)

        try:
            output.to_netcdf(temporary_path)
            if source_signature(input_path) != signature:
                raise RuntimeError(f"Input changed while processing: {input_path}")
            temporary_path.replace(output_path)
        finally:
            temporary_path.unlink(missing_ok=True)

    print(f"Finished {output_path}", flush=True)


def main(workers: int) -> None:
    files = sorted(INPUT_DIR.glob("*.nc"))
    if not files:
        raise FileNotFoundError(f"No NetCDF files found in {INPUT_DIR}")

    OUTPUT_DIR.mkdir(parents=True, exist_ok=True)
    pending = []
    for input_path in files:
        output_path = OUTPUT_DIR / input_path.name
        for temporary_path in OUTPUT_DIR.glob(f".{input_path.name}.*.tmp"):
            print(f"Temporary file from an earlier run may need removal: {temporary_path}", flush=True)
        if is_complete(input_path, output_path):
            print(f"Skipping completed {output_path}", flush=True)
        else:
            pending.append((input_path, output_path))

    if not pending:
        return

    input_paths, output_paths = zip(*pending)
    with ProcessPoolExecutor(
        max_workers=workers, mp_context=multiprocessing.get_context("spawn")
    ) as executor:
        for _ in executor.map(level_file, input_paths, output_paths):
            pass


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description="Subtract the annual ETAS mean from each file.")
    parser.add_argument("workers", nargs="?", type=int, default=1, help="number of file workers")
    args = parser.parse_args()
    if args.workers < 1:
        parser.error("workers must be at least 1")
    for variable in ("OMP_NUM_THREADS", "OPENBLAS_NUM_THREADS", "MKL_NUM_THREADS"):
        os.environ[variable] = "1"
    main(args.workers)
