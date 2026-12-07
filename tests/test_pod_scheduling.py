"""Check chart-wide and per-handler pod scheduling in rendered Deployments."""

import unittest

import helpers

FIELDS = ("nodeSelector", "affinity", "tolerations")
CHART_WIDE = {
    "nodeSelector": {"region": "general"},
    "affinity": {"podAntiAffinity": {"preferredDuringSchedulingIgnoredDuringExecution": []}},
    "tolerations": [{"key": "general", "operator": "Exists"}],
}
HANDLERS = {
    "jobHandlers": "job-0", "webHandlers": "web", "workflowHandlers": "workflow",
    "celery": "celery", "celeryBeat": "celery-beat",
}


def scheduling(values):
    result = {}
    for document in helpers.render(values):
        if document["kind"] == "Deployment":
            name = document["metadata"]["name"].removeprefix("chart-test-galaxy-")
            pod = document["spec"]["template"]["spec"]
            result[name] = {field: pod.get(field) for field in FIELDS}
    return result


class PodSchedulingTests(unittest.TestCase):
    def test_no_scheduling_by_default(self):
        for name, fields in scheduling({}).items():
            with self.subTest(deployment=name):
                self.assertEqual(fields, dict.fromkeys(FIELDS))

    def test_chart_wide_values_apply_to_every_deployment(self):
        rendered = scheduling({**CHART_WIDE, "metrics": {"enabled": True}})
        self.assertTrue({"job-0", "web", "workflow", "nginx", "tusd", "metrics-scraper"} <= set(rendered))
        for name, fields in rendered.items():
            with self.subTest(deployment=name):
                self.assertEqual(fields, CHART_WIDE)

    def test_handler_values_replace_chart_wide_values(self):
        overrides = {
            handler: {
                "nodeSelector": {"pool": deployment},
                "affinity": {"nodeAffinity": {"preferredDuringSchedulingIgnoredDuringExecution": []}},
                "tolerations": [{"key": deployment, "operator": "Exists"}],
            }
            for handler, deployment in HANDLERS.items()
        }
        rendered = scheduling({**CHART_WIDE, **overrides})
        for handler, deployment in HANDLERS.items():
            with self.subTest(deployment=deployment):
                self.assertEqual(rendered[deployment], overrides[handler])
        self.assertEqual(rendered["nginx"], CHART_WIDE)

    def test_empty_handler_values_use_chart_wide_values(self):
        empty = {"nodeSelector": {}, "affinity": {}, "tolerations": []}
        rendered = scheduling({**CHART_WIDE, **{handler: empty for handler in HANDLERS}})
        for deployment in HANDLERS.values():
            with self.subTest(deployment=deployment):
                self.assertEqual(rendered[deployment], CHART_WIDE)

    def test_pod_spec_extra_takes_precedence(self):
        extra = {"podSpecExtra": {"nodeSelector": {"pool": "extra"}}}
        components = ("webHandlers", "jobHandlers", "workflowHandlers", "celery", "celeryBeat", "tusd")
        rendered = scheduling({**CHART_WIDE, **{component: extra for component in components}})
        for deployment in ("web", "nginx", "job-0", "workflow", "celery", "celery-beat", "tusd"):
            with self.subTest(deployment=deployment):
                self.assertEqual(rendered[deployment]["nodeSelector"], {"pool": "extra"})
                self.assertEqual(rendered[deployment]["tolerations"], CHART_WIDE["tolerations"])
