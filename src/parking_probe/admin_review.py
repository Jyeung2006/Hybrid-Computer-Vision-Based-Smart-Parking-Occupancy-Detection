"""Read-only recorded review. GET requests never prepare models or run inference."""
from copy import deepcopy
import hashlib
import json
import math
from pathlib import Path
import re
import threading

from .catalog import CLIPS
from .opencv_first import DECISION_POLICY

RECORDINGS = {c.id: c for c in CLIPS}
# Importing areas would import OpenCV helpers; the registry itself is lightweight.
SOURCE_HASHES = {c.id: c.sha256 for c in CLIPS}
SOURCE_HASHES['overhead-1'] = 'f2d804e9b2e8ff7e0ae9776068a9cbc8126b6bce2e09ef6f56d3ad9c8fe84069'
IDS = (*RECORDINGS, 'overhead-1')
STATES = ('occupied', 'vacant', 'uncertain', 'unknown')
MEDIA_VERSION = 1


def recipe_name(recording):
    return 'overhead-all-bays.json' if recording == 'overhead-1' else 'chad-camera-1-expanded.json'


def digest(path):
    h = hashlib.sha256()
    with Path(path).open('rb') as handle:
        for block in iter(lambda: handle.read(1024 * 1024), b''):
            h.update(block)
    return h.hexdigest()


def finite(value):
    return type(value) in (float, int) and math.isfinite(value)


class AdminReviewStore:
    def __init__(self, root):
        self.root = Path(root).resolve()
        self.lock = threading.RLock()
        self.cache = {}

    def inventory(self, recording):
        if recording not in IDS:
            raise KeyError('Unsupported recording')
        path = self.root / 'presets' / recipe_name(recording)
        recipe = json.loads(path.read_text(encoding='utf-8'))
        slots = recipe['slots']
        if len({s['bay_id'] for s in slots}) != len(slots):
            raise ValueError('Duplicate mapped bay')
        width, height = recipe.get('analysis_resolution', recipe.get('source_resolution', [1280, 720]))
        return path, slots, width, height

    def media(self, recording):
        recipe, _, width, height = self.inventory(recording)
        folder = (self.root / 'data/adminbeta').resolve()
        try:
            info = json.loads((folder / 'manifest.json').read_text(encoding='utf-8'))['recordings'][recording]
            path = (folder / f'{recording}.mp4').resolve()
            # Never allow a manifest or symlink to expose arbitrary filesystem paths.
            if (not folder.is_relative_to(self.root / 'data') or not path.is_relative_to(folder)
                    or info['version'] != MEDIA_VERSION or info['source_sha256'] != SOURCE_HASHES[recording]
                    or info['preset_sha256'] != digest(recipe)
                    or info['width'] != width or info['height'] != height
                    or type(info['bytes']) is not int or info['bytes'] <= 0
                    or not finite(info['fps']) or info['fps'] <= 0
                    or type(info['frame_count']) is not int or info['frame_count'] <= 0
                    or not re.fullmatch(r'[a-f0-9]{64}', info['sha256'])
                    or not path.is_file() or path.stat().st_size != info['bytes']
                    or any(type(i) is not int or not 0 <= i < info['frame_count'] for i in info['invalid_frames'])):
                raise ValueError('Incompatible review media')
            return path, info
        except (OSError, ValueError, KeyError, TypeError):
            return None, None

    def recording(self, recording):
        _, slots, width, height = self.inventory(recording)
        _, media = self.media(recording)
        return {
            'id': recording,
            'name': 'Overhead · Recording 1' if recording == 'overhead-1' else f'CHAD · Camera 1 · Recording {recording[-1]}',
            'capacity': len(slots), 'width': width, 'height': height,
            'media_ready': media is not None,
            'media_url': f'/api/adminbeta/recordings/{recording}/video',
            'fps': media['fps'] if media else None,
            'duration_seconds': media['frame_count'] / media['fps'] if media else None,
            'invalid_frames': media['invalid_frames'] if media else [],
            'issue': None if media else 'Review video is missing or outdated. Prepare the adminbeta media package.',
        }

    def catalog(self):
        return {'schema_version': 1, 'mode': 'recorded', 'live_availability': False,
                'recordings': [self.recording(key) for key in IDS]}

    def _pairs(self, path, recording):
        stat = path.stat()
        signature = (stat.st_mtime_ns, stat.st_size)
        key = (path, recording)
        cached = self.cache.get(key)
        if cached and cached[0] == signature:
            return cached[1]
        pairs = []
        with path.open(encoding='utf-8') as handle:
            for line in handle:
                if not line.endswith('\n'):
                    break
                try:
                    batch = json.loads(line)
                    for pair in batch.get('recordings', []):
                        if (pair.get('recording_id') == recording
                                and pair.get('final', {}).get('decision_policy') == DECISION_POLICY):
                            pairs.append(pair)
                except (ValueError, TypeError, AttributeError):
                    continue
        if len(self.cache) > 16:
            self.cache.clear()
        self.cache[key] = (signature, pairs)
        return pairs

    def _sample(self, pair, recording, slots):
        ref = pair.get('reference', {})
        seconds = ref.get('video_position_seconds')
        nominal = ref.get('sample_time_seconds')
        if not finite(seconds) or seconds < 0 or not finite(nominal) or nominal < 0:
            raise ValueError('Invalid sample time')
        expected_camera = 'overhead-demo-camera-1' if recording == 'overhead-1' else 'chad-camera-1'
        valid = (pair.get('camera_id') == expected_camera
                 and ref.get('video_id') == recording
                 and ref.get('video_sha256') == SOURCE_HASHES[recording]
                 and ref.get('analysis_status') == 'estimated' and ref.get('stale') is False
                 and not ref.get('error') and (ref.get('alignment') or {}).get('ok') is True)
        frame = ref.get('frame_id')
        valid = valid and isinstance(frame, str) and bool(frame)
        for name in ('mog2', 'vehicle', 'yolo', 'final'):
            branch = pair.get(name)
            if branch and (branch.get('frame_id') != frame or branch.get('video_id') != recording):
                valid = False
        by_bay = {}
        for row in pair.get('rows', []):
            bay = row.get('bay_id')
            if (bay in by_bay or bay not in {s['bay_id'] for s in slots}
                    or row.get('frame_id') != frame or row.get('recording_id') != recording
                    or row.get('final_state') not in STATES):
                valid = False
            by_bay[bay] = row
        if len(by_bay) != len(slots):
            valid = False
        rows = []
        for slot in slots:
            if valid:
                row = deepcopy(by_bay[slot['bay_id']])
                if any(not finite(v) for v in row.values() if type(v) in (float, int)):
                    raise ValueError('Non-finite analysis value')
                for method in ('reference', 'mog2', 'vehicle', 'yolo'):
                    if row.get(f'{method}_state') not in STATES:
                        row[f'{method}_state'] = 'unknown'
            else:
                row = {'bay_id': slot['bay_id'], 'slot_id': slot['id'],
                       **{f'{m}_state': 'unknown' for m in ('reference', 'mog2', 'vehicle', 'yolo', 'final')},
                       'final_reason': 'recorded_sample_unusable', 'final_confirmed_by': None,
                       'final_provisional': False, 'yolo_requested': False}
            rows.append(row)
        return {'frame_id': frame, 'seconds': seconds, 'nominal_seconds': nominal,
                'processed_at': pair.get('final', {}).get('processed_at'),
                'valid': bool(valid), 'rows': rows}

    def timeline(self, recording):
        _, slots, width, height = self.inventory(recording)
        site = 'overhead' if recording == 'overhead-1' else 'chad'
        samples, run_id, issue = [], None, 'No compatible saved analysis. Run new analysis to create results.'
        with self.lock:
            for run in sorted((self.root / 'runs/areas').glob('*'), reverse=True):
                path = run / site / 'history.jsonl'
                if not path.is_file():
                    continue
                try:
                    pairs = self._pairs(path, recording)
                except (OSError, UnicodeError):
                    continue
                if not pairs:
                    continue
                run_id, issue = run.name, None
                try:
                    samples = [self._sample(pair, recording, slots) for pair in pairs]
                    if any(b['seconds'] <= a['seconds'] for a, b in zip(samples, samples[1:])):
                        raise ValueError('Duplicate or out-of-order samples')
                except (KeyError, ValueError, TypeError, AttributeError):
                    samples, issue = [], 'The newest analysis timeline could not be validated.'
                break  # Never silently replace a failed new run with old definite results.
        return {'schema_version': 1, 'mode': 'recorded', 'live_availability': False,
                'recording_id': recording, 'run_id': run_id, 'decision_policy': DECISION_POLICY,
                'sample_interval_seconds': 3.0, 'width': width, 'height': height,
                'polygons': [{'bay_id': s['bay_id'], 'label': s['id'], 'points': s['polygon']} for s in slots],
                'samples': samples, 'issue': issue}
