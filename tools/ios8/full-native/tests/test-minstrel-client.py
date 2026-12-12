"""Offline checks for the host client. No USB enumeration, launcher or wall-clock sleeps."""
import hashlib
import json
from pathlib import Path
import plistlib
import tempfile
from types import SimpleNamespace
import unittest
from unittest.mock import AsyncMock, patch

import minstrel as client


SPECS = {s["name"]: s for s in client.SUITES}
CHANGED = "File changed during AFC read"


def ready(session="first", sequence=1, **overrides):
    return dict({"session": session, "sequence": sequence, "pid": 42, "version": client.VERSION,
                 "busy": False, "blocked": False}, **overrides)


def receipt(request, report, session="first"):
    return dict(request, session=session, state="finished",
                sourceReport=SPECS[request["suite"]]["report"],
                report=f"minstrel-{request['id']}.plist", bytes=len(report),
                sha256=hashlib.sha256(report).hexdigest())


class ReceiptTests(unittest.TestCase):
    def test_receipt_requires_exact_request_process_and_finished_report(self):
        request = dict(id="test-id", suite="reader", version=client.VERSION)
        valid = receipt(request, b"")
        verify = lambda status: client.verify_receipt(status, request, "first", SPECS["reader"]["report"])
        self.assertEqual(verify(valid), "minstrel-test-id.plist")
        for field, wrong in {"id": "stale", "suite": "smil", "version": "0.37",
                             "session": "other", "state": "running", "report": "../wrong.plist",
                             "sourceReport": SPECS["text"]["report"]}.items():
            with self.subTest(field=field), self.assertRaises(RuntimeError):
                verify({**valid, field: wrong})

    def test_digest_size_and_plist_type_are_independent_requirements(self):
        raw = plistlib.dumps({"ok": True}, fmt=plistlib.FMT_BINARY)
        status = receipt({"id": "1", "suite": "reader"}, raw)
        self.assertEqual(client.verify_report(raw, status), {"ok": True})
        for change in ({"bytes": len(raw) + 1}, {"sha256": "0" * 64}):
            with self.assertRaisesRegex(RuntimeError, "digest"):
                client.verify_report(raw, dict(status, **change))
        wrong = plistlib.dumps([True])
        with self.assertRaisesRegex(RuntimeError, "Malformed"):
            client.verify_report(wrong, receipt({"id": "1", "suite": "reader"}, wrong))


class Mailbox:
    """Consume each staged request once and construct replies using its real UUID."""
    udid = "test-only"
    os = "6.1.3"

    def __init__(self):
        self.files = {}
        self.requests = []
        self.events = []
        self.result = {"ok": True}
        self.session = "first"
        self.seq = 1
        self.advancing = True

    async def info(self):
        return dict(model="iPad2,6", os=self.os, version=client.VERSION, build=client.BUILD)

    async def listdir(self):
        return list(self.files)

    async def write(self, name, data):
        if not name.endswith(".tmp"):
            raise AssertionError("request must be staged")
        self.files[name] = data

    async def rename(self, old, new):
        if new != client.REQUEST or new in self.files:
            raise AssertionError("invalid or duplicate request publication")
        self.requests.append(json.loads(self.files.pop(old)))

    async def read(self, name):
        if name == client.READY:
            if self.advancing:
                self.seq += 1
            return json.dumps(ready(self.session, self.seq)).encode()
        if name == client.STATUS:
            raw = plistlib.dumps(self.result)
            status = receipt(self.requests[-1], raw, self.session)
            self.files[status["report"]] = raw
            if self.events:
                status.update(self.events.pop(0))
            return json.dumps(status).encode()
        return self.files[name]


class ClientTests(unittest.IsolatedAsyncioTestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.output = Path(temp.name)
        self.usb = Mailbox()
        self.opts = SimpleNamespace(action="test", names=["reader"], backend="auto", image=None,
                                    signature=None, foreground_only=False, with_background=False)
        self.elapsed = 0

        async def sleep(seconds):
            self.elapsed += seconds

        def replace(target, name, value):
            context = patch.object(target, name, value)
            context.start()
            self.addCleanup(context.stop)

        self.launch = AsyncMock(return_value=SimpleNamespace(poll=lambda: 0))
        replace(client, "time", SimpleNamespace(monotonic=lambda: self.elapsed))
        replace(client, "asyncio", SimpleNamespace(sleep=sleep, to_thread=self.launch))
        replace(client, "connect", None)
        replace(client, "print", lambda *args, **kwargs: None)

    async def execute(self, name="reader", state=None):
        return await client.execute(self.usb, SPECS[name], ready() if state is None else state,
                                    self.output, self.opts)

    async def test_only_transient_ready_and_status_reads_retry_with_bound(self):
        for name in (client.STATUS, client.READY):
            reader = AsyncMock(side_effect=[ValueError(CHANGED)] * 3 + [b'{"sequence":4}'])
            self.assertEqual(await client.read_json(SimpleNamespace(read=reader), name), {"sequence": 4})
            self.assertEqual(reader.await_count, 4)
            reader = AsyncMock(side_effect=ValueError(CHANGED))
            with self.assertRaisesRegex(ValueError, CHANGED):
                await client.read_json(SimpleNamespace(read=reader), name)
            self.assertEqual(reader.await_count, 4)
        for name, message in [(client.REQUEST, CHANGED), ("report.plist", CHANGED),
                              (client.STATUS, CHANGED + "!"), (client.READY, "unrelated")]:
            reader = AsyncMock(side_effect=ValueError(message))
            with self.assertRaises(ValueError):
                await client.read_json(SimpleNamespace(read=reader), name)
            self.assertEqual(reader.await_count, 1)
        missing = SimpleNamespace(read=AsyncMock(side_effect=FileNotFoundError()))
        self.assertEqual(await client.read_json(missing, client.STATUS), {})

    async def test_heartbeat_needs_two_advances_in_one_fresh_versioned_session(self):
        ticks = [ready("old", i) for i in range(3)] + [ready("wrong", i, version="0.37") for i in range(3)]
        ticks += [ready("a", 1), ready("a", 2), ready("b", 20), ready("b", 21),
                  ready("b", 21), ready("b", 20), ready("b", 22)]
        reader = AsyncMock(side_effect=[json.dumps(tick).encode() for tick in ticks])
        result = await client.heartbeat(SimpleNamespace(read=reader), previous="old")
        self.assertEqual(result, ticks[-1])
        self.assertEqual(reader.await_count, len(ticks))
        self.usb.advancing = False
        self.assertIsNone(await client.heartbeat(self.usb, timeout=1))

    async def test_busy_blocked_or_pending_request_never_publishes(self):
        for state in (ready(busy=True), ready(blocked=True), {}):
            with self.assertRaisesRegex(RuntimeError, "idle"):
                await self.execute(state=state)
        self.usb.files[client.REQUEST] = b"previous"
        with self.assertRaisesRegex(RuntimeError, "already queued"):
            await self.execute()
        self.assertEqual(self.usb.files, {client.REQUEST: b"previous"})
        self.assertFalse(self.usb.requests)

    async def test_prior_receipt_ignored_previous_report_archived(self):
        self.usb.files[SPECS["reader"]["report"]] = b"prior"
        self.usb.events = [{"id": "previous"}, {"state": "running"}]
        result = await self.execute()
        self.assertEqual(result["state"], "passed")
        self.assertEqual(len(self.usb.requests), 1)
        folder = self.output / ("reader-" + result["id"])
        self.assertEqual((folder / "previous.plist").read_bytes(), b"prior")
        self.assertEqual(plistlib.loads((folder / "report.plist").read_bytes()), self.usb.result)
        self.assertEqual(json.loads((folder / "request.json").read_text()), self.usb.requests[0])

    async def test_cold_suite_requires_restart_and_new_process(self):
        with self.assertRaisesRegex(RuntimeError, "fresh process"):
            await self.execute("storage-write")
        self.usb.events = [{"state": "restarting"}]
        with self.assertRaisesRegex(RuntimeError, "fresh heartbeat"):
            await self.execute("storage-write")

        def restart(*args, **kwargs):
            self.usb.session, self.usb.seq = "second", 0
            return SimpleNamespace(poll=lambda: 0)

        self.launch.side_effect = restart
        self.usb.events = [{"state": "restarting"}]
        result = await self.execute("storage-write")
        self.assertEqual((result["session"], result["state"]), ("second", "passed"))
        self.assertEqual(self.launch.await_count, 2)

    async def test_stalled_running_suite_stops_without_resubmitting(self):
        self.usb.advancing = False
        self.usb.events = [{"state": "running"}] * 100
        with self.assertRaisesRegex(RuntimeError, "heartbeat"):
            await self.execute()
        self.assertEqual(len(self.usb.requests), 1)

    async def test_nested_failures_and_unavailable_are_never_passes(self):
        self.usb.result = {"ok": True, "audio": {"ok": False, "checks": {"pause": False, "play": True}}}
        result = await self.execute()
        self.assertEqual(result["state"], "failed")
        self.assertCountEqual(result["failed"], ["audio.ok", "audio.checks.pause"])
        self.usb.result = {"ok": False, "unavailable": True}
        self.assertEqual((await self.execute())["state"], "unavailable")
        self.usb.result = {"ok": True, "runID": "current"}
        self.usb.files["native-text-playback.plist"] = plistlib.dumps({"ok": True, "runID": "old"})
        self.assertEqual((await self.execute("text"))["failed"], ["playback"])

    async def test_protocol_errors_abort_queue_and_record_failure(self):
        self.opts.names = ["reader", "smil"]
        for index, event in enumerate([{"suite": "other"}, {"session": "other"}, {"sha256": "0" * 64},
                                       {"state": "error", "detail": "runner rejected request"}]):
            root = self.output / str(index)
            root.mkdir()
            self.usb = Mailbox()
            self.usb.events = [event]
            with self.subTest(event=event), self.assertRaises(RuntimeError):
                await client.dispatch(self.usb, self.opts, root)
            self.assertEqual(len(self.usb.requests), 1)
            rows = json.loads((root / "summary.json").read_text())["results"]
            self.assertEqual([(r["name"], r["state"]) for r in rows], [("reader", "error")])
            self.assertFalse(list(root.glob("*/report.plist")))


if __name__ == "__main__":
    unittest.main()
