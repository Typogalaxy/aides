#!/usr/bin/env python3
"""Verify Computer Use access gates without an installed local model.

Structured planning and approval rules run against injected responses in the
Swift suite. The Metal-capable package smoke verifies real image inference.
"""
import runpy
import sys
import tempfile
import uuid
from pathlib import Path

fixtures = runpy.run_path(str(Path(__file__).with_name("test-server.py")))
Client = fixtures["Client"]
IsolatedServer = fixtures["IsolatedServer"]
require = fixtures["require"]
BASE = "/toolkit/computer"


def exercise(server):
    code = server.invite()
    anonymous = server.start()
    first = anonymous.post("/pair", {"code": code, "name": "Requester fixture"})
    owner = Client(server.port, first["token"])
    second = anonymous.post("/pair", {
        "code": owner.post("/pair/invites", {})["code"], "name": "Target fixture",
    })
    target = Client(server.port, second["token"])
    request = {"id": str(uuid.uuid4()), "deviceID": second["deviceID"], "appIDs": ["com.apple.TextEdit"],
               "instruction": "Read the isolated fixture window.", "includeImages": True}
    anonymous.request("GET", BASE + "/runs", status=401)
    anonymous.post(BASE + "/runs", request, status=401)
    owner.post(BASE + "/runs", request, status=400)
    fixtures["add_model"](owner, "Text fixture", "mock", "test")
    owner.post(BASE + "/runs", request, status=400)
    require(target.post(BASE + "/next", {}).get("command") is None, "An ineligible model dispatched a command")
    require(not owner.request("GET", BASE + "/runs"), "An ineligible model created a run")
    print("PASS Computer Use authentication, model capability and dispatch gates")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="aides-computer-smoke-") as temporary:
        server = IsolatedServer(Path(sys.argv[1]).resolve(), Path(temporary))
        try:
            exercise(server)
        finally:
            server.stop()
