#!/usr/bin/env python3
"""Exercise the frozen CLI bridge preflight against a local HTTP server."""

from __future__ import annotations

import functools
import http.server
import os
import pathlib
import subprocess
import tempfile
import threading
import unittest


ROOT = pathlib.Path(__file__).resolve().parents[1]
PREFLIGHT = ROOT / "scripts" / "cli-release-preflight.sh"
RELEASE = ROOT / "scripts" / "cli-release.sh"
TARGETS = (
    "x86_64-unknown-linux-musl",
    "armv7-unknown-linux-musleabihf",
    "aarch64-unknown-linux-musl",
    "x86_64-pc-windows-msvc",
    "x86_64-apple-darwin",
    "aarch64-apple-darwin",
)
ARCHIVES = (
    "mpaka-x86_64-unknown-linux-musl.tar.gz",
    "mpaka-armv7-unknown-linux-musleabihf.tar.gz",
    "mpaka-aarch64-unknown-linux-musl.tar.gz",
    "mpaka-x86_64-pc-windows-msvc.zip",
    "mpaka-x86_64-apple-darwin.tar.gz",
    "mpaka-aarch64-apple-darwin.tar.gz",
)


class ReleasePreflightTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        cls.temp = tempfile.TemporaryDirectory()
        cls.root = pathlib.Path(cls.temp.name)
        cls.input_dir = cls.root / "input"
        cls.dist_dir = cls.root / "dist"
        cls.public_dir = cls.root / "public"
        cls.release_dir = cls.public_dir / "releases" / "v0.2.0"
        cls.input_dir.mkdir()
        cls.release_dir.mkdir(parents=True)
        for target in TARGETS:
            binary = cls.input_dir / f"mpaka-{target}"
            binary.write_text(f"fixture binary for {target}\n", encoding="utf-8")
        subprocess.run(
            ["bash", str(RELEASE), "package", "--version", "v0.2.0", "--input-dir", str(cls.input_dir), "--output-dir", str(cls.dist_dir)],
            check=True,
            capture_output=True,
            text=True,
        )
        signing_key = cls.root / "signing-key.pem"
        cls.public_key = cls.root / "public.pem"
        subprocess.run(["openssl", "genrsa", "-out", str(signing_key), "2048"], check=True, capture_output=True)
        subprocess.run(["openssl", "pkey", "-in", str(signing_key), "-pubout", "-out", str(cls.public_key)], check=True, capture_output=True)
        subprocess.run(
            ["bash", str(RELEASE), "manifest", "--version", "v0.2.0", "--artifact-dir", str(cls.dist_dir), "--output-dir", str(cls.release_dir), "--signing-key", str(signing_key)],
            check=True,
            capture_output=True,
            text=True,
        )
        (cls.public_dir / "latest").write_text("v0.2.0\n", encoding="ascii")
        cls.handler = cls._make_handler()
        server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), functools.partial(cls.handler, directory=str(cls.public_dir)))
        cls.server = server
        cls.thread = threading.Thread(target=server.serve_forever, daemon=True)
        cls.thread.start()
        cls.base_url = f"http://127.0.0.1:{server.server_address[1]}"

    @classmethod
    def tearDownClass(cls) -> None:
        cls.server.shutdown()
        cls.thread.join(timeout=5)
        cls.temp.cleanup()

    @classmethod
    def _make_handler(cls):
        class ReleaseHandler(http.server.SimpleHTTPRequestHandler):
            scenario = "valid"

            def log_message(self, _format: str, *_args: object) -> None:
                return

            def do_GET(self) -> None:
                if self.path == "/latest":
                    if self.scenario == "missing-pointer":
                        self.send_error(404)
                        return
                    body = b"v0.3.0\n" if self.scenario == "wrong-pointer" else b"v0.2.0\n"
                    self.send_response(200)
                    self.send_header("Content-Length", str(len(body)))
                    self.end_headers()
                    self.wfile.write(body)
                    return
                if self.scenario == "missing-archive" and self.path.endswith(ARCHIVES[0]):
                    self.send_error(404)
                    return
                if self.scenario == "bad-signature" and self.path.endswith("manifest.json.sig"):
                    body = b"invalid signature"
                    self.send_response(200)
                    self.send_header("Content-Length", str(len(body)))
                    self.end_headers()
                    self.wfile.write(body)
                    return
                if self.scenario == "bad-archive" and self.path.endswith(ARCHIVES[0]):
                    body = b"tampered archive"
                    self.send_response(200)
                    self.send_header("Content-Length", str(len(body)))
                    self.end_headers()
                    self.wfile.write(body)
                    return
                super().do_GET()

        return ReleaseHandler

    def run_preflight(self, scenario: str) -> subprocess.CompletedProcess[str]:
        self.handler.scenario = scenario
        return subprocess.run(
            ["bash", str(PREFLIGHT), "--base-url", self.base_url, "--public-key", str(self.public_key)],
            env={**os.environ, "MPAKA_CLI_ALLOW_LOOPBACK_HTTP": "1"},
            capture_output=True,
            text=True,
            timeout=30,
        )

    def test_preflight_helper_exists(self) -> None:
        self.assertTrue(PREFLIGHT.is_file(), "preflight helper is not implemented yet")

    @unittest.skipUnless(PREFLIGHT.is_file(), "preflight helper is not implemented yet")
    def test_accepts_complete_signed_bridge(self) -> None:
        result = self.run_preflight("valid")
        self.assertEqual(result.returncode, 0, result.stderr)

    @unittest.skipUnless(PREFLIGHT.is_file(), "preflight helper is not implemented yet")
    def test_rejects_missing_compatibility_pointer(self) -> None:
        self.assertNotEqual(self.run_preflight("missing-pointer").returncode, 0)

    @unittest.skipUnless(PREFLIGHT.is_file(), "preflight helper is not implemented yet")
    def test_rejects_moved_compatibility_pointer(self) -> None:
        self.assertNotEqual(self.run_preflight("wrong-pointer").returncode, 0)

    @unittest.skipUnless(PREFLIGHT.is_file(), "preflight helper is not implemented yet")
    def test_rejects_invalid_bridge_signature(self) -> None:
        self.assertNotEqual(self.run_preflight("bad-signature").returncode, 0)

    @unittest.skipUnless(PREFLIGHT.is_file(), "preflight helper is not implemented yet")
    def test_rejects_missing_bridge_archive(self) -> None:
        self.assertNotEqual(self.run_preflight("missing-archive").returncode, 0)

    @unittest.skipUnless(PREFLIGHT.is_file(), "preflight helper is not implemented yet")
    def test_rejects_corrupt_bridge_archive(self) -> None:
        self.assertNotEqual(self.run_preflight("bad-archive").returncode, 0)

    def test_fixture_includes_every_supported_archive(self) -> None:
        self.assertEqual({path.name for path in self.release_dir.glob("mpaka-*")}, set(ARCHIVES))


if __name__ == "__main__":
    unittest.main()
