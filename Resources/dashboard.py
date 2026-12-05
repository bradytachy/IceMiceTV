"""Serve the guide and route a selected surface to the native viewer."""
import argparse
import json
import re
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import urlsplit
from xml.etree import ElementTree

ROOT = Path(__file__).resolve().parent
ASSETS = {'/': ('web/index.html', 'text/html'), '/style.css': ('web/style.css','text/css'),
          '/mascot.png': ('web/mascot.png','image/png'),
          '/app.js': ('web/app.js','application/javascript'), '/catalog.js': ('data/catalog.js','application/javascript')}

class Dashboard(BaseHTTPRequestHandler):
    def do_POST(self):
        match = re.fullmatch(r'/screen/([12])/([1-9][0-9]{0,8})',self.path)
        if not match or not getattr(self.server,'mac_viewer',False):
            self.send_error(404)
            return
        if self.headers.get('Origin') != 'http://' + self.headers.get('Host','') or self.headers.get('X-IceMiceTV') != 'tune':
            self.send_error(403)
            return
        pane, sid = match.groups()
        if int(sid) not in self.server.surface_ids:
            self.send_error(404)
            return
        print(f'TUNE {pane} {sid}',flush=True)
        self.send_response(204)
        self.end_headers()

    def do_GET(self):
        if self.path == '/viewer.json':
            self.send_response(200)
            self.send_header('Content-Type','application/json')
            self.send_header('Cache-Control','no-store')
            self.end_headers()
            self.wfile.write(json.dumps({'mac':getattr(self.server,'mac_viewer',False)}).encode())
            return
        path = urlsplit(self.path).path
        if path == '/xmltv':
            listing = ElementTree.Element('tv', {'generator-info-name': 'IceMiceTV'})
            for surface in json.loads((ROOT/'surfaces.json').read_text()):
                channel = ElementTree.SubElement(listing, 'channel', id=str(surface['id']))
                ElementTree.SubElement(channel, 'display-name').text = surface['label']
            data = ElementTree.tostring(listing, encoding='utf-8', xml_declaration=True)
            content_type = 'application/xml'
        else:
            asset = ASSETS.get(path)
            if not asset:
                self.send_error(404)
                return
            data = (ROOT/asset[0]).read_bytes()
            content_type = asset[1]
        self.send_response(200)
        self.send_header('Content-Type', content_type if content_type == 'image/png' else content_type + '; charset=utf-8')
        self.send_header('Content-Length',str(len(data)))
        self.send_header('X-Content-Type-Options','nosniff')
        self.end_headers()
        self.wfile.write(data)

if __name__ == '__main__':
    parser = argparse.ArgumentParser()
    parser.add_argument('--lan', action='store_true', help='Share the read-only guide on your home network')
    parser.add_argument('--mac-viewer',action='store_true',help=argparse.SUPPRESS)
    parser.add_argument('--port', type=int, default=8741)
    args = parser.parse_args()
    with ThreadingHTTPServer(('0.0.0.0' if args.lan else '127.0.0.1', args.port), Dashboard) as server:
        server.mac_viewer = args.mac_viewer
        if args.mac_viewer:
            server.surface_ids = {s['id'] for s in json.loads((ROOT/'surfaces.json').read_text())}
        print(f'Dashboard on port {server.server_port}', flush=True)
        server.serve_forever()
