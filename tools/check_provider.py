"""Offline check: real Codex over stdio, temporary profile, no model calls."""
import json
import os
from pathlib import Path
import subprocess
import tempfile
import unittest

from deploy.provider import command


class ProviderTest(unittest.TestCase):
    def test_invalid_settings(self):
        for url in ("https://example.org/v1", "http://example.org/v1",
                    "https://user:pass@example.org/v1", "", "file:///tmp"):
            with self.subTest(url=url), self.assertRaises(ValueError):
                command({"LOCMAN_PROVIDER_URL": url, "LOCMAN_MODEL": "test"})

    def test_mobile_service(self):
        for url in ("http://127.0.0.1:8082/v1", "https://example.org/v1"):
            with self.subTest(url=url), tempfile.TemporaryDirectory(dir=Path.cwd()) as home:
                env = dict(HOME=home, CODEX_HOME=home, PATH=os.environ["PATH"],
                           LOCMAN_MODEL="test-model", LOCMAN_PROVIDER_URL=url)
                if url.startswith("https:"):
                    env["LOCMAN_PROVIDER_KEY"] = "dummy-not-a-key"
                else:
                    self.assertNotIn("model_providers.fcc.", str(command(env)))
                    env["LOCMAN_FCC_ALIAS"] = "1"
                args = command(env)
                self.assertNotIn("dummy-not-a-key", str(args))
                self.assertIn("ws://127.0.0.1:4577", args)
                self.assertIn("capability-token", args)
                if not Path(args[0]).is_file():
                    self.skipTest("Codex executable unavailable")
                # Use the same provider flags, without opening the production port.
                with subprocess.Popen(args[:args.index("--listen")], env=env,
                                      cwd=home, stdin=subprocess.PIPE,
                                      stdout=subprocess.PIPE, text=True) as proc:
                    try:
                        def rpc(idx, method, params):
                            msg = dict(id=idx, method=method, params=params)
                            print(json.dumps(msg), file=proc.stdin, flush=True)
                            for line in proc.stdout:
                                response = json.loads(line)
                                if response.get("id") == idx:
                                    self.assertNotIn("error", response)
                                    return response["result"]
                            self.fail(f"No response to {method}")

                        rpc(1, "initialize", {"clientInfo": {
                            "name": "ai-locman-mobile", "version": "2.0.0"},
                            "capabilities": {"experimentalApi": True}})
                        print(json.dumps({"method": "initialized"}),
                              file=proc.stdin, flush=True)
                        account = rpc(2, "account/read", {"refreshToken": False})
                        self.assertIs(account["requiresOpenaiAuth"], False)
                        config = rpc(3, "config/read", {})["config"]
                        self.assertEqual(config["model_provider"], "locman")
                        self.assertEqual(config["model"], "test-model")
                        result = rpc(4, "thread/list", {"limit": 30})
                        self.assertIsInstance(result["data"], list)
                        thread = rpc(5, "thread/start", {"cwd": home,
                                     "personality": "none", "ephemeral": True})
                        self.assertTrue(thread["thread"]["id"])
                        self.assertEqual(thread["modelProvider"], "locman")
                        providers = rpc(6, "modelProvider/list", {})
                        self.assertEqual(providers["defaultProviderId"], "locman")
                        ids = {row["id"] for row in providers["data"]}
                        self.assertEqual("fcc" in ids, "LOCMAN_FCC_ALIAS" in env)
                        if "fcc" in ids:
                            fcc = rpc(7, "thread/start", {"cwd": home,
                                "modelProvider": "fcc", "ephemeral": True})
                            self.assertEqual(fcc["modelProvider"], "fcc")
                    finally:
                        try:
                            proc.communicate(timeout=3)
                        except subprocess.TimeoutExpired:
                            proc.kill()
                            proc.communicate()
