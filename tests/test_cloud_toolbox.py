"""Check how the Cloud toolset reaches Galaxy processes, nginx and Kubernetes jobs.

Run with: python -m unittest discover -s tests -v (requires Helm and PyYAML).
"""

import subprocess
import tempfile
import unittest
from pathlib import Path

import yaml

from test_refdata import CHART, configurations, render

CLOUD = "/cvmfs/cloud.galaxyproject.org"
NATIVE = {"cloudToolbox": {"source": "cvmfs"}}
ARCHIVE = {"cloudToolbox": {"source": "archive"}}
CONSUMERS = {
    "reference-test-galaxy-web", "reference-test-galaxy-job-0", "reference-test-galaxy-workflow",
    "reference-test-galaxy-celery", "reference-test-galaxy-celery-beat", "reference-test-galaxy-nginx",
}


def cloud_mounts(documents):
    """Map each consumer deployment to its Cloud toolset mount and the volume behind it."""
    mounts = {}
    for document in documents:
        if document["kind"] != "Deployment" or document["metadata"]["name"] not in CONSUMERS:
            continue
        pod = document["spec"]["template"]["spec"]
        volumes = {volume["name"]: volume for volume in pod.get("volumes", [])}
        for container in pod["containers"]:
            for mount in container.get("volumeMounts", []):
                if mount["mountPath"] == CLOUD:
                    mounts[document["metadata"]["name"]] = (mount, volumes.get(mount["name"]))
    return mounts


def render_error(overrides):
    """Return Helm's error for values the chart must reject."""
    with tempfile.TemporaryDirectory() as directory:
        values = Path(directory) / "values.yaml"
        values.write_text(yaml.safe_dump(overrides))
        result = subprocess.run(
            ["helm", "template", "reference-test", str(CHART), "-f", str(values)],
            capture_output=True, text=True,
        )
    assert result.returncode != 0, "the chart rendered values it should reject"
    return result.stderr


def setup_containers(documents):
    return {
        container["name"]
        for document in documents if document["kind"] == "Job"
        for container in document["spec"]["template"]["spec"].get("initContainers", [])
        + document["spec"]["template"]["spec"]["containers"]
    }


def scripts(documents):
    for document in documents:
        if document["kind"] in ("Deployment", "Job"):
            pod = document["spec"]["template"]["spec"]
            for container in pod.get("initContainers", []) + pod["containers"]:
                yield " ".join(container.get("command", []) + container.get("args", []))


class CloudToolboxTests(unittest.TestCase):
    def test_native_mounts_the_repository_everywhere_without_downloads(self):
        documents = render(NATIVE)
        mounts = cloud_mounts(documents)
        self.assertEqual(set(mounts), CONSUMERS)
        for name, (mount, volume) in mounts.items():
            with self.subTest(deployment=name):
                self.assertEqual(mount["subPath"], "cloud.galaxyproject.org")
                self.assertTrue(mount["readOnly"])
                self.assertEqual(mount["mountPropagation"], "HostToContainer")
                self.assertEqual(
                    volume["persistentVolumeClaim"]["claimName"], "reference-test-galaxy-refdata-gxy-pvc"
                )
        self.assertFalse({name for name in setup_containers(documents) if "cloud-repo" in name})
        self.assertFalse(any("init_clone_done" in script for script in scripts(documents)))

    def test_native_configures_galaxy_and_kubernetes_jobs(self):
        galaxy, jobs = configurations(render(NATIVE))
        self.assertEqual(
            galaxy["tool_config_file"], f"/galaxy/server/config/tool_conf.xml,{CLOUD}/config/shed_tool_conf.xml"
        )
        self.assertEqual(galaxy["data_manager_config_file"], f"{CLOUD}/config/shed_data_manager_conf.xml")
        self.assertEqual(
            galaxy["tool_source_stores"]["cvmfs_cloud"]["external_store_directory"],
            f"{CLOUD}/config/tool_source_store",
        )
        claims = jobs["runners"]["k8s"]["k8s_persistent_volume_claims"].split(",")
        self.assertIn(f"reference-test-galaxy-refdata-gxy-pvc/cloud.galaxyproject.org:{CLOUD}:r", claims)
        self.assertFalse([claim for claim in claims if "cvmfsclone" in claim])

    def test_default_is_native(self):
        default, native = render(), render(NATIVE)
        self.assertEqual(cloud_mounts(default), cloud_mounts(native))
        self.assertEqual(setup_containers(default), setup_containers(native))
        self.assertEqual(configurations(default)[0]["tool_config_file"], configurations(native)[0]["tool_config_file"])

    def test_archive_downloads_onto_the_shared_volume(self):
        documents = render(ARCHIVE)
        mounts = cloud_mounts(documents)
        self.assertEqual(set(mounts), CONSUMERS)
        for name, (mount, volume) in mounts.items():
            with self.subTest(deployment=name):
                self.assertEqual(mount["subPath"], "cvmfsclone")
                self.assertEqual(volume["persistentVolumeClaim"]["claimName"], "reference-test-galaxy-pvc")
        self.assertTrue({
            "galaxy-init-cloud-repo", "galaxy-init-cloud-repo-partial", "galaxy-init-cloud-repo-full",
        }.issubset(setup_containers(documents)))
        self.assertTrue(any("init_clone_done" in script for script in scripts(documents)))

    def test_no_toolset_leaves_only_local_tools(self):
        cases = {
            "none": {"cloudToolbox": {"source": "none"}},
            "disabled archive": {**ARCHIVE, "setupJob": {"downloadToolConfs": {"enabled": False}}},
        }
        for case, overrides in cases.items():
            with self.subTest(case=case):
                documents = render(overrides)
                self.assertEqual(cloud_mounts(documents), {})
                self.assertFalse(setup_containers(documents) & {"galaxy-init-cloud-repo"})
                galaxy, _ = configurations(documents)
                self.assertEqual(galaxy["tool_config_file"], "/galaxy/server/config/tool_conf.xml")

    def test_native_requires_cvmfs_reference_data(self):
        for refdata in ({"enabled": False}, {"type": "s3csi"}):
            with self.subTest(refdata=refdata):
                self.assertIn("needs refdata.enabled: true and refdata.type: cvmfs",
                              render_error({**NATIVE, "refdata": refdata}))

    def test_unknown_source_is_rejected(self):
        self.assertIn('must be cvmfs, archive or none, not "gcs"',
                      render_error({"cloudToolbox": {"source": "gcs"}}))

    def test_native_rejects_mounting_the_repository_twice(self):
        additional = {"cloud.galaxyproject.org": {"enabled": True}}
        self.assertIn("already mounts cloud.galaxyproject.org", render_error(
            {**NATIVE, "refdata": {"cvmfsAdditionalRepositories": additional}}))


if __name__ == "__main__":
    unittest.main()
