"""Both services of the platform without their insides, a database that only accepts connections, and a load generator.

With PGHOST set it is the monolith, without it the appetite service. It knows one rulebook and gives one answer.
"""
import collections
import http.client
import http.server
import json
import os
import pathlib
import signal
import socket
import sys
import threading
import time
import urllib.request

VERSION = os.environ.get("VERSION", "")
DATABASE = os.environ.get("PGHOST")
RULEBOOK = "0" * 64
QUESTION = json.dumps({"rulebook": RULEBOOK, "facts": {"state": "CA"}}).encode()


def database_answers():
    with socket.create_connection((DATABASE, 5432), timeout=1):
        return True


def decide(question):
    if question.get("rulebook") != RULEBOOK:
        return 409, {"rulebook": question.get("rulebook")}
    return 200, {"rulebook": RULEBOOK, "outcome": "accept", "field": None, "reason": "stand_in", "evaluator_source": VERSION}


def ask_appetite(body):
    """The service's answer, or the legacy one when the service is late or gone."""
    try:
        request = urllib.request.Request(os.environ["APPETITE_URL"] + "/v1/decisions", body)
        with urllib.request.urlopen(request, timeout=0.25) as response:
            return "service", json.load(response)
    except OSError:
        return "legacy", decide(json.loads(body))[1]


class Handler(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    timeout = 5
    leaving = False

    def answer(self, status, body):
        data = json.dumps(body).encode()
        self.send_response(status)
        self.send_header("Content-Length", str(len(data)))
        if Handler.leaving:
            self.send_header("Connection", "close")
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        if self.path == "/healthz":
            return self.answer(200, {})
        if self.path == "/readyz":
            try:
                return self.answer(200, {"database": database_answers() if DATABASE else None})
            except OSError as error:
                return self.answer(503, {"error": str(error)})
        self.answer(404, {})

    def do_POST(self):
        body = self.rfile.read(int(self.headers["Content-Length"]))
        if DATABASE:
            route, answer = ask_appetite(body)
            return self.answer(200, answer | {"route": route, "version": VERSION})
        self.answer(*decide(json.loads(body)))

    def log_message(self, *_):
        pass


class Server(http.server.ThreadingHTTPServer):
    daemon_threads = False
    request_queue_size = 128


def serve():
    server = Server(("", int(os.environ.get("PORT", 8080))), Handler)

    def leave(*_):
        Handler.leaving = True
        threading.Thread(target=server.shutdown).start()

    signal.signal(signal.SIGTERM, leave)
    server.serve_forever()
    server.server_close()  # waits for the requests in progress


def jobs():
    signal.signal(signal.SIGTERM, lambda *_: sys.exit(0))
    while True:
        pathlib.Path("/tmp/alive").touch()
        time.sleep(5)


def migrate():
    database_answers()
    time.sleep(1)


def database():
    with socket.create_server(("", 5432)) as server:
        while True:
            server.accept()[0].close()


def lambda_client():
    """The runtime side of Lambda: take an event, give back an answer."""
    base = f"http://{os.environ['AWS_LAMBDA_RUNTIME_API']}/2018-06-01/runtime/invocation"
    while True:
        with urllib.request.urlopen(f"{base}/next") as event:
            request_id = event.headers["Lambda-Runtime-Aws-Request-Id"]
            answer = decide(json.load(event))[1]
        urllib.request.urlopen(f"{base}/{request_id}/response", json.dumps(answer).encode()).close()


def load():
    """Asks the monolith about 200 times a second until standard input closes, then prints what came back."""
    seen = {"requests": 0, "failed": 0, "slowest_ms": 0, "route": collections.Counter(), "version": collections.Counter(), "errors": collections.Counter()}
    lock, stop = threading.Lock(), threading.Event()

    def worker(keep_alive):
        connection = None
        while not stop.is_set():
            started, error, answer = time.monotonic(), None, {}
            try:
                connection = connection or http.client.HTTPConnection(sys.argv[2], timeout=2)
                connection.request("POST", "/v1/decisions", QUESTION, {} if keep_alive else {"Connection": "close"})
                response = connection.getresponse()
                answer = json.loads(response.read())
                if response.status != 200 or answer["outcome"] != "accept":
                    error = f"status {response.status}"
            except (OSError, http.client.HTTPException, ValueError) as problem:
                error = type(problem).__name__
            if error or not keep_alive:
                connection.close()
                connection = None
            with lock:
                seen["requests"] += 1
                seen["slowest_ms"] = max(seen["slowest_ms"], round((time.monotonic() - started) * 1000))
                if error:
                    seen["failed"] += 1
                    seen["errors"][error] += 1
                else:
                    seen["route"][answer["route"]] += 1
                    seen["version"][answer["version"]] += 1
            time.sleep(0.04)

    # Half keep their connection, half open a new one for each request: a leaving pod can lose either kind.
    workers = [threading.Thread(target=worker, args=(number % 2 == 0,)) for number in range(8)]
    for thread in workers:
        thread.start()
    sys.stdin.read()
    stop.set()
    for thread in workers:
        thread.join()
    print(json.dumps(seen))


if __name__ == "__main__":
    {"serve": serve, "jobs": jobs, "migrate": migrate, "database": database, "lambda": lambda_client, "load": load, "sleep": lambda: time.sleep(86400)}[sys.argv[1]]()
