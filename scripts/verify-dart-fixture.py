#!/usr/bin/env python3
"""Offline synthetic Dart acceptance. Never opens or modifies a user project."""
import argparse
import hashlib
import os
from pathlib import Path
import subprocess
import tempfile


def verify(runtime: Path) -> None:
    runtime = runtime.expanduser().resolve(strict=True)
    if not runtime.is_file() or not os.access(runtime, os.X_OK):
        raise ValueError("Choose a trusted installed Dart executable")
    with tempfile.TemporaryDirectory(prefix="ConfutionDartAcceptance-") as raw:
        root = Path(raw)
        root.chmod(0o700)
        env = {
            "PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "HOME": raw, "TMPDIR": raw,
            "CI": "true", "DART_SUPPRESS_ANALYTICS": "true",
            "FLUTTER_SUPPRESS_ANALYTICS": "true",
        }
        (root / "pubspec.yaml").write_text("name: confution_fixture\nenvironment:\n  sdk: '>=3.0.0 <4.0.0'\n")
        (root / "analysis_options.yaml").write_text("analyzer:\n  plugins: []\n")
        source = root / "main.dart"
        original = b"int sum(int a, int b) => a + b;\nvoid main() { print(sum(19, 23)); }\n"
        candidate = b"int sum(int a, int b) { return a + b; }\nvoid main() { print(sum(19, 23)); }\n"
        digest = hashlib.sha256(original).hexdigest()

        def run(*args: str, expected: int = 0) -> bytes:
            # Direct executable, never a shell or flutter/pub wrapper command.
            with tempfile.TemporaryFile() as output:
                process = subprocess.Popen([str(runtime), *args], cwd=root, env=env,
                                           stdin=subprocess.DEVNULL, stdout=output,
                                           stderr=subprocess.STDOUT)
                try:
                    code = process.wait(timeout=30)
                except BaseException:
                    process.kill()
                    process.wait()
                    raise
                output.seek(0)
                data = output.read(65_537)
                if len(data) > 65_536:
                    raise RuntimeError("Fixture tool output exceeded limit")
                if code != expected:
                    raise RuntimeError(f"Fixture command failed ({code}, expected {expected})")
                return data

        def check(contents: bytes) -> bytes:
            source.write_bytes(contents)
            source.chmod(0o600)
            before = source.read_bytes()
            run("format", "--output=none", "--", str(source))
            if source.read_bytes() != before:
                raise RuntimeError("No-write formatter altered input")
            run("analyze", "--fatal-infos", "--", str(source))
            # Execute only these fixed synthetic bytes, never model/user code.
            return run(str(source))

        original_result = check(original)
        candidate_result = check(candidate)
        if original_result.strip() != b"42" or candidate_result != original_result:
            raise RuntimeError("Synthetic behavior differs")
        source.write_bytes(b"void main() { int value = 'wrong'; print(value); }\n")
        run("analyze", "--fatal-infos", "--", str(source), expected=3)
        source.write_bytes(original)
        if hashlib.sha256(source.read_bytes()).hexdigest() != digest:
            raise RuntimeError("Synthetic restore digest differs")
    print("PASS: fixed Dart fixture format-no-write, analyze, behavior equality, type-error refusal, exact restore hash")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--dart", type=Path, required=True, help="Explicit trusted direct Dart executable (no downloads)")
    verify(parser.parse_args().dart)
