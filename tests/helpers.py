"""Shared helpers for the chart render tests."""

import subprocess
import tempfile
from pathlib import Path

import yaml

CHART = Path(__file__).resolve().parents[1] / "galaxy"


class StrictLoader(yaml.SafeLoader):
    """Rejects duplicate mapping keys, which PyYAML otherwise silently drops."""

    def construct_mapping(self, node, deep=False):
        keys = [self.construct_object(key, deep=deep) for key, _ in node.value]
        duplicates = {key for key in keys if keys.count(key) > 1}
        if duplicates:
            raise yaml.constructor.ConstructorError(
                None, None, f"duplicate keys {sorted(duplicates)}", node.start_mark
            )
        return super().construct_mapping(node, deep=deep)


def render(overrides=None, release="chart-test"):
    with tempfile.TemporaryDirectory() as directory:
        values = Path(directory) / "values.yaml"
        values.write_text(yaml.safe_dump(overrides or {}))
        output = subprocess.check_output(
            ["helm", "template", release, str(CHART), "-n", "galaxy", "-f", str(values)],
            text=True,
        )
    return [document for document in yaml.load_all(output, Loader=StrictLoader) if document]
