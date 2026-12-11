"""Ensure a processed Waterline build is available to the existing internal group."""
import base64
import json
import os
import time
from urllib import request, parse, error

from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import ec, utils


def encode(data):
    return base64.urlsafe_b64encode(data).rstrip(b'=')


def token():
    now = int(time.time())
    header = dict(alg='ES256', kid=os.environ['KEY_ID'], typ='JWT')
    claims = dict(iss=os.environ['ISSUER'], iat=now, exp=now+600, aud='appstoreconnect-v1')
    payload = b'.'.join(encode(json.dumps(i).encode()) for i in (header, claims))
    key = serialization.load_pem_private_key(os.environ['KEY_P8'].encode(), None)
    signature = key.sign(payload, ec.ECDSA(hashes.SHA256()))
    raw = b''.join(n.to_bytes(32, 'big') for n in utils.decode_dss_signature(signature))
    return (payload+b'.'+encode(raw)).decode()


def api(path,method='GET',body=None):
    req=request.Request('https://api.appstoreconnect.apple.com/v1/'+path,method=method,headers={'Authorization':'Bearer '+token(),'Content-Type':'application/json'},data=json.dumps(body).encode() if body is not None else None)
    try:
        with request.urlopen(req) as res: return json.loads(res.read() or b'{}').get('data')
    except error.HTTPError as exc:
        print(exc.code,exc.read().decode()[:1800],flush=True)
        raise
app='6845247022'
versions=api('apps/'+app+'/appStoreVersions?limit=10')
for v in versions:
    print('VERSION',v['id'],v['attributes']['versionString'],v['attributes']['appStoreState'])
    locs=api('appStoreVersions/'+v['id']+'/appStoreVersionLocalizations')
    for loc in locs:
        print('LOCALE',loc['id'],loc['attributes']['locale'],'marketing',loc['attributes'].get('marketingUrl'),'support',loc['attributes'].get('supportUrl'))
        for ss in api('appStoreVersionLocalizations/'+loc['id']+'/appScreenshotSets'):
            print('SET',ss['id'],ss['attributes'])
            for sc in api('appScreenshotSets/'+ss['id']+'/appScreenshots'):
                print('SCREEN',sc['id'],sc['attributes']['fileName'])
