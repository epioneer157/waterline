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


def api(path, body=None, **filters):
    url = 'https://api.appstoreconnect.apple.com/v1/' + path
    if filters:
        url += '?' + parse.urlencode({'filter['+k+']': v for k,v in filters.items()})
    headers = {'Authorization': 'Bearer '+token(), 'Content-Type': 'application/json'}
    req = request.Request(url, json.dumps(body).encode() if body else None, headers)
    try:
        with request.urlopen(req, timeout=30) as response:
            return json.loads(response.read() or b'{"data":[]}')['data']
    except error.HTTPError as exc:
        print('Apple API', path, exc.code, flush=True)
        if exc.code in (400,403,404,409):
            for item in json.loads(exc.read()).get('errors', []):
                print(item.get('code'), item.get('detail'))
        raise


def deliver(number):
    if not number.isdecimal():
        raise ValueError('Expected a numeric build')
    app, = api('apps', bundleId='com.epioneer.waterline')
    groups = [g for g in api('betaGroups', app=app['id']) if g['attributes']['isInternalGroup']]
    print('Internal groups:', [g['attributes']['name'] for g in groups], flush=True)
    groups = [g for g in groups if g['attributes']['name'].lower() == 'waterline internal']
    group, = groups
    path = 'betaGroups/'+group['id']
    testers = api(path+'/betaTesters')
    print("Tester states", [t['attributes'].get('state') for t in testers], flush=True)
    if not testers:
        raise RuntimeError('Internal group has no testers')
    assignment_checks = 0
    for attempt in range(90):
        if attempt:
            time.sleep(20)
        builds = api('builds', app=app['id'], version=number)
        if not builds:
            continue
        build, = builds
        attrs = build['attributes']
        if attrs['processingState'] == 'PROCESSING':
            continue
        if attrs['processingState'] != 'VALID' or attrs['expired']:
            raise RuntimeError('Build expired or invalid')
        detail = api('builds/'+build['id']+'/buildBetaDetail')['attributes']['internalBuildState']
        print('Apple internal state', detail, flush=True)
        if detail == 'MISSING_EXPORT_COMPLIANCE':
            raise RuntimeError(detail)
        link = path+'/builds?limit=200'
        if not any(g['id'] == build['id'] for g in api(link)):
            assignment_checks += 1
            if group['attributes'].get('hasAccessToAllBuilds') and assignment_checks <= 3:
                continue
            try:
                api('builds/'+build['id']+'/relationships/betaGroups', {'data':[{'type':'betaGroups','id':group['id']}]})
            except error.HTTPError as exc:
                if exc.code not in (404, 409) or assignment_checks >= 12:
                    raise
            if not any(g['id'] == build['id'] for g in api(link)):
                continue
        state = api('builds/'+build['id']+'/buildBetaDetail')['attributes']['internalBuildState']
        print('Build', number, 'group', group['attributes']['name'], 'testers', len(testers), 'state', state, flush=True)
        if state == 'IN_BETA_TESTING':
            return
        if state == 'MISSING_EXPORT_COMPLIANCE':
            raise RuntimeError(state)
    raise TimeoutError('Internal testing was not confirmed')


if __name__ == '__main__':
    deliver(os.environ['BUILD'])
