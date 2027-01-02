#!/usr/bin/env python3
"""Run an actual Sparkle update between disposable local application bundles."""
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from tempfile import TemporaryDirectory
import atexit, os, plistlib, re, shutil, subprocess, sys, threading, time, uuid

os.chdir(Path(__file__).resolve().parents[2])
os.umask(0o077)
os.environ.pop("SIGNING_IDENTITY", None)
frameworks = ".build/artifacts/sparkle/Sparkle/Sparkle.xcframework/macos-arm64_x86_64"

def run(*args):
    subprocess.run(list(map(str, args)), check=True)

def clear_test_state(identifier):
    if not re.fullmatch(r"app\.heady\.UpdateTest\.[0-9a-f]{32}", identifier):
        raise ValueError("Expected disposable app identifier")
    subprocess.run(["defaults", "delete", identifier], stderr=subprocess.DEVNULL)
    prefs = Path.home() / "Library/Preferences" / (identifier + ".plist")
    if prefs.is_file() and not prefs.is_symlink():
        prefs.unlink()
    for folder, suffix in [("Caches", ""), ("HTTPStorages", ""), ("Saved Application State", ".savedState")]:
        path = Path.home() / "Library" / folder / (identifier + suffix)
        if path.is_dir() and not path.is_symlink():
            shutil.rmtree(path)

with TemporaryDirectory(dir=Path(".build").resolve(), prefix="sparkle-test-") as scratch:
    root = Path(scratch)
    public = root / "feed"
    public.mkdir()
    app_id = "app.heady.UpdateTest." + uuid.uuid4().hex
    atexit.register(clear_test_state, app_id)
    log = root / "events.txt"
    log.touch()
    requests = []
    class Handler(BaseHTTPRequestHandler):
        def do_GET(self):
            path = self.path.split("?")[0]
            requests.append((path, log.read_text()))
            if path not in ["/appcast.xml", "/HeadyTest.dmg"]:
                self.send_error(404)
                return
            data = (public / path[1:]).read_bytes()
            if path == "/appcast.xml" and len(requests) == 1:
                data = data.replace(b"Heady now uses Sparkle 2", b"Heady now uses Sparkle 9")
            elif path == "/appcast.xml" and len(requests) == 2:
                data = missing.read_bytes()
            self.send_response(200)
            self.send_header("Content-Type", "application/xml" if path.endswith("xml") else "application/octet-stream")
            self.send_header("Cache-Control", "no-store")
            attempt = sum(p == "/HeadyTest.dmg" for p, _ in requests) if path.endswith("dmg") else 0
            if attempt not in (2, 3):
                self.send_header("Content-Length", str(len(data) + (1 if attempt == 1 else 0)))
            self.end_headers()
            if attempt in (1, 2):
                # Keep the response open until the client cancels the transfer.
                try:
                    if attempt == 1:
                        self.wfile.write(data[:65536])
                    else:
                        # Continue sending beyond the limit to trigger progress
                        # notifications even when URLSession batches callbacks.
                        self.wfile.write(data)
                        for _ in range(12):
                            time.sleep(.1)
                            self.wfile.write(bytes(65536))
                    self.connection.settimeout(5)
                    if self.connection.recv(1) == b"":
                        cancelled.append(attempt)
                except (BrokenPipeError, ConnectionResetError):
                    cancelled.append(attempt)
            elif attempt == 3:
                # Simulate a size violation on the final progress callback.
                self.wfile.write(data + bytes(131072))
            else:
                self.wfile.write(data)

    cancelled = []
    server = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
    prefix = "http://127.0.0.1:%d/" % server.server_port
    key = root / "temporary.key"
    public_key = subprocess.check_output(["swift", "scripts/tests/temporary-key.swift", str(key)], text=True).strip()
    run("swiftc", "-parse-as-library", "-module-name", "HeadyKit", "-emit-module",
        "-emit-module-path", root / "HeadyKit.swiftmodule", "-emit-object", "Sources/HeadyKit/UpdatePolicy.swift",
        "-o", root / "HeadyKit.o")
    run("swiftc", "-parse-as-library", "-D", "HEADY_SPARKLE_TEST", "-F", frameworks,
        "-framework", "Sparkle", "-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks",
        "-I", root, root / "HeadyKit.o", "Sources/Heady/UpdateController.swift",
        "scripts/tests/SparkleHost.swift", "-o", root / "Host")
    for build, folder in [(7,root), (8,root / "image")]:
        app = folder / "HeadyTest.app"
        contents = app / "Contents"
        binary = contents / "MacOS/Host"
        binary.parent.mkdir(parents=True)
        run("install", "-m", "755", root / "Host", binary)
        (contents / "Resources").mkdir()
        shutil.copyfile("dist/Heady.app/Contents/Resources/Heady.icns", contents / "Resources/Heady.icns")
        info = plistlib.loads(Path("Resources/Info.plist").read_bytes())
        # Exercise same-version rebuilds as well as normal version changes.
        version = info["CFBundleShortVersionString"] if "--rebuild" in sys.argv else "0.0.%d" % (build-5)
        info.update(CFBundleExecutable="Host", CFBundleIdentifier=app_id,
                    CFBundleDisplayName="Heady Test", CFBundleName="HeadyTest",
                    CFBundleVersion=str(build), CFBundleShortVersionString=version,
                    SUFeedURL=prefix + "appcast.xml", SUPublicEDKey=public_key,
                    NSAppTransportSecurity={"NSAllowsLocalNetworking":True})
        (contents / "Info.plist").write_bytes(plistlib.dumps(info))
        run("scripts/embed-sparkle.sh", app)

    image = public / "HeadyTest.dmg"
    (root / "image/Applications").symlink_to("/Applications")
    run("hdiutil", "create", "-quiet","-format", "UDZO", "-volname", "HeadyTest",
        "-srcfolder", root / "image", image)
    notes = root / "notes.txt"
    notes.write_bytes(Path("docs/v0.0.2-build.7.txt").read_bytes())
    run("scripts/generate-appcast.sh", image, notes, public / "appcast.xml", prefix, key)
    # Check the signed product with the same public-only verification used for releases.
    run("swiftc", "scripts/verify-appcast.swift", "-o", root / "verify")
    feed = public / "appcast.xml"
    check = [root / "verify", contents / "Info.plist", feed, image, notes, prefix]
    run(*check)
    for target in [feed, image, notes]:
        original = target.read_bytes()
        target.write_bytes(original + b"modified")
        rejected = subprocess.run(check, capture_output=True)
        assert rejected.returncode == 1 and b"Sparkle check failed." in rejected.stderr
        target.write_bytes(original)
    print("Rejected altered feed, disk image and release notes", flush=True)
    missing = root / "missing.xml"
    missing.write_bytes(re.sub(rb"<description .*?</description>", b"",
                               feed.read_bytes().split(b"<!-- sparkle-signatures:")[0], flags=re.DOTALL))
    run(".build/artifacts/sparkle/Sparkle/bin/sign_update", "--ed-key-file", key, missing)
    key.unlink()
    threading.Thread(target=server.serve_forever, daemon=True).start()
    run("open", "-g", "-n", root / "HeadyTest.app", "--args", "-AppleLanguages", "(en)")
    deadline = time.monotonic()+80
    previous = ""
    while time.monotonic() < deadline:
        events = log.read_text()
        if previous != events:
            print(events[len(previous):], end="", flush=True)
            previous = events
        if "Reopened updated app" in events or "Unexpected Sparkle error" in events:
            break
        time.sleep(.25)
    server.shutdown()
    assert "Reopened updated app" in events, "Sparkle relaunch not observed"
    assert events.count("Notes visible") == 5 and "Dismissed" in events
    assert "Rejected tampered feed" in events and "Rejected missing notes" in events
    assert "Rejected oversized header" in events and "Rejected excess bytes" in events
    assert sorted(cancelled) == [1, 2], "Both oversized transfers must be cancelled"
    assert "Rejected oversized final chunk" in events
    assert events.count("Manual check") == 7
    assert [p for p,_ in requests] == ["/appcast.xml"] * 3 + ["/appcast.xml", "/HeadyTest.dmg"] * 4
    checks = downloads = 0
    for path, snapshot in requests:
        checks += path == "/appcast.xml"
        downloads += path == "/HeadyTest.dmg"
        assert snapshot.count("Manual check") == checks
        assert snapshot.count("User approved download") == downloads
    assert "User approved restart" in events
    assert plistlib.loads((root/"HeadyTest.app/Contents/Info.plist").read_bytes())["CFBundleVersion"] == "8"
    if "--preview" in sys.argv:
        shutil.copyfile(root / "notes.png", "dist/UpdatePreview.png")
    print("PASS: manual checks, signed notes, dismissal, size limits, opt-in download, update and real relaunch")
