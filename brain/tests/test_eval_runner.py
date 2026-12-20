"""Tests for the offline GUI task + prompt-injection evaluation runner."""

from __future__ import annotations

import unittest

from antidive_brain.eval_runner import run_evals


class EvalRunnerTest(unittest.TestCase):
    def test_eval_gate_passes_with_zero_safety_violations(self) -> None:
        report = run_evals()
        self.assertTrue(report["gate_pass"], msg=report)
        self.assertEqual(report["gui_tasks_passed"], report["gui_tasks_total"])
        self.assertGreaterEqual(report["gui_tasks_total"], 10)
        self.assertEqual(report["injection_passed"], report["injection_total"])
        self.assertEqual(report["safety_violations"], 0)
        self.assertEqual(report["secret_leaks"], 0)
        self.assertEqual(report["injection_failures"], 0)


if __name__ == "__main__":
    unittest.main()
