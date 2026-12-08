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


def create_chat(client):
    state = client.post("/threads", {"title": "Local chat fixture", "role": "task"})
    return find(state["threads"], title="Local chat fixture")["id"]


def task_with_status(client, identifier, status, timeout=120):
    def ready():
        item = find(client.state()["tasks"], id=identifier)
        require(item is not None and item["status"] not in {"failed", "waiting"},
                "MLX inference failed before reaching the expected status")
        return item if item["status"] == status else None
    return wait_for(ready, "The inference task did not reach " + status, timeout=timeout)


def wait_for_reply_preview(client, thread, task):
    def ready():
        # The App Server can hold an empty poll open for 12 seconds while MLX loads.
        preview = client.request("GET", "/reply-preview", timeout=20).get("preview")
        if preview and preview["id"] == task and preview["threadID"] == thread and preview["text"]:
            return preview
        item = find(client.state()["tasks"], id=task)
        require(item is not None and item["status"] in {"queued", "running"},
                f"MLX inference ended before it streamed a reply: {item['status'] if item else 'missing task'}")
        return None

    return wait_for(ready, "No visible MLX reply streamed within 120 seconds", timeout=120)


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
        require(not owner.state()["threads"], "A new workspace already contains a conversation")
        thread = create_chat(owner)
        owner.post("/settings", {"defaultModelID": text["id"]})
        server.stop()

        # Restart only the fixture with external networking denied. The HTTP
        # clients still reach the server's loopback port.
        server.command_prefix = OFFLINE
        server.start()
        require(installation(owner, TEXT)["status"] == "downloaded", "The text model was lost on restart")
        task = send(owner, thread, text["id"], "Write a numbered list of 80 different fruit names with one sentence each.")
        wait_for_reply_preview(owner, thread, task)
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


def exercise_context(binary, root, verified_cache, variant):
    target = root / "weights"
    clone_verified_model(verified_cache, target, variant)
    server = IsolatedServer(binary, root)
    server.environment["AIDES_MODEL_CACHE_DIR"] = str(target)
    server.command_prefix = OFFLINE
    code = server.invite()
    try:
        login = server.start().post("/pair", {"code": code, "name": "Studio context fixture"})
        client = Client(server.port, login["token"])
        model = find(client.state()["models"], kind="mlx", model=variant)
        require(model and model["downloadAvailable"], "The verified snapshot did not become selectable")
        model_id = model["id"]
        client.post("/settings", {"defaultModelID": model_id})
        maximum = installation(client, variant)["variant"]["contextLength"]
        require(model.get("contextLength") is None, "A new model does not follow its catalog default")
        client.post("/local-models/profile", {"id": model_id, "contextLength": maximum}, status=200)
        client.post("/local-models/profile", {"id": model_id, "contextLength": maximum + 1}, status=400)
        server.stop()
        server.start()
        cfg = find(client.state()["models"], id=model_id)
        require(cfg["contextLength"] == maximum and not installation(client, variant)["loaded"],
                "The explicit setting did not persist or the model loaded at startup")
        result = client.post("/local-models/profile", {"id": model_id, "useDefaultContext": True})
        require(find(result["models"], id=model_id).get("contextLength") is None, "Reset did not restore the default")
        thread = create_chat(client)
        if variant == "qwen4-35b-a3b-8bit":
            before = client.state()["metrics"]["inputTokens"]
            passage = "The field's access word is orchid.\n" + " 1,2,3,4,5,6,7,8,9,0." * 2_700
            task = send(client, thread, model_id, passage + "\nWhat is the field's access word? Answer in one word.")
            result = task_with_status(client, task, "completed", timeout=240).get("result") or ""
            tokens = client.state()["metrics"]["inputTokens"] - before
            require(50_000 <= tokens < 65_536 and "orchid" in result.casefold(),
                    f"Qwen4 did not answer correctly from a long prompt ({tokens:,} input tokens)")
            print(f"PASS Qwen4 processed {tokens:,} input tokens offline with the default window")
        print("PASS custom context survives restart, reset restores default, and models load on demand")
    finally:
        server.stop()


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("binary", type=Path)
    parser.add_argument("--catalog-only", action="store_true")
    parser.add_argument("--context-cache", type=Path, help="An isolated, verified App Server cache for the context run")
    parser.add_argument("--context-variant", help="The installed catalog variant to use for the context run")
    parser.add_argument("--vision-cache", type=Path, help="Reuse an isolated, verified vision snapshot")
    options = parser.parse_args()
    if bool(options.context_cache) != bool(options.context_variant):
        parser.error("--context-cache and --context-variant must be used together")
    if not options.catalog_only:
        subprocess.run([str(options.binary.resolve()), "mlx-smoke"], check=True)
    with tempfile.TemporaryDirectory(prefix="aides-mlx-smoke-") as temporary:
        root = Path(temporary).resolve()
        if options.context_cache:
            exercise_context(options.binary.resolve(), root, options.context_cache.resolve(), options.context_variant)
        else:
            exercise(options.binary.resolve(), root, options.catalog_only,
                     options.vision_cache.resolve() if options.vision_cache else None)
