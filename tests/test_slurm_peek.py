import importlib.machinery
import importlib.util
import json
import subprocess
import tempfile
import unittest
from pathlib import Path
from unittest import mock

ROOT = Path(__file__).resolve().parents[1]
FIXTURES = ROOT / "tests" / "fixtures"
BIN = ROOT / "slurm-peek"

_loader = importlib.machinery.SourceFileLoader("slurm_peek", str(BIN))
_spec = importlib.util.spec_from_loader(_loader.name, _loader)
sp = importlib.util.module_from_spec(_spec)
_loader.exec_module(sp)


def fixture(name):
    return (FIXTURES / name).read_text(encoding="utf-8")


class JobParsingTest(unittest.TestCase):
    def test_running_job_from_json(self):
        job = json.loads(fixture("squeue.json"))["jobs"][0]
        parsed = sp.job_from_json(job, now=1796645161 + 6214)
        self.assertEqual(parsed, {
            "id": "852542",
            "name": "example-job",
            "partition": "short",
            "state": "RUNNING",
            "reason": None,
            "elapsed": 6214,
            "time_limit": 28800,
            "remaining": 22586,
            "nodes": 2,
            "nodelist": "node-a[024-025]",
            "gres": "gpu:h100:8",
            "cpus": 64,
            "mem": "750G",
        })

    def test_pending_and_array_jobs_from_json(self):
        jobs = json.loads(fixture("squeue_pending.json"))["jobs"]
        pending = sp.job_from_json(jobs[0], now=1796645161)
        self.assertEqual(pending["state"], "PENDING")
        self.assertEqual(pending["reason"], "Resources")
        self.assertEqual(pending["elapsed"], 0)
        self.assertIsNone(pending["remaining"])
        self.assertIsNone(pending["nodelist"])
        self.assertEqual(pending["time_limit"], 86400)
        self.assertEqual(pending["mem"], "4G")
        self.assertEqual(pending["gres"], "")

        array = sp.job_from_json(jobs[1], now=1796645161)
        self.assertEqual(array["id"], "852584_11")
        self.assertEqual(array["reason"], "JobArrayTaskLimit")
        self.assertEqual(array["gres"], "gpu:1")

    def test_jobs_from_text_fallback(self):
        lines = [line for line in fixture("squeue.txt").splitlines() if line]
        running, pending, array = (sp.job_from_text(line) for line in lines)

        self.assertEqual(running["state"], "RUNNING")
        self.assertIsNone(running["reason"])
        self.assertEqual(running["elapsed"], 6214)
        self.assertEqual(running["time_limit"], 28800)
        self.assertEqual(running["remaining"], 22586)
        self.assertEqual(running["gres"], "gpu:8")
        self.assertEqual(running["mem"], "750G")

        self.assertEqual(pending["reason"], "Resources")
        self.assertIsNone(pending["remaining"])
        self.assertEqual(pending["gres"], "")

        self.assertEqual(array["id"], "852584_[11-20%10]")
        self.assertEqual(array["gres"], "gpu:h100:1")

    def test_skips_malformed_text_line(self):
        self.assertIsNone(sp.job_from_text("not|enough|fields"))

    def test_memory_per_cpu_fallback(self):
        job = {
            "job_id": 1,
            "name": "mem",
            "partition": "batch",
            "job_state": ["RUNNING"],
            "state_reason": "None",
            "time_limit": {"set": True, "infinite": False, "number": 60},
            "start_time": {"set": True, "infinite": False, "number": 1000},
            "end_time": {"set": True, "infinite": False, "number": 4600},
            "node_count": {"set": True, "infinite": False, "number": 2},
            "nodes": "n[1-2]",
            "cpus": {"set": True, "infinite": False, "number": 16},
            "memory_per_node": {"set": False, "infinite": False, "number": 0},
            "memory_per_cpu": {"set": True, "infinite": False, "number": 2048},
            "tres_alloc_str": "",
            "gres_detail": [],
        }
        self.assertEqual(sp.job_from_json(job, now=1000)["mem"], "16G")


class HelpersTest(unittest.TestCase):
    def test_slurm_seconds(self):
        cases = {
            "1-02:03:04": 93784,
            "1:43:34": 6214,
            "8:00:00": 28800,
            "20:00": 1200,
            "0:00": 0,
            "N/A": None,
            "UNLIMITED": None,
            "": None,
        }
        for text, expected in cases.items():
            self.assertEqual(sp.slurm_seconds(text), expected, text)

    def test_format_mem(self):
        self.assertEqual(sp.format_mem(768000), "750G")
        self.assertEqual(sp.format_mem(4096), "4G")
        self.assertEqual(sp.format_mem(0), "")
        self.assertEqual(sp.format_mem(1536), "1536M")

    def test_gpu_count(self):
        self.assertEqual(sp.gpu_count("gpu:h100:4"), 4)
        self.assertEqual(sp.gpu_count("gpu:h100:4(IDX:0-3)"), 4)
        self.assertEqual(sp.gpu_count("gpu:h100:0(IDX:N/A)"), 0)
        self.assertEqual(sp.gpu_count("gpu:0"), 0)
        self.assertEqual(sp.gpu_count("(null)"), 0)
        self.assertEqual(sp.gpu_count("gpu:a100:2,gpu:h100:2"), 4)

    def test_gpu_models(self):
        self.assertEqual(sp.gpu_models("gpu:h100:4"), ["h100"])
        self.assertEqual(sp.gpu_models("gpu:4"), [])
        self.assertEqual(sp.gpu_models("gpu:a100:2,gpu:h100:2"), ["a100", "h100"])
        self.assertEqual(sp.gpu_models(""), [])

    def test_tres_gpu_count(self):
        self.assertEqual(sp.tres_gpu_count("cpu=8,gres/gpu=2"), 2)
        self.assertEqual(sp.tres_gpu_count("gres/gpu:h100=4"), 4)
        self.assertEqual(sp.tres_gpu_count("cpu=8"), 0)


class ResourcesTest(unittest.TestCase):
    def test_from_sinfo_json(self):
        self.assertEqual(sp.parse_resources_json(fixture("sinfo.json")), [
            {"partition": "instant", "features": "gpu", "gres": "gpu:h100:4",
             "gpu_model": "h100", "nodes": 58, "nodes_free": 17,
             "cpus": 16704, "cpus_free": 12974, "gpus": 232, "gpus_free": 73},
            {"partition": "instant", "features": "cpu", "gres": "",
             "gpu_model": "", "nodes": 44, "nodes_free": 12,
             "cpus": 8448, "cpus_free": 3442, "gpus": 0, "gpus_free": 0},
            {"partition": "long", "features": "gpu", "gres": "gpu:h100:4",
             "gpu_model": "h100", "nodes": 40, "nodes_free": 14,
             "cpus": 11520, "cpus_free": 9486, "gpus": 160, "gpus_free": 60},
            {"partition": "long", "features": "cpu", "gres": "",
             "gpu_model": "", "nodes": 24, "nodes_free": 9,
             "cpus": 4608, "cpus_free": 2120, "gpus": 0, "gpus_free": 0},
            {"partition": "short", "features": "gpu", "gres": "gpu:h100:4",
             "gpu_model": "h100", "nodes": 56, "nodes_free": 15,
             "cpus": 16128, "cpus_free": 12398, "gpus": 224, "gpus_free": 65},
            {"partition": "short", "features": "cpu", "gres": "",
             "gpu_model": "", "nodes": 43, "nodes_free": 12,
             "cpus": 8256, "cpus_free": 3258, "gpus": 0, "gpus_free": 0},
        ])

    def test_from_scontrol_text(self):
        self.assertEqual(sp.parse_resources_text(fixture("scontrol.txt")), [
            {"partition": "instant", "features": "gpu", "gres": "gpu:h100:4",
             "gpu_model": "h100", "nodes": 2, "nodes_free": 1,
             "cpus": 576, "cpus_free": 544, "gpus": 8, "gpus_free": 4},
            {"partition": "instant", "features": "cpu", "gres": "",
             "gpu_model": "", "nodes": 1, "nodes_free": 0,
             "cpus": 192, "cpus_free": 8, "gpus": 0, "gpus_free": 0},
            {"partition": "long", "features": "gpu", "gres": "gpu:h100:4",
             "gpu_model": "h100", "nodes": 2, "nodes_free": 1,
             "cpus": 576, "cpus_free": 544, "gpus": 8, "gpus_free": 4},
            {"partition": "long", "features": "cpu", "gres": "",
             "gpu_model": "", "nodes": 1, "nodes_free": 0,
             "cpus": 192, "cpus_free": 8, "gpus": 0, "gpus_free": 0},
            {"partition": "short", "features": "gpu", "gres": "gpu:h100:4",
             "gpu_model": "h100", "nodes": 2, "nodes_free": 1,
             "cpus": 576, "cpus_free": 544, "gpus": 8, "gpus_free": 4},
            {"partition": "short", "features": "cpu", "gres": "",
             "gpu_model": "", "nodes": 1, "nodes_free": 0,
             "cpus": 192, "cpus_free": 8, "gpus": 0, "gpus_free": 0},
        ])

    def test_generic_cluster_without_gpus(self):
        self.assertEqual(sp.parse_resources_json(fixture("sinfo_generic.json")), [
            {"partition": "batch", "features": "avx512", "gres": "", "gpu_model": "",
             "nodes": 6, "nodes_free": 4, "cpus": 192, "cpus_free": 160,
             "gpus": 0, "gpus_free": 0},
        ])

    def test_multi_gpu_node(self):
        self.assertEqual(sp.parse_resources_json(fixture("sinfo_multi_gpu.json")), [
            {"partition": "gpu", "features": "gpu", "gres": "gpu:a100:2,gpu:h100:2",
             "gpu_model": "a100+h100", "nodes": 2, "nodes_free": 2,
             "cpus": 64, "cpus_free": 64, "gpus": 8, "gpus_free": 8},
        ])


class OutputTest(unittest.TestCase):
    def test_json_stream(self):
        stream = fixture("squeue.json") + sp.SEP + "\n" + fixture("sinfo.json")
        result = sp.parse_output(stream)
        self.assertIsNone(result["error"])
        self.assertEqual(len(result["jobs"]), 1)
        self.assertEqual(len(result["resources"]), 6)
        self.assertEqual(len(result["gpu_free"]), 3)

    def test_text_fallback_stream(self):
        stream = (
            sp.FALLBACK + "\n" + fixture("squeue.txt")
            + sp.SEP + "\n"
            + sp.SINFO_FALLBACK + "\n" + fixture("scontrol.txt")
        )
        result = sp.parse_output(stream)
        self.assertIsNone(result["error"])
        self.assertEqual(len(result["jobs"]), 3)
        self.assertEqual(len(result["resources"]), 6)
        self.assertEqual(len(result["gpu_free"]), 3)

    def test_broken_stream_still_returns_json(self):
        result = sp.parse_output("not json" + sp.SEP + "{}")
        self.assertIsNotNone(result["error"])
        self.assertEqual(result["jobs"], [])
        self.assertEqual(result["resources"], [])
        self.assertEqual(result["gpu_free"], [])


class FetchTest(unittest.TestCase):
    class _Result:
        def __init__(self, stdout):
            self.stdout = stdout
            self.stderr = ""
            self.returncode = 0

    def test_retries_text_when_json_shape_is_unknown(self):
        bad = self._Result("not json" + sp.SEP + "not json")
        good = self._Result(
            sp.FALLBACK + "\n" + fixture("squeue.txt")
            + sp.SEP + "\n"
            + sp.SINFO_FALLBACK + "\n" + fixture("scontrol.txt")
        )
        with mock.patch.object(sp, "_run", side_effect=[(bad, None), (good, None)]) as run:
            document = sp.fetch(host="cluster")
        self.assertIsNone(document["error"])
        self.assertEqual(len(document["jobs"]), 3)
        self.assertEqual(len(document["resources"]), 6)
        self.assertEqual(run.call_count, 2)

    def test_does_not_retry_transport_errors(self):
        with mock.patch.object(sp, "_run", return_value=(None, "transport: boom")) as run:
            document = sp.fetch(host="cluster")
        self.assertEqual(document["error"], "transport: boom")
        self.assertEqual(run.call_count, 1)


class CliTest(unittest.TestCase):
    def test_offline_outputs_normalized_json(self):
        proc = subprocess.run(
            [str(BIN), "--offline", str(FIXTURES / "offline.json"), "--json"],
            capture_output=True, text=True,
        )
        self.assertEqual(proc.returncode, 0, proc.stderr)
        self.assertEqual(json.loads(proc.stdout), json.loads(fixture("offline.json")))

    def test_missing_offline_file_is_a_usage_error(self):
        proc = subprocess.run(
            [str(BIN), "--offline", str(FIXTURES / "nope.json")],
            capture_output=True, text=True,
        )
        self.assertEqual(proc.returncode, 2)
        self.assertIn("cannot read offline file", proc.stderr)

    def test_relative_offline_path_from_config(self):
        with tempfile.TemporaryDirectory() as tmp:
            directory = Path(tmp)
            (directory / "config.json").write_text(
                json.dumps({"offline": "offline.json"}), encoding="utf-8"
            )
            (directory / "offline.json").write_text(
                fixture("offline.json"), encoding="utf-8"
            )
            proc = subprocess.run(
                [str(BIN), "--config", str(directory / "config.json")],
                capture_output=True, text=True,
            )
        self.assertEqual(proc.returncode, 0, proc.stderr)
        self.assertEqual(len(json.loads(proc.stdout)["jobs"]), 2)


if __name__ == "__main__":
    unittest.main()
