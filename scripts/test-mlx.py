#!/usr/bin/env python3
"""Verify the packaged App Server with real weights and an isolated workspace."""

import argparse
import base64
from datetime import datetime, timedelta, timezone
import json
import runpy
import shutil
import sqlite3
import struct
import subprocess
import tempfile
import time
import zlib
from pathlib import Path

fixtures = runpy.run_path(str(Path(__file__).with_name("test-server.py")))
Client = fixtures["Client"]
IsolatedServer = fixtures["IsolatedServer"]
find = fixtures["find"]
require = fixtures["require"]
wait_for = fixtures["wait_for"]

TEXT = "qwen2.5-0.5b-instruct-4bit"
VISION = "qwen2.5-vl-3b-instruct-4bit"
OFFLINE = [
    "/usr/bin/sandbox-exec", "-p",
    '(version 1) (allow default) (deny network-outbound) (allow network-outbound (remote ip "localhost:*"))',
]


def test_image(root):
    def chunk(kind, payload):
        return struct.pack(">I", len(payload)) + kind + payload + struct.pack(">I", zlib.crc32(kind + payload))

    png = root / "red.png"
    jpg = root / "red.jpg"
    rows = (b"\0" + b"\xff\0\0" * 224) * 224
    png.write_bytes(
        b"\x89PNG\r\n\x1a\n"
        + chunk(b"IHDR", struct.pack(">IIBBBBB", 224, 224, 8, 2, 0, 0, 0))
        + chunk(b"IDAT", zlib.compress(rows))
        + chunk(b"IEND", b"")
    )
    subprocess.run(
        ["/usr/bin/sips", "-s", "format", "jpeg", str(png), "--out", str(jpg)],
        check=True, stdout=subprocess.DEVNULL,
    )
    return base64.b64encode(jpg.read_bytes()).decode()


def installation(client, variant):
    return next((item for item in client.request("GET", "/local-models") if item["variant"]["id"] == variant), None)


def download(owner, peer, variant, query):
    result = peer.request("GET", "/local-models/catalog?q=" + query + "&page=1")
    require(any(v["id"] == variant for entry in result["models"] for v in entry["variants"]),
            "The search did not return the requested model")
    owner.post("/local-models/download", {"variantID": variant})

    def ready():
        row = installation(peer, variant)
        if not row:
            return None
        require(row["status"] != "failed", "The server could not verify the downloaded model")
        if row["status"] == "downloaded":
            profile = find(peer.state()["models"], kind="mlx", model=variant)
            if profile and profile["downloadAvailable"]:
                return profile
        return None

    profile = wait_for(ready, "The model was never selectable on both clients", timeout=1_800)
    print(f"PASS verified download visible to both clients: {variant}")
    return profile


def send(owner, thread, model, text, **inputs):
    state = owner.post("/threads/" + thread + "/messages", dict(text=text, modelID=model, **inputs))
    return state["tasks"][-1]["id"]


def task_with_status(client, identifier, status, timeout=120):
    def ready():
        item = find(client.state()["tasks"], id=identifier)
        require(item is not None and item["status"] not in {"failed", "waiting"},
                "MLX inference failed before reaching the expected status")
        return item if item["status"] == status else None
    return wait_for(ready, "The inference task did not reach " + status, timeout=timeout)


def exercise_upgrade(server, owner, thread, old_profile, root):
    initial = owner.state()
    due = (datetime.now(timezone.utc) + timedelta(days=2)).isoformat()
    planned = owner.post("/tasks", {"title": "Before upgrade", "modelID": old_profile, "scheduledAt": due})
    pending = planned["tasks"][-1]["id"]
    owner.post("/schedules", {
        "title": "Before upgrade", "threadID": thread, "kind": "analysis", "modelID": old_profile,
        "repeatRule": "once", "timeZone": "UTC", "firstRun": due,
    })
    owner.post("/settings", {"preference": "Keep this fixture preference"})
    server.stop()
    backup = root / "upgraded-copy"
    shutil.copytree(server.data, backup)
    with sqlite3.connect(backup / "aides.sqlite3") as db:
        payload, = db.execute("SELECT payload FROM state WHERE id = 1").fetchone()
        state = json.loads(payload)
        legacy = find(state["app"]["models"], id=old_profile)
        legacy.update(kind="ollama", endpoint="http://127.0.0.1:11434", model="legacy-fixture", name="Legacy fixture")
        for field in ("downloadAvailable", "supportsVision"):
            legacy.pop(field, None)
        state["app"]["settings"]["reviewModelID"] = old_profile
        db.execute("UPDATE state SET payload = ? WHERE id = 1", (json.dumps(state).encode(),))
    server.environment["AIDES_DATA_DIR"] = str(backup)
    server.start()
    upgraded = owner.state()
    require(len(find(upgraded["threads"], id=thread)["messages"]) ==
            len(find(initial["threads"], id=thread)["messages"]), "Upgrade changed the original conversation")
    require(find(upgraded["tasks"], id=pending)["status"] == "waiting", "Legacy work was not put on hold")
    require(find(upgraded["schedules"], title="Before upgrade")["modelID"] == old_profile, "Upgrade replaced a schedule model")
    require(upgraded["settings"]["reviewModelID"] == old_profile and
            upgraded["settings"]["preference"] == "Keep this fixture preference", "Upgrade changed saved settings")
    replacement = find(upgraded["models"], kind="mlx", model=TEXT)
    owner.post("/tasks/" + pending + "/resume", {}, status=409)
    rebound = owner.post("/tasks/" + pending + "/model", {"modelID": replacement["id"]})
    require(find(rebound["tasks"], id=pending)["status"] == "waiting", "Changing the model ran the legacy task")
    print("PASS installed App Server upgrades an isolated legacy workspace and leaves rebound tasks on hold")


def clone_verified_model(cache, weights, variant):
    source = cache / variant
    require((source / ".aides-ready").is_file(), "Wait until the App Server finishes verifying this snapshot")
    weights.mkdir(exist_ok=True)
    subprocess.run(["/bin/cp", "-cR", str(source), str(weights / variant)], check=True)


def exercise(binary, root, catalog_only, vision_cache):
    server = IsolatedServer(binary, root)
    weights = root / "weights"
    server.environment["AIDES_MODEL_CACHE_DIR"] = str(weights)
    if vision_cache:
        clone_verified_model(vision_cache, weights, VISION)
    code = server.invite()
    try:
        anonymous = server.start()
        first = anonymous.post("/pair", {"code": code, "name": "Studio fixture"})
        owner = Client(server.port, first["token"])
        second = anonymous.post("/pair", {
            "code": owner.post("/pair/invites", {})["code"], "name": "MacBook fixture",
        })
        peer = Client(server.port, second["token"])
        text = download(owner, peer, TEXT, "Qwen2.5")
        if vision_cache:
            vision = find(peer.state()["models"], kind="mlx", model=VISION)
            require(vision and vision.get("downloadAvailable"), "The preverified vision model is unavailable")
        else:
            vision = download(peer, owner, VISION, "Qwen2.5-VL")
        if catalog_only:
            server.stop()
            server.start()
            require(installation(owner, TEXT)["status"] == "downloaded", "The model was lost on restart")
            require(find(peer.state()["models"], kind="mlx", model=VISION)["downloadAvailable"],
                    "The image-capable model was lost on restart")
            print("PASS real download and model selection across paired clients and server restart")
            return
        thread = find(owner.state()["threads"], role="secretary")["id"]
        owner.post("/settings", {"defaultModelID": text["id"]})
        server.stop()

        # Restart only the fixture with external networking denied. The HTTP
        # clients still reach the server's loopback port.
        server.command_prefix = OFFLINE
        server.start()
        require(installation(owner, TEXT)["status"] == "downloaded", "The text model was lost on restart")
        task = send(owner, thread, text["id"], "Write a numbered list of 40 different fruit names with one sentence each.")
        preview = owner.request("GET", "/reply-preview").get("preview")
        require(preview and preview["threadID"] == thread and preview["text"], "No visible MLX reply streamed")
        owner.post("/tasks/" + task + "/cancel", {})
        task_with_status(owner, task, "cancelled")
        task = send(peer, thread, text["id"], "What is two plus two? Answer briefly.")
        require(task_with_status(peer, task, "completed").get("result"), "The offline text reply was empty")
        print("PASS installed App Server text reply, live streaming and cancellation with external networking denied")

        task = send(owner, thread, vision["id"], "What is the dominant color? Answer in English.",
                    computerObservation={"appID": "com.apple.TextEdit", "windowTitle": "Fixture",
                                         "elements": [], "screenshot": test_image(root)})
        result = task_with_status(owner, task, "completed").get("result") or ""
        require("red" in result.casefold(), "The offline vision model did not identify the red image")
        print("PASS real model download, verified selection on two devices, offline restart, streaming, cancellation and vision")
        exercise_upgrade(server, owner, thread, text["id"], root)
    finally:
        server.stop()


def exercise_residency(binary, root, verified_cache, variant):
    target = root / "weights"
    clone_verified_model(verified_cache, target, variant)
    server = IsolatedServer(binary, root)
    server.environment["AIDES_MODEL_CACHE_DIR"] = str(target)
    server.command_prefix = OFFLINE
    code = server.invite()
    try:
        login = server.start().post("/pair", {"code": code, "name": "Studio residency fixture"})
        client = Client(server.port, login["token"])
        model = find(client.state()["models"], kind="mlx", model=variant)
        require(model and model["downloadAvailable"], "The verified snapshot did not become selectable")
        model_id = model["id"]
        client.post("/settings", {"defaultModelID": model_id})
        client.post("/local-models/profile", {"id": model_id, "contextLength": 32_768, "keepLoaded": True})
        wait_for(lambda: installation(client, variant)["loaded"], "Secretary's model did not prewarm", timeout=180)
        server.stop()
        server.start()
        wait_for(lambda: installation(client, variant)["loaded"], "Secretary did not prewarm after restart", timeout=180)
        cfg = find(client.state()["models"], id=model_id)
        require(cfg["contextLength"] == 32_768 and cfg["keepLoaded"], "The 32K resident configuration did not persist")
        thread = find(client.state()["threads"], role="secretary")["id"]
        started = time.monotonic()
        task = send(client, thread, model_id, "What is two plus two? Answer in one short sentence.")
        require(task_with_status(client, task, "completed", timeout=240).get("result"), "The resident model reply was empty")
        print(f"PASS {variant} replied offline with 32K configured in {time.monotonic() - started:.1f}s")
        if variant == "qwen4-35b-a3b-8bit":
            before = client.state()["metrics"]["inputTokens"]
            passage = "The field's access word is orchid.\n" + " A brown fox crosses a quiet field before dawn." * 3_140
            task = send(client, thread, model_id, passage + "\nWhat is the field's access word? Answer in one word.")
            result = task_with_status(client, task, "completed", timeout=240).get("result") or ""
            tokens = client.state()["metrics"]["inputTokens"] - before
            require(30_000 <= tokens < 32_768 and "orchid" in result.casefold(),
                    f"Qwen4 did not answer correctly from a near-32K prompt ({tokens:,} input tokens)")
            print(f"PASS Qwen4 processed {tokens:,} input tokens through the offline App Server")
        time.sleep(125)
        require(installation(client, variant)["loaded"], "Secretary's resident model unloaded during idle")
        print("PASS Secretary prewarms after restart and remains loaded past the idle-unload interval")
    finally:
        server.stop()


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("binary", type=Path)
    parser.add_argument("--catalog-only", action="store_true")
    parser.add_argument("--resident-cache", type=Path, help="An isolated, verified App Server cache for the residency run")
    parser.add_argument("--resident-variant", help="The installed catalog variant to use for the residency run")
    parser.add_argument("--vision-cache", type=Path, help="Reuse an isolated, verified vision snapshot")
    options = parser.parse_args()
    if bool(options.resident_cache) != bool(options.resident_variant):
        parser.error("--resident-cache and --resident-variant must be used together")
    if not options.catalog_only:
        subprocess.run([str(options.binary.resolve()), "mlx-smoke"], check=True)
    with tempfile.TemporaryDirectory(prefix="aides-mlx-smoke-") as temporary:
        root = Path(temporary).resolve()
        if options.resident_cache:
            exercise_residency(options.binary.resolve(), root, options.resident_cache.resolve(), options.resident_variant)
        else:
            exercise(options.binary.resolve(), root, options.catalog_only,
                     options.vision_cache.resolve() if options.vision_cache else None)
