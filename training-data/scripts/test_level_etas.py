import os
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

import numpy as np
import xarray as xr

import level_etas


class LevelEtasTest(unittest.TestCase):
    def test_levels_each_file_and_preserves_other_data(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            input_dir = root / "input"
            output_dir = root / "output"
            input_dir.mkdir()
            values = np.array(
                [[[1, np.nan, np.nan]], [[3, 5, np.nan]], [[5, 9, np.nan]]],
                dtype=np.float32,
            )
            for year, offset in ((1993, 0), (1994, 10)):
                dataset = xr.Dataset(
                    {
                        "ETAS": (("time", "y", "x"), values + offset, {"units": "m"}),
                        "SSHT": (("time", "y", "x"), values + 20),
                    },
                    coords={"time": [0, 1, 2]},
                    attrs={"description": "test data"},
                )
                dataset.to_netcdf(input_dir / f"etas_ssht_y{year}.nc")

            with patch.object(level_etas, "INPUT_DIR", input_dir), patch.object(
                level_etas, "OUTPUT_DIR", output_dir
            ):
                level_etas.main(2)

            for year in (1993, 1994):
                with xr.open_dataset(output_dir / f"etas_ssht_y{year}.nc") as result:
                    np.testing.assert_allclose(
                        result.ETAS.values,
                        [[[-2, np.nan, np.nan]], [[0, -2, np.nan]], [[2, 2, np.nan]]],
                        equal_nan=True,
                    )
                    np.testing.assert_allclose(result.SSHT.values, values + 20, equal_nan=True)
                    self.assertEqual(result.ETAS.attrs["units"], "m")
                    self.assertEqual(result.attrs["description"], "test data")

    def test_failed_write_preserves_existing_output(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            input_path = root / "input.nc"
            output_path = root / "output.nc"
            xr.Dataset({"ETAS": ("time", [1.0, 3.0])}).to_netcdf(input_path)
            output_path.write_bytes(b"existing output")

            with patch.object(xr.Dataset, "to_netcdf", side_effect=OSError("write failed")):
                with self.assertRaisesRegex(OSError, "write failed"):
                    level_etas.level_file(input_path, output_path)

            self.assertEqual(output_path.read_bytes(), b"existing output")
            self.assertEqual(sorted(path.name for path in root.iterdir()), ["input.nc", "output.nc"])

    def test_worker_failure_is_reported(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            input_dir = root / "input"
            input_dir.mkdir()
            xr.Dataset({"SSHT": ("time", [1.0])}).to_netcdf(input_dir / "invalid.nc")
            with patch.object(level_etas, "INPUT_DIR", input_dir), patch.object(
                level_etas, "OUTPUT_DIR", root / "output"
            ):
                with self.assertRaisesRegex(KeyError, "ETAS"):
                    level_etas.main(2)

    def test_resume_skips_completed_and_reprocesses_stale_or_invalid_output(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            input_dir = root / "input"
            output_dir = root / "output"
            input_dir.mkdir()
            input_path = input_dir / "etas.nc"
            output_path = output_dir / input_path.name
            xr.Dataset({"ETAS": ("time", [1.0, 3.0])}).to_netcdf(input_path)

            with patch.object(level_etas, "INPUT_DIR", input_dir), patch.object(
                level_etas, "OUTPUT_DIR", output_dir
            ):
                level_etas.main(2)
                with patch.object(
                    level_etas, "ProcessPoolExecutor", side_effect=AssertionError("not skipped")
                ):
                    level_etas.main(2)

                stat = input_path.stat()
                os.utime(input_path, ns=(stat.st_atime_ns, stat.st_mtime_ns + 1_000_000_000))
                self.assertFalse(level_etas.is_complete(input_path, output_path))
                level_etas.main(2)
                self.assertTrue(level_etas.is_complete(input_path, output_path))

                output_path.write_bytes(b"invalid netcdf")
                self.assertFalse(level_etas.is_complete(input_path, output_path))
                level_etas.main(2)
                self.assertTrue(level_etas.is_complete(input_path, output_path))

    def test_changed_input_does_not_replace_output(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            input_path = root / "input.nc"
            output_path = root / "output.nc"
            xr.Dataset({"ETAS": ("time", [1.0, 3.0])}).to_netcdf(input_path)
            output_path.write_bytes(b"existing output")

            with patch.object(level_etas, "source_signature", side_effect=["before", "after"]):
                with self.assertRaisesRegex(RuntimeError, "Input changed"):
                    level_etas.level_file(input_path, output_path)

            self.assertEqual(output_path.read_bytes(), b"existing output")
            self.assertEqual(sorted(path.name for path in root.iterdir()), ["input.nc", "output.nc"])


if __name__ == "__main__":
    unittest.main()
