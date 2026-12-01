"""LSP regression for .vo refresh on Rocq 9.3; see tests/README.md."""

import argparse
from collections import deque
import json
import os
from pathlib import Path
import queue
import subprocess
import tempfile
import threading
import time


CONSUMER = (
    "From Refresh Require Import A B.\n"
    "Definition pinned : (marker, epoch) = (0, 0) := eq_refl.\n"
)
DIAGNOSTICS = "textDocument/publishDiagnostics"
HIGHLIGHTS = "prover/updateHighlights"


class Session:
    def __init__(self, server, project, *, mode=1, server_args=("-R", "_build/default", "Refresh")):
        self.settings = {
            "proof": dict(delegation="None", workers=None, mode=mode, block=True,
                          pointInterpretationMode=0),
            "goals": dict(messages=dict(full=False)),
            "completion": dict(enable=True, algorithm=0, unificationLimit=100),
            "diagnostics": dict(enable=True, full=False),
            "memory": dict(limit=4),
        }
        self.messages = queue.Queue()
        self.history = deque(maxlen=200)
        self.diagnostics = {}
        self.next_id = 0
        self.proc = subprocess.Popen(
            [server, *server_args], cwd=project,
            stdin=subprocess.PIPE, stdout=subprocess.PIPE,
        )
        threading.Thread(target=self.read_messages, daemon=True).start()
        try:
            self.request("initialize", dict(processId=os.getpid(), rootUri=project.as_uri(),
                                            capabilities={}, initializationOptions=self.settings))
            self.send("initialized", {})
        except BaseException:
            self.__exit__(None, None, None)
            raise

    def __enter__(self):
        return self

    def __exit__(self, *_):
        self.proc.stdin.close()
        try:
            self.proc.wait(timeout=5)
        except subprocess.TimeoutExpired:
            self.proc.kill()
            self.proc.wait()
        self.proc.stdout.close()

    def read_messages(self):
        try:
            while True:
                headers = {}
                while line := self.proc.stdout.readline():
                    if line in (b"\r\n", b"\n"):
                        break
                    key, value = line.split(b":", 1)
                    headers[key.lower()] = value.strip()
                if not headers:
                    raise EOFError("server closed its stdout")
                self.messages.put(json.loads(self.proc.stdout.read(int(headers[b"content-length"]))))
        except Exception as error:
            self.messages.put(error)

    def write(self, fields):
        body = json.dumps({"jsonrpc": "2.0", **fields}).encode()
        self.proc.stdin.write(f"Content-Length: {len(body)}\r\n\r\n".encode() + body)
        self.proc.stdin.flush()

    def send(self, method, params):
        self.write(dict(method=method, params=params))

    def receive(self, predicate, timeout=15):
        deadline = time.monotonic() + timeout
        while (remaining := deadline - time.monotonic()) > 0:
            try:
                message = self.messages.get(timeout=remaining)
            except queue.Empty:
                break
            if isinstance(message, Exception):
                raise message
            self.history.append(message)
            method = message.get("method")
            params = message.get("params", {})
            if method == "workspace/configuration":
                self.write(dict(id=message["id"], result=[self.settings] * len(params["items"])))
            if method == DIAGNOSTICS:
                self.diagnostics[params["uri"]] = params["diagnostics"]
            if predicate(message):
                return message
        raise TimeoutError(f"LSP condition not met; last diagnostics: {self.diagnostics}")

    def request(self, method, params):
        self.next_id += 1
        request_id = self.next_id
        self.write(dict(id=request_id, method=method, params=params))
        response = self.receive(lambda m: "method" not in m and m.get("id") == request_id)
        if "error" in response:
            raise RuntimeError(response["error"])
        return response["result"]

    def open(self, uri, buffer):
        self.send("textDocument/didOpen", dict(textDocument=dict(
            uri=uri, version=1, languageId="rocq", text=buffer)))

    def wait_document(self, method, uri, predicate):
        return self.receive(lambda m: m.get("method") == method and m["params"]["uri"] == uri
                            and predicate(m["params"]))

    def wait_error(self, uri, line, text):
        self.wait_document(DIAGNOSTICS, uri, lambda p: any(
            d["range"]["start"]["line"] == line and text in d["message"] for d in p["diagnostics"]))

    def wait_checked(self, uri, line):
        self.wait_document(HIGHLIGHTS, uri, lambda p: not self.diagnostics.get(uri) and any(
            r["end"]["line"] >= line for r in p["processedRange"]))


def prepare(root):
    (root / "dune-project").write_text("(lang dune 3.23)\n(using rocq 0.13)\n")
    (root / "dune").write_text("(rocq.theory (name Refresh) (mode vo))\n")
    (root / "_build/default").mkdir(parents=True)
    (root / "A.v").write_text("Definition marker : nat := 0.\n")
    (root / "B.v").write_text("Definition epoch : nat := 0.\n")
    # The server must use the buffer, not this on-disk version.
    (root / "Consumer.v").write_text("Check this_is_not_the_editor_buffer.\n")
    return (root / "Consumer.v").as_uri()


def build(root, value):
    for module, name in (("A", "marker"), ("B", "epoch")):
        source = root / f"{module}.v"
        definition = f"Definition {name} : nat := {value}.\n"
        if source.read_text() != definition:
            source.write_text(definition)
    subprocess.run(["dune", "build", "A.vo", "B.vo"], cwd=root, check=True)


def test_missing(server, root):
    consumer = prepare(root)
    unrelated = (root / "Unrelated.v").as_uri()
    with Session(server, root) as session:
        session.open(unrelated, "Definition unrelated := 0.\n")
        session.wait_checked(unrelated, 0)
        session.open(consumer, CONSUMER)
        session.wait_error(consumer, 0, "Refresh")
        session.history.clear()
        build(root, 0)
        session.wait_checked(consumer, 1)
        assert not any(m.get("method") in (DIAGNOSTICS, HIGHLIGHTS)
                       and m["params"]["uri"] == unrelated for m in session.history)


def test_rebuild(server, root):
    consumer = prepare(root)
    build(root, 0)
    with Session(server, root) as session:
        session.open(consumer, CONSUMER)
        session.wait_checked(consumer, 1)
        build(root, 1)
        session.wait_error(consumer, 1, "eq_refl")
        build(root, 0)
        session.wait_checked(consumer, 1)

        # A closed document must not recheck, but its old cache must not
        # return when the same URI is reopened with a new buffer.
        session.send("textDocument/didClose", dict(textDocument=dict(uri=consumer)))
        session.request("textDocument/documentSymbol", dict(textDocument=dict(uri=consumer)))
        build(root, 1)
        try:
            session.receive(
                lambda m: m.get("method") == DIAGNOSTICS and m["params"]["uri"] == consumer
                and bool(m["params"]["diagnostics"]), timeout=1.5)
        except TimeoutError:
            pass
        else:
            raise AssertionError("closed document rechecked after rebuild")
        session.open(consumer, CONSUMER.replace("(0, 0)", "(1, 1)"))
        session.wait_checked(consumer, 1)


def test_edit_before_import(server, root):
    consumer = prepare(root)
    build(root, 0)
    with Session(server, root) as session:
        session.open(consumer, "Definition x := 0.\n" + CONSUMER)
        session.wait_checked(consumer, 2)
        # An edit to a grammar-neutral prefix can leave the Require sentence
        # untouched by the incremental parser. Its dependencies must survive.
        session.send("textDocument/didChange", dict(
            textDocument=dict(uri=consumer, version=2),
            contentChanges=[dict(range=dict(start=dict(line=0, character=11),
                                            end=dict(line=0, character=12)),
                                 text="renamed")]))
        symbols = session.request("textDocument/documentSymbol", dict(textDocument=dict(uri=consumer)))
        assert any(symbol["name"] == "renamed" for symbol in symbols), symbols
        build(root, 1)
        session.wait_error(consumer, 2, "eq_refl")


def test_transitive(server, root):
    consumer = prepare(root)
    (root / "B.v").write_text("From Refresh Require Import A.\nDefinition epoch := marker.\n")
    subprocess.run(["dune", "build", "B.vo"], cwd=root, check=True)
    buffer = "From Refresh Require Import B.\nDefinition pinned : epoch = 0 := eq_refl.\n"
    with Session(server, root) as session:
        session.open(consumer, buffer)
        session.wait_checked(consumer, 1)
        (root / "A.v").write_text("Definition marker : nat := 1.\n")
        subprocess.run(["dune", "build", "A.vo"], cwd=root, check=True)
        session.wait_error(consumer, 0, "Refresh.A")
        subprocess.run(["dune", "build", "B.vo"], cwd=root, check=True)
        session.wait_error(consumer, 1, "eq_refl")


def test_manual(server, root):
    consumer = prepare(root)
    with Session(server, root, mode=0) as session:
        session.open(consumer, CONSUMER)
        session.wait_error(consumer, 0, "Refresh")
        # The intentionally ill-typed definition would be reported in
        # Continuous mode. A manual document should reparse, not execute.
        build(root, 1)
        session.wait_document(DIAGNOSTICS, consumer, lambda p: not p["diagnostics"])
        try:
            session.receive(lambda m: m.get("method") == HIGHLIGHTS
                            and m["params"]["uri"] == consumer
                            and bool(m["params"]["processedRange"]), timeout=1.5)
        except TimeoutError:
            pass
        else:
            raise AssertionError("manual document executed after dependency refresh")
        session.send("prover/interpretToEnd", dict(textDocument=dict(uri=consumer, version=1)))
        session.wait_error(consumer, 1, "eq_refl")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("server", type=lambda path: os.path.abspath(path))
    args = parser.parse_args()
    for test in (test_missing, test_rebuild, test_edit_before_import, test_transitive, test_manual):
        with tempfile.TemporaryDirectory(prefix="vsrocq-refresh-") as directory:
            test(args.server, Path(directory).resolve())
            print(f"{test.__name__}: passed", flush=True)
