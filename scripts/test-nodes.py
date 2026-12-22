"""Offline protocol check. Usage: python scripts/test-nodes.py /path/to/xray /path/to/openssl"""
import hashlib, http.server, json, os, socket, ssl, subprocess, sys, tempfile, threading, time, uuid
from pathlib import Path
xray, openssl = [str(Path(s).resolve()) for s in sys.argv[1:]]
root = Path(__file__).resolve().parents[1]
class Origin(http.server.BaseHTTPRequestHandler):
    def log_message(self, *args): pass
    def do_GET(self):
        self.send_response(204 if self.path == '/generate_204' else 404)
        self.end_headers()

def serve(server):
    threading.Thread(target=server.serve_forever, daemon=True).start()
    return server.server_port

def port(kind=socket.SOCK_STREAM):
    with socket.socket(socket.AF_INET,kind) as s:
        s.bind(('127.0.0.1',0))
        return s.getsockname()[1]

with tempfile.TemporaryDirectory() as temp:
    tmp = Path(temp)
    key, cert = tmp/'key.pem', tmp/'cert.pem'
    subprocess.run([openssl,'req','-x509','-newkey','ec','-pkeyopt','ec_paramgen_curve:prime256v1','-nodes','-days','1',
        '-subj','/CN=cover.test','-addext','subjectAltName=DNS:cover.test','-keyout',key,'-out',cert],
        check=True, capture_output=True)
    pin = hashlib.sha256(ssl.PEM_cert_to_DER_cert(cert.read_text())).hexdigest()
    ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    ctx.minimum_version=ssl.TLSVersion.TLSv1_3
    ctx.set_alpn_protocols(['h2','http/1.1'])
    ctx.load_cert_chain(cert,key)
    cover = http.server.ThreadingHTTPServer(('127.0.0.1',0),Origin)
    cover.socket = ctx.wrap_socket(cover.socket,server_side=True)
    coverport = serve(cover)
    origin = http.server.ThreadingHTTPServer(('127.0.0.1',0),Origin)
    originport = serve(origin)
    keys = subprocess.check_output([xray,'x25519'], text=True).splitlines()
    private, public = [s.split(':',1)[1].strip() for s in keys[:2]]
    inbounds, tests = [], []
    for flow in ('','xtls-rprx-vision'):
        user, p = str(uuid.uuid4()),port()
        settings={'clients':[{'id':user,'flow':flow}],'decryption':'none'}
        stream={'network':'tcp','security':'reality','realitySettings':{'target':f'127.0.0.1:{coverport}',
            'serverNames':['cover.test'],'privateKey':private,'shortIds':['a1b2c3d4']}}
        inbounds.append(dict(listen='127.0.0.1',port=p,protocol='vless',settings=settings,streamSettings=stream))
        link=f'vless://{user}@127.0.0.1:{p}?type=tcp&security=reality&encryption=none&pbk={public}&sni=cover.test&fp=chrome&sid=a1b2c3d4&spx=%2F&flow={flow}'
        tests.append(dict(mode='vless',url=link,name=flow or 'REALITY',ok=True))
    tests.append(dict(mode='vless',url=link.replace(user,str(uuid.uuid4())),name='wrong-id',ok=False))
    auth, p = uuid.uuid4().hex,port(socket.SOCK_DGRAM)
    stream={'network':'hysteria','security':'tls','tlsSettings':{'alpn':['h3'],'certificates':[{'certificateFile':str(cert),'keyFile':str(key)}]},'hysteriaSettings':{'version':2}}
    inbounds.append(dict(listen='127.0.0.1',port=p,protocol='hysteria',settings={'version':2,'clients':[{'auth':auth}]},streamSettings=stream))
    link=f'hy2://{auth}@127.0.0.1:{p}?sni=cover.test&pinSHA256={pin}'
    tests.extend([dict(mode='hy2',url=link,name='Hysteria 2',ok=True),
                  dict(mode='hy2',url=link.replace(auth,'invalid'),name='wrong-auth',ok=False),
                  dict(mode='hy2',url=link.replace(pin,'01'*32),name='wrong-cert',ok=False)])
    config = dict(log={'loglevel':'warning'},inbounds=inbounds,outbounds=[{'protocol':'freedom','settings':{'redirect':f'127.0.0.1:{originport}'}}])
    path=tmp/'local.json'
    path.write_text(json.dumps(config))
    with (tmp/'xray.log').open('wb') as log:
        server = subprocess.Popen([xray,'run','-c',path],cwd=tmp,stdout=log,stderr=subprocess.STDOUT)
        try:
            time.sleep(1)
            if server.poll() is not None:
                print((tmp/'xray.log').read_text(errors='replace')[-700:])
                raise RuntimeError('local server startup failed')
            res=subprocess.run(['cargo','test','--locked','--offline','--test','harmony_nodes','--','--ignored','--nocapture'],
                cwd=root/'native/vendor/hpp',env=dict(os.environ,HGHUB_TEST_FIXTURES=json.dumps(tests)),timeout=180)
            if res.returncode:
                print((tmp/'xray.log').read_text(errors='replace')[-550:])
            sys.exit(res.returncode)
        finally:
            server.terminate()
            server.wait(timeout=5)
            origin.shutdown()
            cover.shutdown()
