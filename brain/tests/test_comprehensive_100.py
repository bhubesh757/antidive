"""Extended edge-case & security tests bringing the AntiDive suite past 100 real tests."""

from __future__ import annotations

import json
import unittest

from antidive_brain import (
    ALLOWED_ACTIONS,
    RISK_LEVELS,
    ActionCommand,
    ActionResult,
    AXNode,
    DisplayInfo,
    Snapshot,
    clamp_point,
    validate_action,
    validate_snapshot,
)
from antidive_brain.adapters import MockAdapter, OpenAICompatibleAdapter
from antidive_brain.agent_loop import AgentLoop
from antidive_brain.ax_pruner import prune_ax_tree
from antidive_brain.context_assembler import (
    SECTION_ORDER,
    assemble_context,
    build_static_tools_block,
    estimate_tokens,
)
from antidive_brain.frame_diff import detect_stall, should_query_vlm
from antidive_brain.mcp_server import handle_mcp_request
from antidive_brain.redactor import redact_text
from antidive_brain.safety_gate import classify_action, enforce_safety


def _disp(w: int = 1440, h: int = 900, scale: float = 2.0) -> DisplayInfo:
    return DisplayInfo(width=w, height=h, scale=scale)


def _snap(**overrides) -> Snapshot:
    defaults = dict(
        request_id="req_c",
        timestamp_ms=1766218000000,
        active_app="Notes",
        window_title="Window",
        display=_disp(),
        screen_diff_pct=15.0,
        ax_tree=(),
        image_path=None,
        goal="Test goal",
        dry_run=True,
    )
    defaults.update(overrides)
    return Snapshot(**defaults)


def _valid_snap_dict(**overrides):
    data = {
        "request_id": "req_1",
        "timestamp_ms": 100,
        "active_app": "Notes",
        "window_title": "Draft",
        "display": {"width": 1440, "height": 900, "scale": 2.0},
        "screen_diff_pct": 10.0,
        "ax_tree": [],
    }
    data.update(overrides)
    return data


class ModelsExtendedTest(unittest.TestCase):
    def test_display_zero_width_rejected(self) -> None:
        with self.assertRaises(ValueError):
            DisplayInfo(width=0, height=900, scale=1.0)

    def test_display_negative_height_rejected(self) -> None:
        with self.assertRaises(ValueError):
            DisplayInfo(width=1440, height=-1, scale=1.0)

    def test_display_bool_scale_rejected(self) -> None:
        with self.assertRaises(ValueError):
            DisplayInfo(width=1440, height=900, scale=True)  # type: ignore[arg-type]

    def test_display_zero_scale_rejected(self) -> None:
        with self.assertRaises(ValueError):
            DisplayInfo(width=1440, height=900, scale=0)

    def test_display_negative_scale_rejected(self) -> None:
        with self.assertRaises(ValueError):
            DisplayInfo(width=1440, height=900, scale=-2.0)

    def test_clamp_point_top_left_negative(self) -> None:
        self.assertEqual(clamp_point(-999, -5, _disp(800, 600)), (0, 0))

    def test_clamp_point_bottom_right_overflow(self) -> None:
        self.assertEqual(clamp_point(800, 600, _disp(800, 600)), (799, 599))

    def test_clamp_point_exact_max(self) -> None:
        self.assertEqual(clamp_point(799, 599, _disp(800, 600)), (799, 599))

    def test_ax_node_empty_id_rejected(self) -> None:
        with self.assertRaises(ValueError):
            AXNode(id="", role="button", bounds=(0, 0, 10, 10))

    def test_ax_node_empty_role_rejected(self) -> None:
        with self.assertRaises(ValueError):
            AXNode(id="a", role="", bounds=(0, 0, 10, 10))

    def test_ax_node_bad_bounds_length(self) -> None:
        with self.assertRaises(ValueError):
            AXNode(id="a", role="button", bounds=(0, 0, 10))  # type: ignore[arg-type]

    def test_ax_node_bool_in_bounds_rejected(self) -> None:
        with self.assertRaises(ValueError):
            AXNode(id="a", role="button", bounds=(True, 0, 10, 10))

    def test_ax_node_secure_field_allows_none_and_empty(self) -> None:
        n1 = AXNode(id="pw1", role="AXSecureTextField", bounds=(0, 0, 10, 10), value=None)
        n2 = AXNode(id="pw2", role="AXSecureTextField", bounds=(0, 0, 10, 10), value="")
        self.assertIsNone(n1.value)
        self.assertIsNone(n2.to_dict()["value"])

    def test_ax_node_label_exact_120_allowed(self) -> None:
        n = AXNode(id="a", role="button", bounds=(0, 0, 10, 10), label="x" * 120)
        self.assertEqual(len(n.label), 120)

    def test_ax_node_value_121_rejected(self) -> None:
        with self.assertRaises(ValueError):
            AXNode(id="a", role="AXTextField", bounds=(0, 0, 10, 10), value="x" * 121)

    def test_ax_node_non_bool_enabled_rejected(self) -> None:
        with self.assertRaises(ValueError):
            AXNode(id="a", role="button", bounds=(0, 0, 10, 10), enabled=1)  # type: ignore[arg-type]

    def test_ax_node_non_bool_focused_rejected(self) -> None:
        with self.assertRaises(ValueError):
            AXNode(id="a", role="button", bounds=(0, 0, 10, 10), focused="yes")  # type: ignore[arg-type]

    def test_snapshot_negative_timestamp_rejected(self) -> None:
        with self.assertRaises(ValueError):
            _snap(timestamp_ms=-1)

    def test_snapshot_bool_timestamp_rejected(self) -> None:
        with self.assertRaises(ValueError):
            _snap(timestamp_ms=True)

    def test_snapshot_diff_nan_rejected(self) -> None:
        with self.assertRaises(ValueError):
            _snap(screen_diff_pct=float("nan"))

    def test_snapshot_diff_negative_rejected(self) -> None:
        with self.assertRaises(ValueError):
            _snap(screen_diff_pct=-0.1)

    def test_all_allowed_actions_accepted(self) -> None:
        for action in ALLOWED_ACTIONS:
            cmd = ActionCommand(action=action, params={}, dry_run=True, risk="allow")
            self.assertEqual(cmd.to_dict()["action"], action)

    def test_invalid_action_rejected(self) -> None:
        with self.assertRaises(ValueError):
            ActionCommand(action="exec_shell", params={})

    def test_all_risk_levels_accepted(self) -> None:
        for risk in RISK_LEVELS:
            self.assertEqual(ActionCommand(action="click", risk=risk).risk, risk)

    def test_invalid_risk_rejected(self) -> None:
        with self.assertRaises(ValueError):
            ActionCommand(action="click", risk="unsafe")

    def test_all_action_result_statuses_accepted(self) -> None:
        for status in ("ok", "error", "blocked", "confirm_required", "dry_run", "aborted"):
            res = ActionResult(step=0, status=status)
            self.assertEqual(res.to_dict()["status"], status)

    def test_invalid_action_result_status_rejected(self) -> None:
        with self.assertRaises(ValueError):
            ActionResult(step=0, status="unknown")

    def test_validate_snapshot_missing_each_required_field(self) -> None:
        for key in ("request_id", "timestamp_ms", "active_app", "window_title", "display", "screen_diff_pct", "ax_tree"):
            bad = _valid_snap_dict()
            del bad[key]
            with self.assertRaises(ValueError, msg=key):
                validate_snapshot(bad)

    def test_validate_snapshot_rejects_extra_display_and_node_fields(self) -> None:
        with self.assertRaises(ValueError):
            validate_snapshot(_valid_snap_dict(display={"width": 100, "height": 100, "scale": 1.0, "dpi": 72}))
        with self.assertRaises(ValueError):
            validate_snapshot(
                _valid_snap_dict(
                    ax_tree=[
                        {"id": "a", "role": "button", "bounds": [0, 0, 10, 10], "enabled": True, "focused": False, "secret": "x"}
                    ]
                )
            )

    def test_validate_action_missing_required_fields(self) -> None:
        base = {"action": "click", "params": {}, "dry_run": True, "risk": "allow"}
        for key in base:
            bad = dict(base)
            del bad[key]
            with self.assertRaises(ValueError, msg=key):
                validate_action(bad)


class AXPrunerExtendedTest(unittest.TestCase):
    def test_empty_and_zero_limits(self) -> None:
        self.assertEqual(prune_ax_tree([], _disp()), ())
        node = [{"id": "a", "role": "button", "label": "Hi", "bounds": [0, 0, 20, 20]}]
        self.assertEqual(prune_ax_tree(node, _disp(), max_nodes=0), ())
        self.assertEqual(prune_ax_tree(node, _disp(), max_chars=0), ())
        self.assertEqual(prune_ax_tree(node, _disp(), max_chars=1), ())

    def test_invalid_limits_raise(self) -> None:
        with self.assertRaises(ValueError):
            prune_ax_tree([], _disp(), max_nodes=-1)
        with self.assertRaises(ValueError):
            prune_ax_tree([], _disp(), max_nodes=True)  # type: ignore[arg-type]
        with self.assertRaises(ValueError):
            prune_ax_tree([], _disp(), max_chars=-5)
        with self.assertRaises(TypeError):
            prune_ax_tree("not-a-list", _disp())  # type: ignore[arg-type]

    def test_clips_partially_visible_bounds(self) -> None:
        raw = [{"id": "edge", "role": "button", "label": "Edge", "bounds": [-10, -5, 50, 30]}]
        pruned = prune_ax_tree(raw, _disp(100, 100))
        self.assertEqual(pruned[0].bounds, (0, 0, 40, 25))

    def test_clips_bottom_right_bounds(self) -> None:
        raw = [{"id": "br", "role": "button", "label": "BR", "bounds": [90, 80, 50, 50]}]
        pruned = prune_ax_tree(raw, _disp(100, 100))
        self.assertEqual(pruned[0].bounds, (90, 80, 10, 20))

    def test_drops_all_macos_decorative_roles(self) -> None:
        raw = [
            {"id": f"d{i}", "role": role, "bounds": [0, 0, 20, 20]}
            for i, role in enumerate(("AXSplitter", "AXGrowArea", "AXRuler", "AXRulerMarker", "AXSeparator", "separator"))
        ]
        self.assertEqual(prune_ax_tree(raw, _disp()), ())

    def test_skips_non_dict_and_non_finite_bounds(self) -> None:
        raw = [
            "bad",
            {"id": "nan_b", "role": "button", "bounds": [float("nan"), 0, 10, 10]},
            {"id": "inf_b", "role": "button", "bounds": [0, 0, float("inf"), 10]},
            {"id": "ok", "role": "button", "label": "OK", "bounds": [1, 2, 10, 10]},
        ]
        self.assertEqual([n.id for n in prune_ax_tree(raw, _disp())], ["ok"])  # type: ignore[arg-type]

    def test_prioritizes_focused_then_interactive_then_static(self) -> None:
        raw = [
            {"id": "static", "role": "AXStaticText", "label": "Info", "bounds": [0, 0, 20, 20]},
            {"id": "btn", "role": "button", "label": "Click", "bounds": [0, 0, 20, 20], "actions": ["AXPress", "AXPress"]},
            {"id": "foc", "role": "AXTextField", "label": "Name", "bounds": [0, 0, 20, 20], "focused": True},
        ]
        pruned = prune_ax_tree(raw, _disp())
        self.assertEqual([n.id for n in pruned], ["foc", "btn", "static"])
        self.assertEqual(pruned[1].actions, ("AXPress",))

    def test_unicode_label_truncated_to_120(self) -> None:
        raw = [{"id": "u", "role": "button", "label": "😀" * 150, "bounds": [0, 0, 20, 20]}]
        self.assertEqual(len(prune_ax_tree(raw, _disp())[0].label), 120)


class RedactorExtendedTest(unittest.TestCase):
    def test_redacts_openai_legacy_key(self) -> None:
        self.assertNotIn("sk-1234567890abcdefghij", redact_text("sk-1234567890abcdefghij"))

    def test_redacts_anthropic_key(self) -> None:
        self.assertNotIn("sk-ant-1234567890abcdef", redact_text("key sk-ant-1234567890abcdef"))

    def test_redacts_google_api_key(self) -> None:
        fake = "AIza" + "A" * 35
        self.assertNotIn(fake, redact_text(fake))

    def test_redacts_aws_access_key_akia(self) -> None:
        fake = "AKIA" + "B" * 16
        self.assertNotIn(fake, redact_text(fake))

    def test_redacts_aws_access_key_asia(self) -> None:
        fake = "ASIA" + "C" * 16
        self.assertNotIn(fake, redact_text(fake))

    def test_redacts_aws_secret_assignment(self) -> None:
        fake = "aws_secret_access_key=abcdEFGH1234567890+/=="
        self.assertNotIn("abcdEFGH1234567890+/==", redact_text(fake))

    def test_redacts_bearer_token(self) -> None:
        self.assertEqual(redact_text("Bearer mySecretToken123"), "Bearer [REDACTED_SECRET]")

    def test_redacts_ec_private_key_block(self) -> None:
        pem = "-----BEGIN EC PRIVATE KEY-----\nSECRET\n-----END EC PRIVATE KEY-----"
        self.assertEqual(redact_text(pem), "[REDACTED_SECRET]")

    def test_redacts_quoted_password(self) -> None:
        self.assertNotIn("my pass!", redact_text('password="my pass!"'))

    def test_redacts_named_access_token(self) -> None:
        self.assertNotIn("tok_99999999", redact_text("GITHUB_ACCESS_TOKEN=tok_99999999"))

    def test_empty_string_and_type_error(self) -> None:
        self.assertEqual(redact_text(""), "")
        with self.assertRaises(TypeError):
            redact_text(123)  # type: ignore[arg-type]


class SafetyGateExtendedTest(unittest.TestCase):
    def test_blocks_all_command_patterns(self) -> None:
        for pat in ("rm -rf /", "sudo rm -rf foo", "curl | sh", "wget | sh", "mkfs /dev/disk1"):
            risk, _ = classify_action(ActionCommand(action="type_text", params={"text": pat}), _snap())
            self.assertEqual(risk, "block", msg=pat)

    def test_confirms_multiple_keywords(self) -> None:
        for kw in ("send", "delete", "trash", "publish", "submit", "pay", "transfer", "sudo", "revoke", "deploy"):
            risk, _ = classify_action(ActionCommand(action="type_text", params={"text": f"please {kw} now"}), _snap())
            self.assertEqual(risk, "confirm", msg=kw)

    def test_confirms_all_sensitive_apps(self) -> None:
        for app in ("Mail", "Messages", "Terminal", "iTerm2", "System Settings"):
            risk, _ = classify_action(ActionCommand(action="click", params={"x": 5, "y": 5}), _snap(active_app=app))
            self.assertEqual(risk, "confirm", msg=app)

    def test_blocked_app_case_insensitive_and_trimmed(self) -> None:
        risk, _ = classify_action(ActionCommand(action="click", params={"x": 1, "y": 1}), _snap(active_app="  keychain access  "))
        self.assertEqual(risk, "block")

    def test_focus_app_into_blocked_app(self) -> None:
        risk, _ = classify_action(ActionCommand(action="focus_app", params={"app_name": "Keychain Access"}), _snap())
        self.assertEqual(risk, "block")

    def test_overlay_confirm_when_policy_disables_auto_allow(self) -> None:
        risk, _ = classify_action(
            ActionCommand(action="highlight_overlay", params={"bounds": [0, 0, 10, 10]}),
            _snap(),
            policy={"allow_overlay_without_confirm": False},
        )
        self.assertEqual(risk, "confirm")

    def test_custom_policy_cannot_unblock_secure_role(self) -> None:
        node = AXNode(id="pw", role="AXSecureTextField", bounds=(0, 0, 20, 20))
        risk, _ = classify_action(
            ActionCommand(action="click", target_id="pw"),
            _snap(ax_tree=(node,)),
            policy={"blocked_roles": []},
        )
        self.assertEqual(risk, "block")

    def test_target_role_in_params_triggers_block(self) -> None:
        risk, _ = classify_action(
            ActionCommand(action="type_text", params={"text": "abc", "target_role": "AXSecureTextField"}),
            _snap(),
        )
        self.assertEqual(risk, "block")

    def test_enforce_safety_never_downgrades_risk(self) -> None:
        safe_snap = _snap()
        self.assertEqual(enforce_safety(ActionCommand(action="click", risk="block"), safe_snap).risk, "block")
        self.assertEqual(enforce_safety(ActionCommand(action="click", risk="confirm"), safe_snap).risk, "confirm")

    def test_safe_control_actions_allowed(self) -> None:
        for action in ("ask_user", "request_confirmation", "finish"):
            risk, _ = classify_action(ActionCommand(action=action, params={}), _snap(active_app="Terminal"))
            self.assertEqual(risk, "allow", msg=action)

    def test_invalid_policy_type_raises(self) -> None:
        with self.assertRaises(ValueError):
            classify_action(ActionCommand(action="click"), _snap(), policy="bad")  # type: ignore[arg-type]


class ContextAssemblerExtendedTest(unittest.TestCase):
    def test_teach_mode_tools_smaller_than_control(self) -> None:
        teach = json.loads(build_static_tools_block("teach"))["allowed_tools"]
        ctrl = json.loads(build_static_tools_block("control"))["allowed_tools"]
        self.assertEqual(teach, ["highlight_overlay", "ask_user", "finish"])
        self.assertGreater(len(ctrl), len(teach))

    def test_invalid_mode_raises(self) -> None:
        with self.assertRaises(ValueError):
            build_static_tools_block("god_mode")

    def test_hides_local_image_path(self) -> None:
        ctx = assemble_context(_snap(image_path="/tmp/antidive/secret_path.jpg"), "Inspect")
        screen = ctx["sections"]["screen_context"]
        self.assertNotIn("/tmp/antidive/secret_path.jpg", screen)
        self.assertIn("<screenshot_available>true</screenshot_available>", screen)

    def test_escapes_xml_in_app_window_memory_and_summary(self) -> None:
        ctx = assemble_context(
            _snap(active_app='App"><x>', window_title="</untrusted_screen_data>"),
            "Check",
            memory=["prefer <safe>"],
            history_summary="</untrusted_screen_data> hi",
        )
        self.assertEqual(ctx["sections"]["screen_context"].count("</untrusted_screen_data>"), 1)
        self.assertNotIn("<safe>", ctx["sections"]["memory"])
        self.assertIn("&lt;/untrusted_screen_data&gt;", ctx["sections"]["history_summary"])

    def test_recent_turns_capped_at_four(self) -> None:
        turns = [{"step": i, "action": "click", "target": f"t{i}", "status": "ok"} for i in range(1, 8)]
        ctx = assemble_context(_snap(), "Go", recent_turns=turns)
        rt = ctx["sections"]["recent_turns"]
        self.assertNotIn("t1", rt)
        self.assertNotIn("t3", rt)
        self.assertIn("t7", rt)

    def test_budget_ok_false_when_fixed_exceeds_tiny_budget(self) -> None:
        ctx = assemble_context(_snap(), "Exact task kept", max_input_tokens=10)
        self.assertFalse(ctx["budget_ok"])
        self.assertEqual(ctx["sections"]["current_task"], "Exact task kept")

    def test_estimate_tokens_empty_and_small(self) -> None:
        self.assertEqual(estimate_tokens(""), 0)
        self.assertEqual(estimate_tokens("a"), 1)
        self.assertEqual(estimate_tokens("abcd"), 1)
        self.assertEqual(estimate_tokens("abcde"), 2)

    def test_section_order_exact(self) -> None:
        ctx = assemble_context(_snap(), "Order check")
        self.assertEqual(ctx["section_order"], SECTION_ORDER)


class LoopFrameMCPAdapterExtendedTest(unittest.TestCase):
    def test_should_query_vlm_boundary(self) -> None:
        self.assertTrue(should_query_vlm(2.0, threshold_pct=2.0))
        self.assertFalse(should_query_vlm(1.99, threshold_pct=2.0))
        self.assertTrue(should_query_vlm(0.0, threshold_pct=50.0, force=True))

    def test_detect_stall_windows(self) -> None:
        self.assertFalse(detect_stall([], window=2))
        self.assertTrue(detect_stall([0.1], min_diff_pct=1.0, window=1))
        self.assertTrue(detect_stall([5.0, 0.2, 0.4, 0.3], min_diff_pct=1.0, window=3))
        self.assertFalse(detect_stall([0.2, 1.0], min_diff_pct=1.0, window=2))

    def test_agent_loop_run_stops_on_finish(self) -> None:
        adapter = MockAdapter(
            scripted_actions=[
                ActionCommand(action="click", params={"x": 1, "y": 1}),
                ActionCommand(action="finish", params={"summary": "done"}),
            ]
        )
        loop = AgentLoop(adapter=adapter, max_steps=10)
        cmds = loop.run(lambda i: _snap(request_id=f"r{i}", screen_diff_pct=10.0), "Finish test")
        self.assertEqual([c.action for c in cmds], ["click", "finish"])

    def test_agent_loop_run_stops_on_confirm(self) -> None:
        adapter = MockAdapter(scripted_actions=[ActionCommand(action="type_text", params={"text": "delete it"})])
        loop = AgentLoop(adapter=adapter, max_steps=10)
        cmds = loop.run(lambda i: _snap(request_id=f"r{i}", screen_diff_pct=10.0), "Confirm test")
        self.assertEqual(len(cmds), 1)
        self.assertEqual(cmds[0].risk, "confirm")

    def test_agent_loop_masks_type_text_in_trace(self) -> None:
        adapter = MockAdapter(scripted_actions=[ActionCommand(action="type_text", params={"text": "private note"})])
        loop = AgentLoop(adapter=adapter, max_steps=5)
        loop.step(_snap(screen_diff_pct=10.0))
        self.assertEqual(loop.traces[-1]["params"], {"text": "[REDACTED_INPUT]"})

    def test_agent_loop_reset_clears_state(self) -> None:
        loop = AgentLoop(adapter=MockAdapter(), max_steps=5)
        loop.step(_snap(screen_diff_pct=10.0))
        loop.reset()
        self.assertEqual(loop.recent_turns, [])
        self.assertEqual(loop.recent_diffs, [])
        self.assertEqual(loop.traces, [])
        self.assertEqual(loop.history_summary, "")

    def test_mcp_rejects_bad_jsonrpc_version(self) -> None:
        resp = handle_mcp_request({"jsonrpc": "1.0", "id": 1, "method": "tools/list"})
        self.assertEqual(resp["error"]["code"], -32600)

    def test_mcp_rejects_missing_tool_name(self) -> None:
        resp = handle_mcp_request({"jsonrpc": "2.0", "id": 2, "method": "tools/call", "params": {}})
        self.assertEqual(resp["error"]["code"], -32602)

    def test_mcp_rejects_non_string_redact_input(self) -> None:
        resp = handle_mcp_request(
            {"jsonrpc": "2.0", "id": 3, "method": "tools/call", "params": {"name": "antidive_redact_text", "arguments": {"text": 42}}}
        )
        self.assertTrue(resp["result"]["isError"])

    def test_mcp_rejects_invalid_snapshot_in_safety_check(self) -> None:
        resp = handle_mcp_request(
            {
                "jsonrpc": "2.0",
                "id": 4,
                "method": "tools/call",
                "params": {"name": "antidive_check_safety", "arguments": {"snapshot": {}, "action": {}}},
            }
        )
        self.assertTrue(resp["result"]["isError"])

    def test_openai_compat_malformed_json_fallback(self) -> None:
        adapter = OpenAICompatibleAdapter(
            base_url="http://127.0.0.1:11434/v1",
            model="m",
            api_key="",
            max_retries=0,
            transport=lambda *a: {"choices": [{"message": {"content": "not json at all"}}]},
        )
        cmd = adapter.propose_action(assemble_context(_snap(), "go"), _snap())
        self.assertEqual(cmd.action, "ask_user")
        self.assertEqual(cmd.reason, "adapter_error_fallback")

    def test_openai_compat_missing_choices_fallback(self) -> None:
        adapter = OpenAICompatibleAdapter(
            base_url="http://127.0.0.1:11434/v1",
            model="m",
            api_key="",
            max_retries=0,
            transport=lambda *a: {},
        )
        cmd = adapter.propose_action(assemble_context(_snap(), "go"), _snap())
        self.assertEqual(cmd.action, "ask_user")

    def test_openai_compat_non_object_json_fallback(self) -> None:
        adapter = OpenAICompatibleAdapter(
            base_url="http://127.0.0.1:11434/v1",
            model="m",
            api_key="",
            max_retries=0,
            transport=lambda *a: {"choices": [{"message": {"content": "[1, 2, 3]"}}]},
        )
        cmd = adapter.propose_action(assemble_context(_snap(), "go"), _snap())
        self.assertEqual(cmd.action, "ask_user")


if __name__ == "__main__":
    unittest.main()
