#!/usr/bin/env python3
"""Exercise AidesServer on loopback with temporary data and synthetic models."""

import argparse
import http.client
import json
from pathlib import Path
import re
import socket
import subprocess
import sys
import tempfile
import time
import uuid
from urllib.parse import parse_qs, urlsplit


class SmokeFailure(Exception):
    pass


def require(condition, description):
    if not condition:
        raise SmokeFailure(description)


def find(items, **fields):
    return next((item for item in items if all(item.get(key) == value for key, value in fields.items())), None)


def wait_for(check, description, timeout=12):
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        result = check()
        if result:
            return result
        time.sleep(0.12)
    raise SmokeFailure(description)


class Client:
    def __init__(self, port, token=None):
        self.port = port
        self.token = token

    def request(self, method, route, payload=None, status=200, *, timeout=5):
        headers = {"Accept": "application/json"}
        body = None
        if self.token:
            headers["Authorization"] = "Bearer " + self.token
        if payload is not None:
            body = json.dumps(payload).encode()
            headers["Content-Type"] = "application/json"

        connection = http.client.HTTPConnection("127.0.0.1", self.port, timeout=timeout)
        try:
            connection.request(method, "/api/v1" + route, body=body, headers=headers)
            response = connection.getresponse()
            require(response.status == status, f"{method} {route}: expected {status}, got {response.status}")
            return json.loads(response.read())
        finally:
            connection.close()

    def state(self):
        return self.request("GET", "/state")

    def post(self, route, payload, status=200):
        return self.request("POST", route, payload, status=status)


class IsolatedServer:
    def __init__(self, binary, temporary):
        self.binary = binary
        self.data = temporary / "data"
        self.log_path = temporary / "server.log"
        self.environment = {
            "PATH": "/usr/bin:/bin:/usr/sbin:/sbin",
            "AIDES_DATA_DIR": str(self.data),
            "AIDES_HOST": "127.0.0.1",
        }
        with socket.socket() as listener:
            listener.bind(("127.0.0.1", 0))
            self.port = listener.getsockname()[1]
        self.environment["AIDES_MODEL_CACHE_DIR"] = str(temporary / "weights")
        self.command_prefix = []
        self.environment["AIDES_PORT"] = str(self.port)
        self.process = None

    def invite(self):
        result = subprocess.run(
            [str(self.binary), "invite"], env=self.environment, text=True,
            stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=10,
        )
        require(result.returncode == 0,
                f"Server invite command exited with status {result.returncode}\n{result.stderr[-4096:].strip()}")
        code = result.stdout.strip()
        require(re.fullmatch(r"[a-f0-9]{64}", code), "Server CLI did not issue an invitation")
        return code

    def start(self):
        with self.log_path.open("wb") as log:
            self.process = subprocess.Popen(
                [*self.command_prefix, str(self.binary), "serve"], env=self.environment,
                stdout=log, stderr=subprocess.STDOUT,
            )
        client = Client(self.port)

        def ready():
            status = self.process.poll()
            require(status is None, f"Server exited before becoming ready (status {status})")
            try:
                return client.request("GET", "/health").get("status") == "ok"
            except (ConnectionError, TimeoutError):
                return False

        try:
            wait_for(ready, "Server did not become ready")
        except SmokeFailure as error:
            with self.log_path.open("rb") as log:
                log.seek(max(0, self.log_path.stat().st_size - 4096))
                output = log.read(4096).decode(errors="replace").strip()
            raise SmokeFailure(f"{error}\n{output}") from error
        return client

    def stop(self):
        if self.process is None:
            return
        if self.process.poll() is None:
            self.process.terminate()
            try:
                self.process.wait(timeout=8)
            except subprocess.TimeoutExpired:
                self.process.kill()
                self.process.wait(timeout=5)
        self.process = None


def wait_for_task(client, identifier, status):
    def check():
        task = find(client.state()["tasks"], id=identifier)
        if task is None:
            return None
        if task["status"] == status:
            return task
        if task["status"] in {"failed", "cancelled", "completed"}:
            raise SmokeFailure(f'Task ended in {task["status"]} while waiting for {status}')
        return None

    return wait_for(check, f"Task never reached {status}")


def wait_for_reply(client, thread, expected):
    def check():
        conversation = find(client.state()["threads"], id=thread)
        return find(conversation["messages"], role="assistant", text=expected)

    return wait_for(check, "Conversation reply was missing or had the wrong local context")


def add_model(client, name, kind, model, endpoint=""):
    state = client.post("/models", {"name": name, "kind": kind, "model": model, "endpoint": endpoint})
    return find(state["models"], name=name)["id"]


def exercise(server):
    invite = server.invite()
    anonymous = server.start()
    anonymous.request("GET", "/state", status=401)
    owner = anonymous.post("/pair", {"code": invite, "name": "Smoke owner"})
    anonymous.post("/pair", {"code": invite, "name": "Reused invitation"}, status=403)

    client = Client(server.port, owner["token"])
    anonymous.post("/models/chatgpt/sign-in", {}, status=401)
    address = urlsplit(client.post("/models/chatgpt/sign-in", {})["url"])
    auth = parse_qs(address.query)
    require(address.hostname == "auth.openai.com" and address.path == "/api/accounts/authorize",
            "ChatGPT sign-in did not use the official authorization endpoint")
    require(auth["redirect_uri"] == [f"http://127.0.0.1:{server.port}/auth/callback"],
            "ChatGPT sign-in did not use the expected loopback callback")
    for callback in ("/auth/callback?state=invalid&code=fixture",
                     "/auth/callback?state=" + auth["state"][0] + "&error=access_denied"):
        browser = http.client.HTTPConnection("127.0.0.1", server.port, timeout=5)
        try:
            browser.request("GET", callback)
            response = browser.getresponse()
            require(response.status == 400 and b"could not connect" in response.read(),
                    "Invalid or cancelled sign-in created a ChatGPT connection")
        finally:
            browser.close()
    require(client.state().get("chatGPTAccount") is None, "Cancelled login was recorded as connected")
    print("PASS ChatGPT login requires pairing and rejects invalid or cancelled callbacks")
    guest_invite = client.post("/pair/invites", {})["code"]
    guest = anonymous.post("/pair", {"code": guest_invite, "name": "Smoke guest"})
    guest_client = Client(server.port, guest["token"])
    guest_client.request("GET", "/state")
    client.request("DELETE", "/devices/" + guest["deviceID"])
    guest_client.request("GET", "/state", status=401)
    for route in ("/toolkit/catalog", "/device-files", "/memory"):
        client.request("GET", route, status=404)
    for route in ("/toolkit/invocations", "/projects", "/tasks", "/schedules", "/reviews", "/code-proposals"):
        client.post(route, {}, status=404)

    state = client.post("/threads", {"title": "Fixture chat", "role": "task"})
    conversation = find(state["threads"], title="Fixture chat")["id"]
    require(all(thread["role"] == "task" for thread in state["threads"]), "A new workspace exposed a special conversation role")
    client.post("/threads", {"title": "Old project route", "role": "project"}, status=400)
    state = client.post("/threads", {"title": "Fixture follow-up", "role": "task"})
    follow_up = find(state["threads"], title="Fixture follow-up")
    events = client.request("GET", f'/events?after={state["revision"] - 1}')
    require(events["revision"] >= state["revision"], "Event state did not include the latest revision")

    mock = add_model(client, "Mock A", "mock", "mock-a")
    client.post("/models", {
        "name": "Old API fixture", "kind": "openAI", "model": "fixture-chat",
        "endpoint": "https://api.openai.com/v1",
    }, status=400)
    require(client.state()["settings"]["defaultModelID"] == mock, "First local model was not selected as default")
    client.post(f"/threads/{conversation}/messages", {"text": "Start an isolated smoke test.", "modelID": mock})
    wait_for_reply(client, conversation, "Test model received: Start an isolated smoke test.")
    print("PASS pairing, removed routes, revision sync, and offline mock reply")

    other = add_model(client, "Mock B", "mock", "mock-b")
    route = f'/threads/{follow_up["id"]}'
    require(follow_up.get("modelID") is None, "A new conversation selected a model automatically")
    anonymous.post(route + "/model", {"modelID": other}, status=401)
    client.post(route + "/model", {"modelID": str(uuid.uuid4())}, status=400)
    state = client.post(route + "/model", {"modelID": other})
    require(find(state["threads"], id=follow_up["id"])["modelID"] == other, "The selection was not saved")
    state = client.post(route + "/messages", {"text": "Keep my chosen model."})
    reply = state["tasks"][-1]
    require(reply["modelID"] == other, "A reply did not use the chosen conversation model")
    wait_for_task(client, reply["id"], "completed")
    client.post(route + "/messages", {"text": "Old tool request", "toolkitResourceID": str(uuid.uuid4())}, status=400)
    client.post("/settings", {"defaultModelID": other, "preference": "Use short replies."})
    server.stop()
    server.start()
    state = client.state()
    require(find(state["threads"], id=follow_up["id"])["modelID"] == other, "Restart lost the conversation model")
    require(state["settings"]["preference"] == "Use short replies.", "Restart lost the preference")
    print("PASS chats, selected models and preferences survive a restart")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("binary", type=Path, help="Path to a built AidesServer")
    args = parser.parse_args()
    binary = args.binary.expanduser().resolve()
    if not binary.is_file():
        parser.error("The AidesServer binary does not exist")

    try:
        with tempfile.TemporaryDirectory(prefix="aides-smoke-") as directory:
            server = IsolatedServer(binary, Path(directory).resolve())
            try:
                exercise(server)
            finally:
                server.stop()
    except SmokeFailure as error:
        print(f"FAIL {error}", file=sys.stderr)
        return 1
    except (OSError, ValueError, KeyError, TypeError, subprocess.SubprocessError) as error:
        # Unexpected exceptions can contain raw request data or command output.
        print(f"FAIL smoke test could not complete ({type(error).__name__})", file=sys.stderr)
        return 1

    return 0


if __name__ == "__main__":
    sys.exit(main())
