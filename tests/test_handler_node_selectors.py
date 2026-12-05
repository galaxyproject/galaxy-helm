"""Check chart-wide and handler-specific node selectors in rendered Deployments."""

import unittest

from test_refdata import render


def selectors(values):
    result = {}
    for document in render(values):
        if document["kind"] == "Deployment":
            name = document["metadata"]["name"].removeprefix("reference-test-galaxy-")
            result[name] = document["spec"]["template"]["spec"].get("nodeSelector")
    return result


class HandlerNodeSelectorTests(unittest.TestCase):
    def test_chart_wide_selector_is_the_default(self):
        global_selector = {"region": "general"}
        for overrides, expected in (({}, None), ({"nodeSelector": global_selector}, global_selector)):
            with self.subTest(overrides=overrides):
                rendered = selectors(overrides)
                for name in ("job-0", "web", "workflow", "nginx"):
                    self.assertEqual(rendered[name], expected)

    def test_handler_selector_can_replace_or_clear_chart_wide_selector(self):
        global_selector = {"region": "general"}
        rendered = selectors(
            {
                "nodeSelector": global_selector,
                "jobHandlers": {"nodeSelector": {"pool": "jobs"}},
                "webHandlers": {"nodeSelector": {"pool": "web"}},
                "workflowHandlers": {"nodeSelector": {}},
            }
        )
        self.assertEqual(rendered["job-0"], {"pool": "jobs"})
        self.assertEqual(rendered["web"], {"pool": "web"})
        self.assertIsNone(rendered["workflow"])
        self.assertEqual(rendered["nginx"], global_selector)
