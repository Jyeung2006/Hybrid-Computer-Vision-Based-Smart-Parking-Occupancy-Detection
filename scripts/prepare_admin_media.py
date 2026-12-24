"""Prepare browser review copies; source videos and detector evidence are immutable.

Requires FFmpeg with libx264 (pass --ffmpeg PATH). Only this offline packaging
step needs FFmpeg; the deployed HTTP service does not transcode during viewing.
"""
import argparse
import json
from pathlib import Path
import shutil
import subprocess
import sys
import time

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / 'src'))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--ffmpeg', default=shutil.which('ffmpeg'))
    parser.add_argument('--only', choices=['chad-1', 'chad-2', 'chad-3', 'chad-4', 'overhead-1'])
    args = parser.parse_args()
    if not args.ffmpeg:
        parser.error('Pass --ffmpeg with an FFmpeg executable supporting libx264.')
    import cv2
    from parking_probe.admin_review import IDS, MEDIA_VERSION, digest, recipe_name
    from parking_probe.areas import VIEWS
    from parking_probe.registration import FrameRegistration
    from parking_probe.sources import SourceError
    folder = ROOT / 'data/adminbeta'
    folder.mkdir(parents=True, exist_ok=True)
    manifest_path = folder / 'manifest.json'
    manifest = json.loads(manifest_path.read_text()) if manifest_path.exists() else {'recordings': {}}
    for key in [args.only] if args.only else IDS:
        start = time.monotonic()
        view = VIEWS[key]
        recipe_path = ROOT / 'presets' / recipe_name(key)
        recipe = json.loads(recipe_path.read_text(encoding='utf-8'))
        width, height = recipe.get('analysis_resolution', recipe['source_resolution'])
        signature = {'version': MEDIA_VERSION, 'source_sha256': view.clip.sha256, 'preset_sha256': digest(recipe_path)}
        output = folder / f'{key}.mp4'
        saved = manifest['recordings'].get(key, {})
        if (all(saved.get(k) == v for k, v in signature.items()) and output.is_file()
                and saved.get('sha256') == digest(output)):
            print(f'{key}: compatible cached review video', flush=True)
            continue
        if digest(view.path) != view.clip.sha256:
            raise RuntimeError(f'Source hash mismatch: {key}')
        cap = cv2.VideoCapture(str(view.path))
        fps, count = cap.get(cv2.CAP_PROP_FPS), int(cap.get(cv2.CAP_PROP_FRAME_COUNT))
        ok, setup = cap.read()
        if not ok or fps <= 0 or count < 1:
            raise RuntimeError(f'Cannot decode {key}')
        stabilizer = FrameRegistration(setup, recipe['stabilization']) if recipe.get('stabilization') else None
        partial = folder / f'{key}.part.mp4'
        command = [args.ffmpeg, '-hide_banner', '-loglevel', 'error', '-y', '-f', 'rawvideo',
                   '-pix_fmt', 'bgr24', '-s', f'{width}x{height}', '-r', str(fps), '-i', 'pipe:0',
                   '-an', '-c:v', 'libx264', '-preset', 'fast', '-crf', '21', '-pix_fmt', 'yuv420p',
                   '-movflags', '+faststart', str(partial)]
        invalid, done = [], 0
        try:
            with subprocess.Popen(command, stdin=subprocess.PIPE, stderr=subprocess.PIPE) as proc:
                image = setup
                while True:
                    if stabilizer:
                        try:
                            image, _ = stabilizer.apply(image)
                        except (SourceError, cv2.error):
                            invalid.append(done)
                            image = image.copy(); image[:] = 30
                            cv2.putText(image, 'Frame alignment unavailable', (30, 60), cv2.FONT_HERSHEY_SIMPLEX, .8, (255,255,255), 2)
                    if (image.shape[1], image.shape[0]) != (width, height):
                        image = cv2.resize(image, (width, height), interpolation=cv2.INTER_AREA)
                    proc.stdin.write(image.tobytes())
                    done += 1
                    if done % 120 == 0:
                        print(f'{key}: {done}/{count} frames', flush=True)
                    ok, image = cap.read()
                    if not ok:
                        break
                proc.stdin.close(); error = proc.stderr.read().decode(errors='replace')
                if proc.wait() or done != count:
                    raise RuntimeError(f'Incomplete review export: {key}: {error}')
            partial.replace(output)
            manifest['recordings'][key] = {**signature, 'sha256': digest(output), 'bytes': output.stat().st_size,
                'width': width, 'height': height, 'fps': fps, 'frame_count': count, 'invalid_frames': invalid,
                'stabilized': stabilizer is not None, 'codec': 'h264', 'pixel_format': 'yuv420p',
                'preparation_seconds': round(time.monotonic() - start, 3)}
            manifest_path.write_text(json.dumps(manifest, indent=2)+'\n', encoding='utf-8')
            print(f'{key}: ready; {count} frames, {len(invalid)} unavailable, {output.stat().st_size} bytes', flush=True)
        finally:
            cap.release(); partial.unlink(missing_ok=True)


if __name__ == '__main__':
    main()
