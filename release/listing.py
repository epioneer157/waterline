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
def resource(kind,attrs=None,rels=None,id=None):
    d={'type':kind}
    if id: d['id']=id
    if attrs is not None: d['attributes']=attrs
    if rels: d['relationships']={k:{'data':{'type':t,'id':v}} for k,(t,v) in rels.items()}
    return {'data':d}
target=next((v for v in versions if v['attributes']['versionString']=='1.1.0'),None)
if not target:
    target=api('appStoreVersions','POST',resource('appStoreVersions',{'platform':'IOS','versionString':'1.1.0','releaseType':versions[0]['attributes']['releaseType']},{'app':('apps',app)}))
vid=target['id']
print('RESULT version',vid,flush=True)
loc,= [l for l in api('appStoreVersions/'+vid+'/appStoreVersionLocalizations') if l['attributes']['locale']=='en-US']
description="""See how much you drank with a photo of your bottle. Set your bottle’s capacity, line up your clear bottle with the outline, and take a photo. Waterline places a yellow line where it sees the water surface and estimates how many ounces you drank since your last reading. Drag the line if it needs adjusting, then tap to save.

You can also log a drink by sliding the water level on the bottle illustration. When you refill your bottle, tap Refill to start fresh.

Follow your daily total, set a goal and reminders, and look back at past days on the calendar. Waterline processes bottle images on your iPhone. You can also choose to sync saved drinks with Apple Health."""
whats="Measuring a drink with your camera is easier. Line up your bottle with the new outline and watch the yellow line follow the water surface. Take a photo, adjust the line if needed, and save your drink."
api('appStoreVersionLocalizations/'+loc['id'],'PATCH',resource('appStoreVersionLocalizations',{'description':description,'whatsNew':whats},id=loc['id']))
sets=api('appStoreVersionLocalizations/'+loc['id']+'/appScreenshotSets')
for ss in sets:
    for sc in api('appScreenshotSets/'+ss['id']+'/appScreenshots'):
        a=sc['attributes']
        print('RESULT shot',ss['id'],sc['id'],a['fileName'],a['imageAsset']['width'],a['imageAsset']['height'])
print('RESULT builds',[(b['id'],b['attributes']['processingState'],b['attributes'].get('buildAudienceType')) for b in api('builds?filter[app]='+app+'&filter[version]=46')])
