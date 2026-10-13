"""Opt-in fake native wire latency/burst; does not contact Desktop or a model."""
import json
import time
from test_adapter import AdapterTests, THREAD, OWNER


test = AdapterTests(); test.setUp()
try:
    test.open_question()
    samples = []
    def send_question(index, padding=""):
        test.broker.requests[0]["params"]["questions"][0]["question"] = "Question "+str(index)+padding
        test.broker.revision += 1
        frame = {"type": "broadcast", "method": "thread-stream-state-changed", "version": 11, "sourceClientId": OWNER,
                 "params": {"conversationId": THREAD, "hostId": "local", "change": {"type": "patches",
                 "baseRevision": test.broker.revision-1, "revision": test.broker.revision,
                 "patches": [{"op": "replace", "path": ["requests", 0], "value": test.broker.requests[0]}]}}}
        test.broker.send(frame)
        return len(json.dumps(frame).encode())+4
    for index in range(20):
        started = time.monotonic(); send_question(index)
        feedback = test.receive(lambda value: "feedback" in value)
        assert feedback["feedback"]["questions"][0]["prompt"] == "Question "+str(index)
        samples.append((time.monotonic()-started)*1000)
    byte_count = 0
    for index in range(40): byte_count += send_question(index+20, " x"*8192)
    received = []
    for index in range(40):
        feedback = test.receive(lambda value: "feedback" in value)
        received.append(feedback["feedback"]["questions"][0]["prompt"].split(" ", 2)[1])
    assert received == [str(index+20) for index in range(40)]
    assert byte_count > 2*65536
    test.request("stop")
    print(json.dumps({"kind": "fake-native-wire-to-adapter-stdout", "normal_samples_ms": samples,
                      "p95_ms": sorted(samples)[18], "burst_frames": 40, "burst_bytes": byte_count,
                      "received": len(received)}, indent=2))
finally: test.tearDown()
