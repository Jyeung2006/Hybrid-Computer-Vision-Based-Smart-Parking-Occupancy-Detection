"""Refresh only the reviewed app files in an existing upload package; create a delta ZIP.

Never replace .env, Compose settings, source recordings, models, presets, or runs.
The package manifest is refreshed; independent verification follows this step.
"""
from datetime import datetime, timezone
import json
from pathlib import Path
import shutil
import sys
import zipfile

ROOT=Path(__file__).resolve().parents[1]
sys.path.insert(0,str(ROOT/'src'))
from parking_probe.admin_review import AdminReviewStore, IDS, digest


def main():
    package=ROOT/'spotlens'
    if not (package/'package-manifest.json').is_file():
        raise SystemExit('Expected the existing spotlens package. Use package_spotlens.py for a new one.')
    if not (ROOT/'apps/parking_web/build/web/main.dart.js').is_file():
        raise SystemExit('Build Flutter web first.')
    admin=AdminReviewStore(ROOT)
    if any(not admin.recording(key)['media_ready'] for key in IDS):
        raise SystemExit('Prepare compatible review media for all five recordings first.')
    changed=set()
    def copy(source,dest=None):
        target=package/(dest or source)
        target.parent.mkdir(parents=True,exist_ok=True)
        if not target.is_file() or digest(ROOT/source)!=digest(target):
            shutil.copy2(ROOT/source,target);changed.add(target.relative_to(package).as_posix())
    for file in ['src/parking_probe/web_server.py','src/parking_probe/admin_review.py','README.md','PROJECT_DOCUMENTATION.md']:
        copy(file)
    for source,dest in [('scripts/spotlens/serve.py','serve.py'),
                        ('scripts/spotlens/deploy/nginx-adminbeta.conf','deploy/nginx-adminbeta.conf'),
                        ('scripts/prepare_admin_media.py','tools/prepare_admin_media.py')]:copy(source,dest)
    for folder,dest in [('apps/parking_web/lib','apps/parking_web/lib'),
                        ('apps/parking_web/test','apps/parking_web/test'),
                        ('apps/parking_web/web','apps/parking_web/web'),
                        ('apps/parking_web/build/web','public'),('data/adminbeta','data/adminbeta')]:
        for source in sorted((ROOT/folder).rglob('*')):
            if source.is_file():copy(source.relative_to(ROOT).as_posix(),(Path(dest)/source.relative_to(ROOT/folder)).as_posix())
    for file in ['pubspec.yaml','pubspec.lock']:copy('apps/parking_web/'+file)
    manifest=json.loads((package/'package-manifest.json').read_text())
    # Verify files outside this update were not altered or silently removed.
    for row in manifest['files']:
        if row['path'] in changed:continue
        path=package/row['path']
        if not path.is_file() or digest(path)!=row['sha256']:
            raise RuntimeError('Unrelated package file changed: '+row['path'])
    manifest['adminbeta_updated_at']=datetime.now(timezone.utc).isoformat()
    manifest['adminbeta']={'source_ids':list(IDS),'media_manifest':'data/adminbeta/manifest.json','live_availability':False}
    rows={row['path']:row for row in manifest['files']}
    for relative in changed:
        path=package/relative;rows[relative]={'path':relative,'bytes':path.stat().st_size,'sha256':digest(path)}
    manifest['files']=sorted(rows.values(),key=lambda r:r['path'])
    manifest['total_bytes']=sum(r['bytes'] for r in manifest['files'])
    (package/'package-manifest.json').write_text(json.dumps(manifest,indent=2)+'\n',encoding='utf-8')
    # Always include the complete frontend and the complete set of update inputs,
    # even when this script is rerun after a documentation-only final correction.
    files={r['path'] for r in manifest['files'] if r['path'].startswith(('public/','data/adminbeta/','apps/parking_web/'))}
    files.update(['src/parking_probe/web_server.py','src/parking_probe/admin_review.py','serve.py',
                  'deploy/nginx-adminbeta.conf','tools/prepare_admin_media.py','README.md','PROJECT_DOCUMENTATION.md','package-manifest.json'])
    archive=ROOT/'spotlens-adminbeta-update.zip'
    with zipfile.ZipFile(archive,'w',compression=zipfile.ZIP_DEFLATED,compresslevel=6) as z:
        for relative in sorted(files):z.write(package/relative,relative)
    report={'archive':str(archive),'archive_bytes':archive.stat().st_size,'archive_sha256':digest(archive),
            'files_in_update':len(files),'updated_files':sorted(changed),'package_files':len(manifest['files']),
            'preserved':'Existing .env, Compose, source videos, models, presets and runs were not overwritten.'}
    out=ROOT/'runs/verification/adminbeta-20261102';out.mkdir(parents=True,exist_ok=True)
    (out/'package-update.json').write_text(json.dumps(report,indent=2),encoding='utf-8')
    print(json.dumps(report,indent=2))


if __name__=='__main__':main()
