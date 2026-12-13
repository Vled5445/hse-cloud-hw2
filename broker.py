import http.server as http
import json, os, pathlib, signal, socket, threading, time, urllib.request, urllib.parse
root = pathlib.Path(os.getenv("BUFFER", "/var/lib/logbroker"))
root.mkdir(exist_ok=True, parents=True)
lock = threading.Lock()
stop = threading.Event()
active = root / "active"
node = socket.gethostname()
db = os.getenv("DB", "http://10.72.1.10:8123/")

def sql(query, data=b""):
    with urllib.request.urlopen(db+"?wait_end_of_query=1&"+urllib.parse.urlencode({"query":query}),data,timeout=10) as r:
        result = r.read()
        if r.status != 200 or r.headers.get("X-ClickHouse-Exception-Code"):
            raise IOError("insert failed")
        return result

def syncdir():
    fd = os.open(root, os.O_RDONLY)
    try: os.fsync(fd)
    finally: os.close(fd)

def append(row):
    if not isinstance(row,dict) or type(row.get("a")) is not int or not -2**31 <= row["a"] < 2**31 or not isinstance(row.get("b"),str):
        raise ValueError
    data = json.dumps(dict(a=row["a"],b=row["b"])).encode()+b"\n"
    with lock, active.open("ab") as f:
        f.write(data)
        f.flush()
        os.fsync(f.fileno())
        syncdir()

def flush():
    with lock:
        if active.exists():
            active.rename(root / (str(time.time_ns())+".batch"))
            syncdir()
    files = sorted(root.glob("*.batch"))
    if not files: return
    data = b"".join(f.read_bytes() for f in files)
    sql("INSERT INTO default.kek FORMAT JSONEachRow", data)
    print(time.time(),node,"INSERT",data.count(b"\n"),flush=True)
    for f in files: f.unlink()
    syncdir()

def worker():
    while True:
        closing = stop.wait(1)
        if closing: time.sleep(1)
        try: flush()
        except Exception as e: print("retained",str(e),flush=True)
        if closing: return

class Handler(http.BaseHTTPRequestHandler):
    def reply(self,code,data):
        self.send_response(code)
        self.send_header("Content-Length",str(len(data)))
        self.end_headers()
        self.wfile.write(data)
    def do_GET(self):
        if self.path == "/healthcheck": return self.reply(200,node.encode())
        if self.path != "/show_create_table": return self.send_error(404)
        try: self.reply(200,sql("SHOW CREATE TABLE default.kek"))
        except Exception: self.send_error(503)
    def do_POST(self):
        if self.path != "/write_log": return self.send_error(404)
        try:
            self.connection.settimeout(5)
            n=int(self.headers.get("Content-Length","0"))
            if not 0<n<=65536: return self.send_error(413)
            append(json.loads(self.rfile.read(n)))
        except (ValueError,TypeError): return self.send_error(400)
        except OSError: return self.send_error(503)
        self.reply(200,(node+"\n").encode())

if __name__ == "__main__":
    class Server(http.ThreadingHTTPServer):
        daemon_threads=False
    server=Server((os.getenv("BIND","0.0.0.0"),int(os.getenv("PORT","8080"))),Handler)
    def shutdown(*args): threading.Thread(target=server.shutdown).start()
    signal.signal(signal.SIGTERM,shutdown)
    thread=threading.Thread(target=worker)
    thread.start()
    try: server.serve_forever()
    finally:
        server.server_close()
        stop.set()
        thread.join()

