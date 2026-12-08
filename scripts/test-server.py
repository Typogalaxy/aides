#!/usr/bin/env python3
"""Exercise AidesServer on loopback with temporary data and synthetic models."""

import argparse
from datetime import datetime, timedelta, timezone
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


PRIVATE_MARKER = "private-project-fixture"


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
            "AIDES_MAIL_SMOKE_TOKEN": "synthetic-fixture-only",
            "AIDES_MAIL_ACCOUNTS": json.dumps([{
                "id": "fixture-mail", "provider": "gmail", "label": "Draft fixture",
                "address": "owner@example.com", "allowSend": True, "credentialEnvironment": "AIDES_MAIL_SMOKE_TOKEN",
            }]),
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


def exercise_toolkit(anonymous, client, target, owner, grant):
    catalog_path = "/toolkit/catalog"
    invocations = "/toolkit/invocations"
    anonymous.request("GET", catalog_path, status=401)
    catalog = client.request("GET", catalog_path)
    approvals = {tool["id"]: tool["approval"] for tool in catalog["tools"]}
    require(approvals.get("files.list") == "grantedResource"
            and approvals.get("files.read") == "grantedResource"
            and approvals.get("files.move") == "targetDevice",
            "Toolkit file actions did not advertise their approval requirements")
    resource = find(catalog["resources"], id=grant["id"])
    require(resource is not None and resource["deviceID"] == grant["deviceID"]
            and set(resource["tools"]) == {"files.list", "files.read"},
            "Toolkit catalog exposed move access for a read-only folder")

    read = {
        "id": str(uuid.uuid4()).upper(), "tool": "files.read",
        "resourceID": resource["id"], "path": "Notes.txt",
    }
    lookup = f'{invocations}/{read["id"]}'
    anonymous.post(invocations, read, status=401)
    anonymous.request("GET", lookup, status=401)
    client.request("GET", lookup, status=404)
    client.post(invocations, {**read, "path": "../Outside.txt"}, status=400)
    client.post(invocations, {**read, "tool": "files.move", "destination": "Renamed.txt"}, status=403)

    queued = client.post(invocations, read)
    require(queued["id"] == read["id"] and queued["tool"] == read["tool"] and queued["status"] == "queued"
            and queued["resourceID"] == grant["id"] and queued["deviceID"] == grant["deviceID"]
            and queued["requestedByDeviceID"] == owner["deviceID"],
            "Toolkit request lost its operation, resource, or device attribution")
    require(client.post(invocations, read) == queued, "Toolkit retry created a second invocation")
    client.post(invocations, {**read, "path": "Other.txt"}, status=409)
    target.post(invocations, read, status=409)
    require(client.post("/device-files/jobs/next", {}).get("job") is None,
            "Requester claimed a Toolkit operation assigned to another device")
    claimed = target.post("/device-files/jobs/next", {})["job"]
    require(claimed["id"] == read["id"] and claimed["operation"] == "read",
            "The file relay did not claim the Toolkit invocation")
    require(client.request("GET", lookup)["status"] == "running", "Toolkit status did not reflect the relay claim")
    finish = f'/device-files/jobs/{read["id"]}/finish'
    client.post(finish, {"result": "Untrusted receipt"}, status=404)
    target.post(finish, {"result": "Synthetic Toolkit result"})
    completed = client.request("GET", lookup)
    require(completed["status"] == "completed" and completed["result"] == "Synthetic Toolkit result",
            "Toolkit status did not return the relay receipt")
    require(client.post(invocations, read) == completed, "A completed Toolkit invocation was dispatched again")
    require(target.post("/device-files/jobs/next", {}).get("job") is None,
            "A Toolkit retry left a duplicate job on the file relay")
    print("PASS Toolkit discovery, grant checks, shared relay, and idempotent invocation")
    return completed


def exercise_toolkit_writes(client):
    read_only = client.post("/device-files/grants", {"name": "Files read-only"})
    write = client.post("/device-files/grants", {"name": "Files text", "allowWrites": True})
    query = "?writes=true"
    catalog = client.request("GET", "/toolkit/catalog" + query)
    tools = find(catalog["resources"], id=write["id"])["tools"]
    require("files.create" in tools and "files.replace" in tools and "files.move" not in tools,
            "Write and move permissions were not independent")
    create = {"id": str(uuid.uuid4()).upper(), "tool": "files.create", "resourceID": write["id"],
              "path": "Draft.txt", "text": "New text"}
    url = "/toolkit/invocations"
    client.post(url, {**create, "resourceID": read_only["id"]}, status=403)
    client.post(url, {**create, "path": "mail-test.token"}, status=400)
    client.post(url, {**create, "text": "a" * 4097}, status=400)
    submitted = client.post(url, create)
    client.post(url, {**create, "text": "Different text"}, status=409)
    require(find(client.request("GET", "/device-files")["jobs"], id=submitted["id"]) is None,
            "A legacy client saw an unsupported write")
    require(client.post("/device-files/jobs/next", {}).get("job") is None, "A legacy client claimed a write")
    claim = client.post("/device-files/jobs/next" + query, {})["job"]
    require(claim["id"] == submitted["id"] and claim["text"] == create["text"],
            "Approved-write relay did not receive exactly the proposed text")
    client.post(f'/device-files/jobs/{claim["id"]}/finish', {"error": "Target Mac declined the file change."})
    require(client.post(url, create)["status"] == "failed", "Declined write was dispatched again")
    replace = {**create, "id": str(uuid.uuid4()).upper(), "tool": "files.replace", "expectedText": "Old text"}
    client.post(url, {key: value for key, value in replace.items() if key != "expectedText"}, status=400)
    queued = client.post(url, replace)
    client.request("DELETE", f'/device-files/grants/{write["id"]}' + query)
    require(client.request("GET", f'{url}/{queued["id"]}')["status"] == "cancelled",
            "Revoked grant left a write queued")
    print("PASS independent file write grants, target relay, and legacy compatibility")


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
    grant = guest_client.post("/device-files/grants", {"name": "Read-only smoke folder", "allowMoves": False})
    read = {"grantID": grant["id"], "operation": "read", "path": "Readme.txt"}
    client.post("/device-files/jobs", {**read, "path": "../Outside.txt"}, status=400)
    client.post("/device-files/jobs", {**read, "operation": "move", "destination": "Renamed.txt"}, status=403)
    job = client.post("/device-files/jobs", read)
    require(client.post("/device-files/jobs/next", {}).get("job") is None, "Wrong device claimed a file operation")
    claimed = guest_client.post("/device-files/jobs/next", {})["job"]
    require(claimed["id"] == job["id"] and claimed["status"] == "running", "Target device could not claim its job")
    finish = f'/device-files/jobs/{job["id"]}/finish'
    client.post(finish, {"result": "Untrusted receipt"}, status=404)
    receipt = guest_client.post(finish, {"result": "Synthetic text fixture"})
    require(receipt["status"] == "completed", "Target device did not complete its file job")
    toolkit_receipt = exercise_toolkit(anonymous, client, guest_client, owner, grant)
    queued = client.post("/device-files/jobs", read)
    owner_folder = client.post("/device-files/grants", {"name": "Owner folder"})
    outgoing = guest_client.post("/toolkit/invocations", {
        "id": str(uuid.uuid4()).upper(), "tool": "files.list", "resourceID": owner_folder["id"], "path": ""
    })
    client.request("DELETE", "/devices/" + guest["deviceID"])
    revoked_files = client.request("GET", "/device-files")
    require(find(revoked_files["grants"], id=grant["id"]) is None, "Device revocation left a folder grant active")
    require(find(revoked_files["jobs"], id=queued["id"])["status"] == "cancelled", "Device revocation left a queued job active")
    require(find(revoked_files["jobs"], id=outgoing["id"])["status"] == "cancelled",
            "Revoked device left an outgoing Toolkit operation active")
    guest_client.request("GET", "/state", status=401)
    print("PASS device authentication, isolated file claims, and grant revocation")

    state = client.post("/projects", {"name": "Fixture project"})
    project = find(state["projects"], name="Fixture project")
    path = Path(project["directory"])
    require(path.is_dir() and path.resolve().is_relative_to(server.data.resolve()), "Project directory was not isolated")
    project_thread = find(state["threads"], role="project", projectID=project["id"])["id"]
    require(all(thread["role"] != "secretary" for thread in state["threads"]), "A built-in Secretary was created")
    state = client.post("/threads", {"title": "Fixture chat", "role": "task"})
    conversation = find(state["threads"], title="Fixture chat")["id"]
    state = client.post("/threads", {"title": "Fixture follow-up", "role": "task", "projectID": project["id"]})
    follow_up = find(state["threads"], title="Fixture follow-up")
    require(follow_up["projectID"] == project["id"], "Task thread lost its project")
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
    print("PASS project threads, revision sync, and offline mock reply")

    scope = "project:" + project["id"].lower()
    memory = {"key": "Fixture marker", "value": "outdated-fixture", "scope": scope, "sensitivity": "localOnly"}
    before = client.post("/memory", memory)[0]
    memory["value"] = PRIVATE_MARKER
    after = client.post("/memory", memory)
    require(len(after) == 1 and after[0]["id"] == before["id"], "Memory update was not stable")
    require(client.request("GET", "/memory")[0]["value"] == memory["value"], "Memory update was not saved")
    client.post("/memory", {**memory, "scope": "unknown:scope"}, status=400)
    other = add_model(client, "Mock B", "mock", "mock-b")
    route = f'/threads/{follow_up["id"]}'
    require(follow_up.get("modelID") is None, "A new conversation selected a model automatically")
    anonymous.post(route + "/model", {"modelID": other}, status=401)
    client.post(route + "/model", {"modelID": str(uuid.uuid4())}, status=400)
    state = client.post(route + "/model", {"modelID": other})
    require(find(state["threads"], id=follow_up["id"])["modelID"] == other, "The selection was not saved")
    state = client.post("/tasks", {"threadID": follow_up["id"], "title": "Inherited model fixture"})
    inherited = find(state["tasks"], title="Inherited model fixture")
    require(inherited["modelID"] == other, "The Worker did not inherit the conversation model")
    wait_for_task(client, inherited["id"], "completed")

    due = (datetime.now(timezone.utc) + timedelta(seconds=3)).isoformat(timespec="milliseconds")
    state = client.post("/tasks", {"title": "Pinned analysis", "kind": "analysis", "scheduledAt": due})
    pinned = find(state["tasks"], title="Pinned analysis")
    require(pinned["status"] == "scheduled" and pinned["modelID"] == mock, "Future task was not created and pinned")
    client.post("/schedules", {
        "title": "Fixture reminder", "threadID": conversation, "kind": "reminder",
        "repeatRule": "once", "timeZone": "Australia/Melbourne", "firstRun": due,
    })
    client.post("/settings", {"defaultModelID": other, "preference": "Use short replies."})
    task = wait_for_task(client, pinned["id"], "completed")
    require(task["modelID"] == mock, "Changing the default model repinned an existing task")
    wait_for_reply(client, conversation, "Fixture reminder")
    print("PASS model selection and inheritance, delayed task pinning and scheduled reminder")

    exercise_toolkit_writes(client)
    server.stop()
    server.start()
    state = client.state()
    require(find(state["projects"], id=project["id"]), "Restart lost the project")
    require(find(state["threads"], id=follow_up["id"])["modelID"] == other, "Restart lost the conversation model")
    require(state["settings"]["preference"] == "Use short replies.", "Restart lost the preference")
    require(client.request("GET", "/memory")[0]["value"] == PRIVATE_MARKER, "Restart lost memory")
    print("PASS work and preferences survive a restart")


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
