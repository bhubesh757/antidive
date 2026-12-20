from __future__ import annotations

import json
import threading
import unittest
import urllib.request

from antidive_brain.ipc_server import create_server


class HealthAdapterTest(unittest.TestCase):
    def _health(self, **kwargs) -> dict:
        server = create_server(host="127.0.0.1", port=0, **kwargs)
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        try:
            port = server.server_address[1]
            with urllib.request.urlopen(f"http://127.0.0.1:{port}/health", timeout=3) as resp:
                return json.loads(resp.read())
        finally:
            server.shutdown()
            server.server_close()

    def test_health_reports_adapter(self) -> None:
        self.assertEqual(self._health(adapter_name="openai_compat")["adapter"], "openai_compat")

    def test_health_default_adapter_is_stub(self) -> None:
        body = self._health()
        self.assertEqual(body["adapter"], "stub")
        self.assertEqual(body["status"], "ok")


if __name__ == "__main__":
    unittest.main()
