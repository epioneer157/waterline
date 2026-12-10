import os, time, jwt, requests, datetime
from decimal import Decimal
token=jwt.encode(dict(iss=os.environ["ISSUER"],iat=int(time.time()),exp=int(time.time())+900,aud="appstoreconnect-v1"),os.environ["KEY"],algorithm="ES256",headers={"kid":os.environ["KID"]})
s=requests.Session()
s.headers["Authorization"]="Bearer "+token
def req(method,path,**kw):
    r=s.request(method,"https://api.appstoreconnect.apple.com"+path,timeout=40,**kw)
    if not r.ok: raise RuntimeError((r.status_code,path,r.text[:1800]))
    return r.json()
def rows(path,**q):return req("GET",path,params=q)["data"]
def rel(t,i):return {"data":{"type":t,"id":i}}
def create(t,a,relationships):
    return req("POST","/v1/"+t,json={"data":{"type":t,"attributes":a,"relationships":relationships}})["data"]
app,=rows("/v1/apps",**{"filter[bundleId]":"com.epioneer.waterline"})
groups=rows("/v1/apps/"+app["id"]+"/subscriptionGroups")
g=next((v for v in groups if v["attributes"]["referenceName"]=="Waterline"),None) or create("subscriptionGroups",{"referenceName":"Waterline"},{"app":rel("apps",app["id"])})
group=rel("subscriptionGroups",g["id"])
subs=rows("/v1/subscriptionGroups/"+g["id"]+"/subscriptions")
pid="com.epioneer.waterline.monthly"
sub=next((v for v in subs if v["attributes"]["productId"]==pid),None) or create("subscriptions",dict(name="Waterline Monthly",productId=pid),{"group":group})
sid=sub["id"]; base="/v1/subscriptions/"+sid; subrel=rel("subscriptions",sid)
print("Subscription attributes",sub["attributes"])
try:
    if not rows("/v1/subscriptionGroups/"+g["id"]+"/subscriptionGroupLocalizations"):
        create("subscriptionGroupLocalizations",dict(name="Waterline",locale="en-US"),{"subscriptionGroup":group})
except Exception as e: print("Catalog step 0",e)
try:
    if not rows(base+"/subscriptionLocalizations"):
        create("subscriptionLocalizations",dict(name="Waterline Monthly",description="Log drinks by photo or by adjusting your bottle level.",locale="en-US"),{"subscription":subrel})
except Exception as e: print("Catalog step 1",e)
try:
    points=rows(base+"/pricePoints",**{"filter[territory]":"USA","limit":8000})
except Exception as e: print("Catalog step 2",e)
try:
    point=next(v for v in points if Decimal(v["attributes"]["customerPrice"])==Decimal("1.99"))
except Exception as e: print("Catalog step 3",e)
try:
    us=rel("territories","USA")
except Exception as e: print("Catalog step 4",e)
try:
    if not rows(base+"/prices",**{"filter[territory]":"USA"}):
        create("subscriptionPrices",{},{"subscription":subrel,"subscriptionPricePoint":rel("subscriptionPricePoints",point["id"]),"territory":us})
except Exception as e: print("Catalog step 5",e)
try:
    avail=s.get("https://api.appstoreconnect.apple.com"+base+"/subscriptionAvailability")
except Exception as e: print("Catalog step 6",e)
try:
    if avail.status_code==404 or (avail.ok and not avail.json().get("data")):
        create("subscriptionAvailabilities",{"availableInNewTerritories":False},{"subscription":subrel,"availableTerritories":{"data":[us["data"]]}})
    elif not avail.ok: raise RuntimeError(avail.text)
except Exception as e: print("Catalog step 7",e)
try:
    if not rows(base+"/introductoryOffers",**{"filter[territory]":"USA"}):
        create("subscriptionIntroductoryOffers",dict(startDate=datetime.datetime.now(datetime.timezone.utc).date().isoformat(),duration="ONE_WEEK",offerMode="FREE_TRIAL",numberOfPeriods=1),{"subscription":subrel,"territory":us})
except Exception as e: print("Catalog step 8",e)
print("Subscription",sid,"state",req("GET",base)["data"]["attributes"]["state"])
print("US prices",len(rows(base+"/prices",**{"filter[territory]":"USA"})),"offers",[v["attributes"] for v in rows(base+"/introductoryOffers",**{"filter[territory]":"USA"})])
