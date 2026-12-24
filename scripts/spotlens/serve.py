"""Serve a packaged Spotlens site and its same-origin Python API."""
import argparse
import base64
from functools import partial
import hmac
from http.server import ThreadingHTTPServer
import os
from pathlib import Path
import sys
from urllib.parse import urlsplit

ROOT = Path(__file__).resolve().parent
sys.path.insert(0, str(ROOT / 'src'))

from parking_probe.web_server import AnalysisJob, ParkingHandler, ResultStore
from parking_probe.replay_service import ReplayJob


def parse_origins(value):
    origins = set()
    for item in value.split(','):
        item = item.strip().rstrip('/')
        parts = urlsplit(item)
        if (parts.scheme not in ('http', 'https') or not parts.netloc or parts.path
                or parts.query or parts.fragment or parts.username or parts.password):
            raise ValueError('SPOTLENS_ORIGINS must contain comma-separated http(s) origins.')
        origins.add(item)
    return origins


class DeploymentHandler(ParkingHandler):
    def _local_request(self):
        return self.headers.get('Host') in self.server.allowed_hosts

    def _same_origin_request(self):
        origin = self.headers.get('Origin')
        return origin is None or (origin in self.server.allowed_origins
            and urlsplit(origin).netloc == self.headers.get('Host'))

    def _authorized(self):
        token = self.server.basic_token
        if token is None:
            return True
        supplied = self.headers.get('Authorization', '')
        if hmac.compare_digest(supplied.encode('utf-8'), ('Basic ' + token).encode('utf-8')):
            return True
        self.send_response(401)
        self.send_header('WWW-Authenticate', 'Basic realm="Spotlens"')
        self.send_header('Content-Length', '0')
        self.end_headers()
        return False

    def do_GET(self):
        if self._authorized():
            super().do_GET()

    def do_POST(self):
        if self._authorized():
            super().do_POST()

    def do_HEAD(self):
        if self._authorized():
            super().do_HEAD()


def make_server(host='127.0.0.1', port=8765, origins=None, root=ROOT, username='', password=''):
    if bool(username) != bool(password):
        raise ValueError('Set both SPOTLENS_USER and SPOTLENS_PASSWORD, or neither.')
    root = Path(root)
    if not (root / 'public/index.html').is_file():
        raise ValueError('Missing built website: public/index.html')
    store, job, replay = ResultStore(root), AnalysisJob(root), ReplayJob(root)
    server = ThreadingHTTPServer((host, port), partial(DeploymentHandler,
        store=store, job=job, replay=replay, web_root=root / 'public'))
    server.allowed_origins = origins or {
        f'http://localhost:{server.server_port}', f'http://127.0.0.1:{server.server_port}'}
    server.allowed_hosts = {urlsplit(origin).netloc for origin in server.allowed_origins}
    server.basic_token = (base64.b64encode(f'{username}:{password}'.encode()).decode()
                          if username else None)
    server.analysis_job, server.replay_job = job, replay
    return server


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--host', default=os.environ.get('SPOTLENS_HOST', '127.0.0.1'))
    parser.add_argument('--port', type=int, default=int(os.environ.get('PORT', '8765')))
    args = parser.parse_args()
    value = os.environ.get('SPOTLENS_ORIGINS')
    if args.host not in ('127.0.0.1', 'localhost', '::1') and not value:
        parser.error('Set SPOTLENS_ORIGINS to the website origin before binding externally.')
    origins = parse_origins(value) if value else None
    server = make_server(args.host, args.port, origins,
        username=os.environ.get('SPOTLENS_USER', ''), password=os.environ.get('SPOTLENS_PASSWORD', ''))
    print(f'Spotlens is ready on {args.host}:{server.server_port}. Open a configured origin.', flush=True)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        server.analysis_job.stop.set()
        server.replay_job.stop.set()
        server.server_close()


if __name__ == '__main__':
    main()
