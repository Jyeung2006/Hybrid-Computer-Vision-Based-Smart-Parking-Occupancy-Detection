import copy
import json
import threading
from urllib.error import HTTPError
from urllib.request import Request, urlopen

import pytest

from parking_probe.admin_review import AdminReviewStore, IDS, SOURCE_HASHES, digest
from parking_probe.opencv_first import DECISION_POLICY
from parking_probe.web_server import make_server


@pytest.fixture
def root(tmp_path):
    (tmp_path / 'presets').mkdir()
    recipe = {'analysis_resolution':[1280,720], 'slots':[
        {'id':'B01','bay_id':'P1','polygon':[[1,1],[40,1],[40,40],[1,40]]},
        {'id':'B02','bay_id':'P2','polygon':[[50,1],[90,1],[90,40],[50,40]]}]}
    for name in ('chad-camera-1-expanded','overhead-all-bays'):
        (tmp_path/'presets'/f'{name}.json').write_text(json.dumps(recipe))
    folder = tmp_path/'data/adminbeta'; folder.mkdir(parents=True)
    (folder/'chad-1.mp4').write_bytes(bytes(range(100)))
    meta = {'version':1,'source_sha256':SOURCE_HASHES['chad-1'],
        'preset_sha256':digest(tmp_path/'presets/chad-camera-1-expanded.json'),
        'width':1280,'height':720,'fps':29.97,'frame_count':899,'invalid_frames':[],
        'sha256':digest(folder/'chad-1.mp4'),'bytes':100}
    (folder/'manifest.json').write_text(json.dumps({'recordings':{'chad-1':meta}}))
    (tmp_path/'public').mkdir();(tmp_path/'public/index.html').write_text('Flutter app')
    return tmp_path


def pair(seconds=0, recording='chad-1'):
    frame = f'{recording}-{seconds}'
    return {'recording_id':recording,'camera_id':'chad-camera-1',
        'reference':{'video_id':recording,'video_sha256':SOURCE_HASHES[recording],
            'frame_id':frame,'sample_time_seconds':seconds,'video_position_seconds':seconds,
            'stale':False,'error':None,'analysis_status':'estimated','alignment':{'ok':True}},
        'final':{'video_id':recording,'frame_id':frame,'decision_policy':DECISION_POLICY,
            'processed_at':'2026-11-02T00:00:00Z'},
        'rows':[{'bay_id':bay,'slot_id':f'B0{i+1}','recording_id':recording,'frame_id':frame,
                 'reference_state':'uncertain','mog2_state':'unknown','vehicle_state':'vacant',
                 'yolo_state':'unknown','yolo_requested':False,'final_state':state,
                 'final_provisional':i==0,'final_confirmed_by':'mobilenet_empty_match','final_reason':'saved'}
                for i,(bay,state) in enumerate([('P1','occupied'),('P2','vacant')])]}


def history(root, pairs, run='20261102', tail=''):
    p=root/'runs/areas'/run/'chad/history.jsonl';p.parent.mkdir(parents=True,exist_ok=True)
    p.write_text(''.join(json.dumps({'recordings':[p]})+'\n' for p in pairs)+tail)
    return p


def test_catalog_and_timeline_are_same_recording_and_preserve_evidence(root):
    history(root,[pair(0),pair(3.003),pair(6.006)],tail='{"recordings":')
    store=AdminReviewStore(root)
    assert [r['id'] for r in store.catalog()['recordings']]==list(IDS)
    assert store.catalog()['recordings'][0]['media_ready']
    result=store.timeline('chad-1')
    assert result['live_availability'] is False and result['run_id']=='20261102'
    assert [s['seconds'] for s in result['samples']]==[0,3.003,6.006]
    assert result['samples'][0]['rows'][0]['final_provisional']
    assert result['samples'][0]['rows'][1]['yolo_requested'] is False
    assert store.timeline('chad-2')['samples']==[]


@pytest.mark.parametrize('damage',['wrong-frame','wrong-video','wrong-hash','alignment','stale','duplicate-bay','missing-bay','bad-state'])
def test_invalid_new_sample_never_replaced_by_old_definite(root,damage):
    history(root,[pair()],run='20261101')
    p=pair(3)
    if damage=='wrong-frame':p['rows'][0]['frame_id']='other'
    if damage=='wrong-video':p['reference']['video_id']='chad-2'
    if damage=='wrong-hash':p['reference']['video_sha256']='bad'
    if damage=='alignment':p['reference']['alignment']['ok']=False
    if damage=='stale':p['reference']['stale']=True
    if damage=='duplicate-bay':p['rows'][1]=copy.deepcopy(p['rows'][0])
    if damage=='missing-bay':p['rows'].pop()
    if damage=='bad-state':p['rows'][0]['final_state']='error'
    history(root,[p])
    result=AdminReviewStore(root).timeline('chad-1')
    assert result['run_id']=='20261102'
    assert not result['samples'][0]['valid']
    assert all(r['final_state']=='unknown' and not r['final_provisional'] for r in result['samples'][0]['rows'])


@pytest.mark.parametrize('times',[[3,0],[0,0]])
def test_duplicate_and_out_of_order_history_rejected(root,times):
    history(root,[pair(t) for t in times])
    data=AdminReviewStore(root).timeline('chad-1')
    assert data['samples']==[] and data['issue']


def test_media_invalidation_and_no_arbitrary_files(root):
    store=AdminReviewStore(root)
    assert store.media('chad-1')[0]
    (root/'presets/chad-camera-1-expanded.json').write_text((root/'presets/chad-camera-1-expanded.json').read_text()+' ')
    assert store.media('chad-1')==(None,None)
    with pytest.raises(KeyError):store.media('../presets')


def test_api_range_head_routes_and_no_inference(root,monkeypatch):
    history(root,[pair()])
    server=make_server(0,root,root/'public')
    monkeypatch.setattr(server.analysis_job,'start',lambda:pytest.fail('GET must not run inference'))
    thread=threading.Thread(target=server.serve_forever,daemon=True);thread.start()
    base=f'http://127.0.0.1:{server.server_port}'
    def get(path,headers=None,method='GET'):
        return urlopen(Request(base+path,headers=headers or {},method=method))
    video='/api/adminbeta/recordings/chad-1/video'
    try:
        assert get('/adminbeta').read()==b'Flutter app'
        assert get('/replay').read()==b'Flutter app'
        assert get('/adminbeta/').geturl().endswith('/adminbeta')
        assert get('/api/adminbeta/recordings').headers['Cache-Control']=='no-store'
        assert json.load(get('/api/adminbeta/recordings/chad-1/timeline'))['samples'][0]['valid']
        response=get(video,method='HEAD')
        assert response.status==200 and response.read()==b'' and response.headers['Content-Length']=='100'
        assert response.headers['Accept-Ranges']=='bytes'
        for byte_range,start,end in [('bytes=3-9',3,9),('bytes=90-',90,99),('bytes=-4',96,99),('bytes=95-200',95,99)]:
            response=get(video,{'Range':byte_range})
            assert response.status==206 and response.read()==bytes(range(start,end+1))
            assert response.headers['Content-Range']==f'bytes {start}-{end}/100'
        for byte_range in ('bytes=100-','bytes=8-2','bytes=-0','bytes=1-2,4-6','bad'):
            with pytest.raises(HTTPError) as exc:get(video,{'Range':byte_range})
            assert exc.value.code==416 and exc.value.headers['Content-Range']=='bytes */100'
        assert get(video,{'Range':'bytes=3-9','If-Range':'"old"'}).status==200
        for path,code in [('/api/adminbeta/recordings/other/video',404),('/api/adminbeta/recordings/chad-2/video',503),('/data/adminbeta/chad-1.mp4',404),('/src/parking_probe/admin_review.py',404),('/api/adminbeta/recordings/../video',404)]:
            with pytest.raises(HTTPError) as exc:get(path)
            assert exc.value.code==code
        with pytest.raises(HTTPError) as exc:get(video,{'Host':'outside.invalid'},'HEAD')
        assert exc.value.code==403
    finally:
        server.shutdown();server.server_close();thread.join(5)
