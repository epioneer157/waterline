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
req("PATCH",base,json={"data":{"type":"subscriptions","id":sid,"attributes":{"subscriptionPeriod":"ONE_MONTH","reviewNote":"Log one drink with the bottle or camera to see the offer. Dismiss it and attempt another drink to reopen it."}}})
if not rows("/v1/subscriptionGroups/"+g["id"]+"/subscriptionGroupLocalizations"):
    create("subscriptionGroupLocalizations",dict(name="Waterline",locale="en-US"),{"group":group})
if not rows(base+"/subscriptionLocalizations"):
    create("subscriptionLocalizations",dict(name="Waterline Monthly",description="Log drinks by photo or by adjusting your bottle level.",locale="en-US"),{"subscription":subrel})
points=rows(base+"/pricePoints",**{"filter[territory]":"USA","limit":8000})
point=next(v for v in points if Decimal(v["attributes"]["customerPrice"])==Decimal("1.99"))
us=rel("territories","USA")
if not rows(base+"/prices",**{"filter[territory]":"USA"}):
    create("subscriptionPrices",{},{"subscription":subrel,"subscriptionPricePoint":rel("subscriptionPricePoints",point["id"]),"territory":us})
avail=s.get("https://api.appstoreconnect.apple.com"+base+"/subscriptionAvailability")
if avail.status_code==404 or (avail.ok and not avail.json().get("data")):
    create("subscriptionAvailabilities",{"availableInNewTerritories":False},{"subscription":subrel,"availableTerritories":{"data":[us["data"]]}})
elif not avail.ok: raise RuntimeError(avail.text)
if not rows(base+"/introductoryOffers",**{"filter[territory]":"USA"}):
    create("subscriptionIntroductoryOffers",dict(startDate=datetime.datetime.now(datetime.timezone.utc).date().isoformat(),duration="ONE_WEEK",offerMode="FREE_TRIAL",numberOfPeriods=1),{"subscription":subrel,"territory":us})
print("Subscription",sid,"state",req("GET",base)["data"]["attributes"]["state"])
print("US prices",len(rows(base+"/prices",**{"filter[territory]":"USA"})),"offers",[v["attributes"] for v in rows(base+"/introductoryOffers",**{"filter[territory]":"USA"})])
