"""Disposable native-wire broker for the production Swift host check."""
import json
from pathlib import Path
import sys
from test_adapter import Broker, THREAD, PERMISSION, COMMAND

root = Path(sys.argv[1]); broker = Broker(root / "native.sock")
broker.requests = []
broker.history = {"history": {"entitiesByKey": {"turn:turn-7": {
    "turnId": "turn-7", "status": "inProgress", "items": [{"type": "agentMessage", "id": "call-async",
        "questions": [{"title": "Choose a color", "options": ["Blue", "Red"]}]}]}}}}
if len(sys.argv) > 2 and sys.argv[2] == "approval":
    broker.requests = [PERMISSION]; broker.history = None
if len(sys.argv) > 2 and sys.argv[2] == "command":
    broker.requests = [COMMAND]; broker.history = None
    broker.command_log.write_text('2026-10-13T11:18:32.987Z info [electron-message-handler] [desktop-notifications] received approval conversationId='+THREAD+' kind=commandExecution rendererWebContentsId=1 rendererWindowId=1 requestId=728\n')
try:
    print(json.dumps({"socketPath": str(root / "native.sock"), "codexRoot": str(root), "conversationIDs": THREAD,
                      "permissionVerification": "true", "desktopLogRoot": str(root)}), flush=True)
    sys.stdin.read()
finally: broker.close()
