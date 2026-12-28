#!/usr/bin/env python3
"""Tiny web panel for vpsos. Token-guarded, binds 0.0.0.0:8080."""
import json, os, subprocess, urllib.parse
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

TOKEN = os.environ["VPSOS_TOKEN"]
VPSOS = "/opt/vpsos/vpsos.sh"
OSES = ["ubuntu", "debian", "kali", "alpine", "fedora", "arch", "windows"]

PAGE = """<!doctype html><meta charset=utf-8><title>vpsos</title>
<style>
body{background:#0b0f14;color:#d7e2ee;font:15px system-ui;margin:0;padding:32px}
h1{font-size:20px;margin:0 0 18px}
select,input,button{background:#131b24;color:#d7e2ee;border:1px solid #26333f;
padding:8px 10px;border-radius:8px;font:inherit}
button{cursor:pointer}button:hover{background:#1b2733}
table{border-collapse:collapse;margin-top:24px;width:100%}
td,th{text-align:left;padding:8px;border-bottom:1px solid #1b2733;font-size:14px}
a{color:#6fb4ff}
pre{background:#0f1620;padding:12px;border-radius:8px;overflow:auto}
</style>
<h1>vpsos</h1>
<form id=f><select name=os>%s</select>
<label><input type=checkbox name=public> public tunnel</label>
<button>launch</button></form><pre id=out></pre>
<table id=t><tbody></tbody></table>
<script>
const T=new URLSearchParams(location.search).get('token');
async function refresh(){const r=await fetch('/api/list?token='+T);const d=await r.json();
document.querySelector('#t tbody').innerHTML=d.map(i=>
`<tr><td>${i.name}</td><td>${i.os}</td><td>${i.state}</td>
<td><a href="${i.url}" target=_blank>${i.url||'-'}</a></td>
<td>${i.user} / ${i.pass}</td>
<td><button onclick="act('stop','${i.name}')">stop</button>
<button onclick="act('rm','${i.name}')">delete</button></td></tr>`).join('');}
async function act(a,n){await fetch('/api/action?token='+T,{method:'POST',
body:JSON.stringify({action:a,name:n})});refresh();}
document.getElementById('f').onsubmit=async e=>{e.preventDefault();
const fd=new FormData(e.target);
document.getElementById('out').textContent='launching...';
const r=await fetch('/api/create?token='+T,{method:'POST',body:JSON.stringify(
{os:fd.get('os'),public:fd.get('public')==='on'})});
document.getElementById('out').textContent=JSON.stringify(await r.json(),null,2);refresh();};
refresh();setInterval(refresh,5000);
</script>""" % "".join(f"<option>{o}</option>" for o in OSES)


def sh(args):
    return subprocess.run(args, capture_output=True, text=True, timeout=900).stdout


class H(BaseHTTPRequestHandler):
    def log_message(self, *a): pass

    def _send(self, code, body, ctype="application/json"):
        b = body.encode()
        self.send_response(code); self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(b))); self.end_headers()
        self.wfile.write(b)

    def _ok(self):
        q = urllib.parse.parse_qs(urllib.parse.urlparse(self.path).query)
        return q.get("token", [""])[0] == TOKEN

    def do_GET(self):
        if self.path.startswith("/api/list"):
            if not self._ok(): return self._send(403, "{}")
            out = []
            for n in sorted(os.listdir("/opt/vpsos/instances")):
                d = f"/opt/vpsos/instances/{n}"
                m = json.load(open(f"{d}/meta.json"))
                state = sh(["docker", "inspect", "-f", "{{.State.Status}}", f"vpsos-{n}"]).strip() or "gone"
                acc = {}
                try:
                    for line in open(f"{d}/access.txt"):
                        k, _, v = line.partition(":")
                        acc[k.strip()] = v.strip()
                except OSError:
                    pass
                out.append({"name": n, "os": m["os"], "state": state,
                            "url": m.get("public") or f"http://127.0.0.1:{m['port']}",
                            "user": acc.get("user", "admin"), "pass": acc.get("pass", "")})
            return self._send(200, json.dumps(out))
        self._send(200, PAGE, "text/html")

    def do_POST(self):
        if not self._ok(): return self._send(403, "{}")
        body = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        if self.path.startswith("/api/create"):
            args = ["sudo", VPSOS, "start", "--os", body["os"], "--json"]
            if body.get("public"): args.append("--public")
            r = subprocess.run(args, capture_output=True, text=True, timeout=900)
            return self._send(200 if r.returncode == 0 else 500,
                              json.dumps({"ok": r.returncode == 0,
                                          "out": r.stdout.strip() or r.stderr.strip()[-800:]}))
        if self.path.startswith("/api/action"):
            sh(["sudo", VPSOS, body["action"], body["name"]])
            return self._send(200, '{"ok":true}')
        self._send(404, "{}")


ThreadingHTTPServer(("0.0.0.0", 8080), H).serve_forever()