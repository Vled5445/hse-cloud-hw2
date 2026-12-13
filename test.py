import tempfile,subprocess,os,sys,time,urllib.request,threading,http.server,socket
batches=[]
class Fake(http.server.BaseHTTPRequestHandler):
    def do_POST(self):
        data=self.rfile.read(int(self.headers["Content-Length"]))
        if self.server.online:
            batches.append((time.monotonic(),data))
        self.send_response(200 if self.server.online else 503)
        self.end_headers()
db=http.server.HTTPServer(("127.0.0.1",0),Fake)
db.online=False
threading.Thread(target=db.serve_forever,daemon=True).start()
with socket.socket() as sock:
    sock.bind(("127.0.0.1",0))
    port=sock.getsockname()[1]
url=f"http://127.0.0.1:{port}/"
with tempfile.TemporaryDirectory() as path:
    def start():
        global p
        p=subprocess.Popen([sys.executable,"broker.py"],env=dict(os.environ,BIND="127.0.0.1",BUFFER=path,PORT=str(port),DB=f"http://127.0.0.1:{db.server_port}/"),stderr=subprocess.DEVNULL)
        for i in range(40):
            try:
                if urllib.request.urlopen(url+"healthcheck").status==200:return
            except OSError:time.sleep(.1)
        raise RuntimeError
    def send():
        assert urllib.request.urlopen(url+"write_log",b'{"a":1,"b":"test"}').status==200
    try:
        start()
        for i in range(12):send()
        time.sleep(1.3)
        assert any(x.endswith(".batch") for x in os.listdir(path))
        p.kill();p.wait()
        db.online=True
        start()
        time.sleep(1.3)
        assert batches[0][1].count(b"\n")==12
        send()
        p.terminate();p.wait(8)
        assert len(batches)==2 and batches[1][0]-batches[0][0]>=1 and not os.listdir(path)
        print("PASS: 503, restart, 12 rows, spacing, graceful shutdown")
    finally:
        if p.poll() is None:p.kill();p.wait()

