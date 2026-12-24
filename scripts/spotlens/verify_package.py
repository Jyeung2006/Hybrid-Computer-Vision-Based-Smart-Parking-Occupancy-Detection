"""Verify bundled inputs and the website/API without external downloads."""
import argparse
import hashlib
import json
from pathlib import Path
import sys
import threading
import time
from urllib.request import Request, urlopen

ROOT = Path(__file__).resolve().parent
sys.path.insert(0, str(ROOT / 'src'))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--replay', action='store_true', help='Also publish a real CHAD frame.')
    args = parser.parse_args()
    started = time.perf_counter()
    manifest = json.loads((ROOT / 'package-manifest.json').read_text())
    for item in manifest['files']:
        p = (ROOT / item['path']).resolve()
        if not p.is_relative_to(ROOT) or not p.is_file() or p.stat().st_size != item['bytes']:
            raise RuntimeError(f'Missing/changed input: {item["path"]}')
        h = hashlib.sha256()
        with p.open('rb') as f:
            for block in iter(lambda: f.read(1024 * 1024), b''):
                h.update(block)
        if h.hexdigest() != item['sha256']:
            raise RuntimeError(f'Hash changed: {item["path"]}')
    import cv2
    import requests
    from parking_probe.catalog import CLIPS, PROJECT_ROOT
    from parking_probe.areas import OVERHEAD
    from parking_probe.config import Config
    from parking_probe.vision import Analyzer
    from parking_probe.vehicle import VehicleDetector
    from parking_probe.yolo import YOLODetector
    import serve
    assert PROJECT_ROOT == ROOT, 'Imports escaped the packaged backend.'
    videos = []
    for clip in (*CLIPS, OVERHEAD):
        path = ROOT / 'data' / ('other-parking' if clip == OVERHEAD else 'chad') / clip.member
        cap = cv2.VideoCapture(str(path))
        try:
            ok, frame = cap.read()
            assert ok and frame is not None, f'Cannot decode {clip.member}'
            videos.append({'recording': clip.id, 'first_frame_shape': list(frame.shape)})
        finally:
            cap.release()
    for cache in manifest['prepared_caches']:
        config = Config(ROOT / cache / 'config.json')
        for slot in config.data['slots']:
            for name in [slot.get('reference_image'), *slot.get('vehicle_empty_reference_images', [])]:
                if name:
                    assert config.resolve(name).is_relative_to(ROOT)
                    assert config.resolve(name).is_file()
        Analyzer(config)
    VehicleDetector()
    YOLODetector()
    serve.DeploymentHandler.log_message = lambda *args: None
    server = serve.make_server(port=0, root=ROOT)
    worker = threading.Thread(target=server.serve_forever, daemon=True)
    worker.start()
    base = f'http://127.0.0.1:{server.server_port}'

    def get(path):
        with urlopen(base + path, timeout=10) as response:
            return json.load(response)

    try:
        with urlopen(base + '/', timeout=10) as response:
            assert response.status == 200 and b'<html' in response.read().lower()
        snapshots = {}
        for clip in CLIPS:
            data = get('/api/occupancy?chad=' + clip.id)
            assert data['live_availability'] is False
            for area in data['areas']:
                assert area['has_sample'], f'Missing saved result: {area["id"]}/{clip.id}'
                assert sum(area[s] for s in ('occupied', 'vacant', 'uncertain', 'unknown')) == area['capacity']
                for state in ('occupied', 'vacant', 'uncertain', 'unknown'):
                    assert area[state] == sum(b['state'] == state for b in area['bays'])
            snapshots[clip.id] = data['totals']
        replay = get('/api/replay')
        assert replay['simulation'] is True and replay['live_availability'] is False
        first_frame_seconds = None
        if args.replay:
            # Cached recordings/models must be sufficient; no network fallback.
            original_request = requests.Session.request
            requests.Session.request = lambda *a, **kw: (_ for _ in ()).throw(RuntimeError('Network disabled during verification'))
            try:
                t = time.perf_counter()
                with urlopen(Request(base + '/api/replay/start', data=b'{"source_id":"chad-1"}',
                    headers={'Content-Type': 'application/json', 'X-Parking-Client': 'web'}, method='POST')) as response:
                    assert response.status == 202
                while time.perf_counter() - t < 120:
                    replay = get('/api/replay')
                    if replay['metrics']['published_frames']:
                        first_frame_seconds = round(time.perf_counter() - t, 3)
                        break
                    if replay['status'] == 'failed':
                        raise RuntimeError(replay['message'])
                    time.sleep(.25)
                assert first_frame_seconds is not None, 'No first-frame publication within 120 seconds.'
                assert replay['capacity'] == len(replay['bays']) == 9
                assert sum(replay['counts'].values()) == 9
                assert replay['live_availability'] is False
            finally:
                server.replay_job.halt()
                if server.replay_job.worker:
                    server.replay_job.worker.join(timeout=30)
                requests.Session.request = original_request
        results = {'verified_files': len(manifest['files']), 'videos': videos,
            'models_loaded': ['MobileNet-SSD', 'YOLOv8s COCO', 'YOLOv8s aerial'],
            'saved_home_counts': snapshots, 'replay_first_frame_seconds': first_frame_seconds,
            'live_availability': False, 'elapsed_seconds': round(time.perf_counter() - started, 3)}
        (ROOT / 'verification-results.json').write_text(json.dumps(results, indent=2) + '\n')
        print(json.dumps(results, indent=2))
    finally:
        server.replay_job.stop.set()
        server.analysis_job.stop.set()
        server.shutdown()
        server.server_close()
        worker.join(timeout=5)


if __name__ == '__main__':
    main()
