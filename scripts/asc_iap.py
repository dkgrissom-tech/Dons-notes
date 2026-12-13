#!/usr/bin/env python3
"""Brioche (formerly Ora) IAP setup/verification via the App Store Connect API.

Modes:
  inspect  - read-only: list subscription groups, subscriptions, IAPs, agreements hints
  apply    - idempotently create the 3 launch products (never deletes anything)
  verify   - read-only: assert products exist with the right price/period/trial
  rename   - set App Store name + customer-facing IAP names to the Brioche brand
             (product IDs and internal reference names are permanent and unchanged)

Products (launch pricing, Dec 2026):
  ora_pro_monthly_999  auto-renewable  ONE_MONTH  $9.99   no trial
  ora_pro_annual_5999  auto-renewable  ONE_YEAR   $59.99  7-day free trial
  ora_lifetime_149     non-consumable             $149.00 founding price
"""
import os, sys, time, json, urllib.request, urllib.error, urllib.parse
import jwt  # pyjwt

APP_ID = os.environ.get("ASC_APP_ID", "6777510925")
BASE = "https://api.appstoreconnect.apple.com"
GROUP_REF = "Ora Pro"          # internal reference name (not shown to customers)
GROUP_DISPLAY = "Brioche Pro"  # customer-facing group name
APP_NAMES = ["Brioche", "Brioche: AI Meeting Notes", "Brioche Meeting Notes"]  # tried in order
SUBS = [
    dict(pid="ora_pro_monthly_999", ref="Ora Pro Monthly 9.99", period="ONE_MONTH", price="9.99",
         name="Brioche Pro Monthly", desc="Unlimited meetings, AI recaps and Ask Brioche.", level=1, trial=False),
    dict(pid="ora_pro_annual_5999", ref="Ora Pro Annual 59.99", period="ONE_YEAR", price="59.99",
         name="Brioche Pro Annual", desc="Brioche Pro for a year. Includes a 7-day free trial.", level=1, trial=True),
]
LIFETIME = dict(pid="ora_lifetime_149", ref="Ora Lifetime 149 (Founding)", price="149.0",
                name="Brioche Lifetime", desc="One-time founding price. All Pro features, forever.")

def token():
    kid = os.environ["APP_STORE_CONNECT_API_KEY_ID"]; iss = os.environ["APP_STORE_CONNECT_ISSUER_ID"]
    key = os.environ.get("ASC_KEY_PEM") or open(os.path.expanduser(
        f"~/.appstoreconnect/private_keys/AuthKey_{kid}.p8")).read()
    now = int(time.time())
    return jwt.encode({"iss": iss, "iat": now, "exp": now + 900, "aud": "appstoreconnect-v1"},
                      key, algorithm="ES256", headers={"kid": kid, "typ": "JWT"})

def call(method, path, body=None, ok=(200, 201, 204), quiet=False):
    url = path if path.startswith("http") else BASE + path
    data = json.dumps(body).encode() if body is not None else None
    req = urllib.request.Request(url, data=data, method=method, headers={
        "Authorization": f"Bearer {token()}", "Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(req, timeout=60) as r:
            raw = r.read(); return r.status, (json.loads(raw) if raw else {})
    except urllib.error.HTTPError as e:
        raw = e.read().decode(errors="replace")
        if not quiet:
            print(f"  ! {method} {path} -> {e.code}: {raw[:1500]}")
        try: return e.code, json.loads(raw)
        except Exception: return e.code, {"raw": raw}

def get_all(path):
    out, url = [], path
    while url:
        s, j = call("GET", url)
        if s != 200: return out
        out += j.get("data", []); url = j.get("links", {}).get("next")
    return out

def find_price_point(list_path, price):
    url = list_path
    while url:
        s, j = call("GET", url)
        if s != 200: return None
        for p in j.get("data", []):
            if float(p["attributes"]["customerPrice"]) == float(price): return p["id"]
        url = j.get("links", {}).get("next")
    return None

def rel(t, i): return {"data": {"type": t, "id": i}}

def inspect():
    s, app = call("GET", f"/v1/apps/{APP_ID}")
    print("APP:", s, app.get("data", {}).get("attributes", {}).get("name"), app.get("data", {}).get("attributes", {}).get("bundleId"))
    for g in get_all(f"/v1/apps/{APP_ID}/subscriptionGroups?limit=50"):
        print(f"GROUP {g['id']} ref={g['attributes'].get('referenceName')}")
        for sub in get_all(f"/v1/subscriptionGroups/{g['id']}/subscriptions?limit=50"):
            a = sub["attributes"]
            print(f"  SUB {sub['id']} {a.get('productId')} {a.get('subscriptionPeriod')} state={a.get('state')}")
    for iap in get_all(f"/v1/apps/{APP_ID}/inAppPurchasesV2?limit=50"):
        a = iap["attributes"]
        print(f"IAP {iap['id']} {a.get('productId')} {a.get('inAppPurchaseType')} state={a.get('state')}")

def territories():
    return [t["id"] for t in get_all("/v1/territories?limit=200")]

def ensure_group():
    for g in get_all(f"/v1/apps/{APP_ID}/subscriptionGroups?limit=50"):
        if g["attributes"].get("referenceName") == GROUP_REF: return g["id"]
    s, j = call("POST", "/v1/subscriptionGroups", {"data": {"type": "subscriptionGroups",
        "attributes": {"referenceName": GROUP_REF}, "relationships": {"app": rel("apps", APP_ID)}}})
    gid = j["data"]["id"]; print("created group", gid)
    call("POST", "/v1/subscriptionGroupLocalizations", {"data": {"type": "subscriptionGroupLocalizations",
        "attributes": {"locale": "en-US", "name": GROUP_DISPLAY},
        "relationships": {"subscriptionGroup": rel("subscriptionGroups", gid)}}})
    return gid

def ensure_sub(gid, spec, terrs):
    existing = {x["attributes"]["productId"]: x for x in get_all(f"/v1/subscriptionGroups/{gid}/subscriptions?limit=50")}
    if spec["pid"] in existing:
        sid = existing[spec["pid"]]["id"]; print("sub exists", spec["pid"], sid)
    else:
        s, j = call("POST", "/v1/subscriptions", {"data": {"type": "subscriptions", "attributes": {
            "name": spec["ref"], "productId": spec["pid"], "subscriptionPeriod": spec["period"],
            "familySharable": False,
            "reviewNote": "Unlocks unlimited meetings and AI recaps. Free plan allows 2 meetings per month."},
            "relationships": {"group": rel("subscriptionGroups", gid)}}})
        if s not in (200, 201): sys.exit(f"failed to create {spec['pid']}")
        sid = j["data"]["id"]; print("created sub", spec["pid"], sid)
    # localization
    if not get_all(f"/v1/subscriptions/{sid}/subscriptionLocalizations"):
        call("POST", "/v1/subscriptionLocalizations", {"data": {"type": "subscriptionLocalizations",
            "attributes": {"locale": "en-US", "name": spec["name"], "description": spec["desc"]},
            "relationships": {"subscription": rel("subscriptions", sid)}}})
    # availability
    s, _ = call("GET", f"/v1/subscriptions/{sid}/subscriptionAvailability", quiet=True)
    if s != 200:
        call("POST", "/v1/subscriptionAvailabilities", {"data": {"type": "subscriptionAvailabilities",
            "attributes": {"availableInNewTerritories": True},
            "relationships": {"subscription": rel("subscriptions", sid),
                              "availableTerritories": {"data": [{"type": "territories", "id": t} for t in terrs]}}}})
    # prices: USA base + Apple equalized prices for every other territory
    have = {p.get("relationships", {}) and None for p in []}
    s, pj = call("GET", f"/v1/subscriptions/{sid}/prices?include=territory&limit=200")
    priced = set()
    for p in pj.get("data", []):
        t = p.get("relationships", {}).get("territory", {}).get("data")
        if t: priced.add(t["id"])
    usa_pp = find_price_point(f"/v1/subscriptions/{sid}/pricePoints?filter[territory]=USA&limit=200", spec["price"])
    if not usa_pp: sys.exit(f"no USA price point {spec['price']} for {spec['pid']}")
    targets = [("USA", usa_pp)]
    for eq in get_all(f"/v1/subscriptionPricePoints/{usa_pp}/equalizations?include=territory&limit=200"):
        t = eq.get("relationships", {}).get("territory", {}).get("data", {}).get("id")
        if t: targets.append((t, eq["id"]))
    n = 0
    for t, pp in targets:
        if t in priced: continue
        s, _ = call("POST", "/v1/subscriptionPrices", {"data": {"type": "subscriptionPrices",
            "attributes": {"preserveCurrentPrice": False},
            "relationships": {"subscription": rel("subscriptions", sid),
                              "subscriptionPricePoint": rel("subscriptionPricePoints", pp)}}}, quiet=True)
        if s in (200, 201): n += 1
    print(f"  prices set: {n} new, {len(priced)} existing, {len(targets)} targets")
    # 7-day free trial (annual only)
    if spec["trial"]:
        offers = get_all(f"/v1/subscriptions/{sid}/introductoryOffers?include=territory&limit=200")
        offered = {o.get("relationships", {}).get("territory", {}).get("data", {}).get("id") for o in offers}
        m = 0
        for t in terrs:
            if t in offered: continue
            s, _ = call("POST", "/v1/subscriptionIntroductoryOffers", {"data": {"type": "subscriptionIntroductoryOffers",
                "attributes": {"duration": "ONE_WEEK", "offerMode": "FREE_TRIAL", "numberOfPeriods": 1},
                "relationships": {"subscription": rel("subscriptions", sid), "territory": rel("territories", t)}}}, quiet=True)
            if s in (200, 201): m += 1
        print(f"  free-trial offers: {m} new, {len(offered)} existing")
    return sid

def ensure_lifetime(terrs):
    existing = {x["attributes"]["productId"]: x for x in get_all(f"/v1/apps/{APP_ID}/inAppPurchasesV2?limit=50")}
    spec = LIFETIME
    if spec["pid"] in existing:
        iid = existing[spec["pid"]]["id"]; print("iap exists", spec["pid"], iid)
    else:
        s, j = call("POST", "/v2/inAppPurchases", {"data": {"type": "inAppPurchases", "attributes": {
            "name": spec["ref"], "productId": spec["pid"], "inAppPurchaseType": "NON_CONSUMABLE",
            "familySharable": False,
            "reviewNote": "One-time founding purchase that unlocks all Brioche Pro features permanently."},
            "relationships": {"app": rel("apps", APP_ID)}}})
        if s not in (200, 201): sys.exit("failed to create lifetime IAP")
        iid = j["data"]["id"]; print("created iap", iid)
    if not get_all(f"/v2/inAppPurchases/{iid}/inAppPurchaseLocalizations"):
        call("POST", "/v1/inAppPurchaseLocalizations", {"data": {"type": "inAppPurchaseLocalizations",
            "attributes": {"locale": "en-US", "name": spec["name"], "description": spec["desc"]},
            "relationships": {"inAppPurchaseV2": rel("inAppPurchases", iid)}}})
    s, _ = call("GET", f"/v2/inAppPurchases/{iid}/iapPriceSchedule", quiet=True)
    if s != 200:
        pp = find_price_point(f"/v2/inAppPurchases/{iid}/pricePoints?filter[territory]=USA&limit=200", spec["price"])
        if not pp: sys.exit("no USA price point for $149")
        call("POST", "/v1/inAppPurchasePriceSchedules", {"data": {"type": "inAppPurchasePriceSchedules",
            "relationships": {"inAppPurchase": rel("inAppPurchases", iid), "baseTerritory": rel("territories", "USA"),
                              "manualPrices": {"data": [{"type": "inAppPurchasePrices", "id": "${p1}"}]}}},
            "included": [{"type": "inAppPurchasePrices", "id": "${p1}", "attributes": {"startDate": None},
                          "relationships": {"inAppPurchasePricePoint": rel("inAppPurchasePricePoints", pp)}}]})
    s, _ = call("GET", f"/v2/inAppPurchases/{iid}/inAppPurchaseAvailability", quiet=True)
    if s != 200:
        call("POST", "/v1/inAppPurchaseAvailabilities", {"data": {"type": "inAppPurchaseAvailabilities",
            "attributes": {"availableInNewTerritories": True},
            "relationships": {"inAppPurchase": rel("inAppPurchases", iid),
                              "availableTerritories": {"data": [{"type": "territories", "id": t} for t in terrs]}}}})
    return iid

def verify():
    bad = []
    groups = get_all(f"/v1/apps/{APP_ID}/subscriptionGroups?limit=50")
    subs = {}
    for g in groups:
        for s in get_all(f"/v1/subscriptionGroups/{g['id']}/subscriptions?limit=50"):
            subs[s["attributes"]["productId"]] = s
    for spec in SUBS:
        s = subs.get(spec["pid"])
        if not s: bad.append(f"missing {spec['pid']}"); continue
        a = s["attributes"]
        if a["subscriptionPeriod"] != spec["period"]: bad.append(f"{spec['pid']} period {a['subscriptionPeriod']}")
        _, pj = call("GET", f"/v1/subscriptions/{s['id']}/prices?filter[territory]=USA&include=subscriptionPricePoint")
        usd = [i["attributes"]["customerPrice"] for i in pj.get("included", []) if i["type"] == "subscriptionPricePoints"]
        if not any(float(u) == float(spec["price"]) for u in usd): bad.append(f"{spec['pid']} USA price {usd}")
        offers = get_all(f"/v1/subscriptions/{s['id']}/introductoryOffers?limit=200")
        if spec["trial"] and not any(o["attributes"]["offerMode"] == "FREE_TRIAL" and o["attributes"]["duration"] == "ONE_WEEK" for o in offers):
            bad.append(f"{spec['pid']} missing 7-day trial")
        if not spec["trial"] and offers: bad.append(f"{spec['pid']} has unexpected intro offers ({len(offers)})")
        print(f"OK? {spec['pid']} state={a.get('state')} usd={usd} offers={len(offers)}")
    iaps = {x["attributes"]["productId"]: x for x in get_all(f"/v1/apps/{APP_ID}/inAppPurchasesV2?limit=50")}
    l = iaps.get(LIFETIME["pid"])
    if not l: bad.append("missing ora_lifetime_149")
    else: print(f"OK? {LIFETIME['pid']} type={l['attributes']['inAppPurchaseType']} state={l['attributes'].get('state')}")
    print("VERIFY:", "PASS" if not bad else "FAIL " + "; ".join(bad))
    return not bad

import hashlib

def upload_review_shot(kind, owner_id, path):
    """kind: 'sub' or 'iap'. Uploads the paywall screenshot as the App Review screenshot."""
    data = open(path, "rb").read()
    if kind == "sub":
        s, cur = call("GET", f"/v1/subscriptions/{owner_id}/appStoreReviewScreenshot", quiet=True)
        typ, relname, reltype = "subscriptionAppStoreReviewScreenshots", "subscription", "subscriptions"
    else:
        s, cur = call("GET", f"/v2/inAppPurchases/{owner_id}/appStoreReviewScreenshot", quiet=True)
        typ, relname, reltype = "inAppPurchaseAppStoreReviewScreenshots", "inAppPurchaseV2", "inAppPurchases"
    if s == 200 and cur.get("data"):
        st = cur["data"]["attributes"].get("assetDeliveryState", {}).get("state")
        if st in ("COMPLETE", "UPLOAD_COMPLETE"):
            print(f"  review screenshot already present ({st})"); return
        call("DELETE", f"/v1/{typ}/{cur['data']['id']}")
    s, j = call("POST", f"/v1/{typ}", {"data": {"type": typ,
        "attributes": {"fileName": os.path.basename(path), "fileSize": len(data)},
        "relationships": {relname: rel(reltype, owner_id)}}})
    if s not in (200, 201): sys.exit("screenshot reserve failed")
    sid = j["data"]["id"]
    for op in j["data"]["attributes"]["uploadOperations"]:
        chunk = data[op["offset"]: op["offset"] + op["length"]]
        req = urllib.request.Request(op["url"], data=chunk, method=op["method"],
                                     headers={h["name"]: h["value"] for h in op["requestHeaders"]})
        urllib.request.urlopen(req, timeout=120).read()
    s, j = call("PATCH", f"/v1/{typ}/{sid}", {"data": {"type": typ, "id": sid,
        "attributes": {"uploaded": True, "sourceFileChecksum": hashlib.md5(data).hexdigest()}}})
    print(f"  review screenshot uploaded -> {s}")

def screenshots(path):
    subs = {}
    for g in get_all(f"/v1/apps/{APP_ID}/subscriptionGroups?limit=50"):
        locs = get_all(f"/v1/subscriptionGroups/{g['id']}/subscriptionGroupLocalizations")
        print(f"GROUP {g['attributes']['referenceName']} localizations={[(l['attributes']['locale'], l['attributes']['name']) for l in locs]}")
        if g["attributes"]["referenceName"] == GROUP_REF and not locs:
            call("POST", "/v1/subscriptionGroupLocalizations", {"data": {"type": "subscriptionGroupLocalizations",
                "attributes": {"locale": "en-US", "name": GROUP_DISPLAY},
                "relationships": {"subscriptionGroup": rel("subscriptionGroups", g["id"])}}})
            print("  added group localization")
        for x in get_all(f"/v1/subscriptionGroups/{g['id']}/subscriptions?limit=50"):
            subs[x["attributes"]["productId"]] = x["id"]
    for spec in SUBS:
        print(spec["pid"]); upload_review_shot("sub", subs[spec["pid"]], path)
    iaps = {x["attributes"]["productId"]: x["id"] for x in get_all(f"/v1/apps/{APP_ID}/inAppPurchasesV2?limit=50")}
    print(LIFETIME["pid"]); upload_review_shot("iap", iaps[LIFETIME["pid"]], path)
    _, ps = call("GET", f"/v2/inAppPurchases/{iaps[LIFETIME['pid']]}/iapPriceSchedule?include=manualPrices", quiet=True)
    print("  lifetime price schedule:", "present" if ps.get("data") else "MISSING")
    time.sleep(20)
    inspect()

def patch_loc(typ, loc, attrs):
    s, j = call("PATCH", f"/v1/{typ}/{loc['id']}", {"data": {"type": typ, "id": loc["id"], "attributes": attrs}})
    print(f"  {typ} {loc['attributes'].get('locale')}: {attrs} -> {s}")
    return s in (200, 201)

def rename():
    ok = True
    # 1) App Store name (editable appInfo only)
    infos = get_all(f"/v1/apps/{APP_ID}/appInfos")
    for info in infos:
        st = info["attributes"].get("appStoreState") or info["attributes"].get("state")
        print("appInfo", info["id"], st)
        for loc in get_all(f"/v1/appInfos/{info['id']}/appInfoLocalizations"):
            print("  current name:", loc["attributes"].get("locale"), loc["attributes"].get("name"))
            if loc["attributes"].get("name") in APP_NAMES: continue
            done = False
            for nm in APP_NAMES:
                if patch_loc("appInfoLocalizations", loc, {"name": nm}): done = True; break
            ok &= done
    # 2) subscription group + subscriptions
    for g in get_all(f"/v1/apps/{APP_ID}/subscriptionGroups?limit=50"):
        for loc in get_all(f"/v1/subscriptionGroups/{g['id']}/subscriptionGroupLocalizations"):
            ok &= patch_loc("subscriptionGroupLocalizations", loc, {"name": GROUP_DISPLAY})
        subs = {x["attributes"]["productId"]: x["id"] for x in get_all(f"/v1/subscriptionGroups/{g['id']}/subscriptions?limit=50")}
        for spec in SUBS:
            if spec["pid"] not in subs: continue
            for loc in get_all(f"/v1/subscriptions/{subs[spec['pid']]}/subscriptionLocalizations"):
                ok &= patch_loc("subscriptionLocalizations", loc, {"name": spec["name"], "description": spec["desc"]})
    # 3) lifetime
    iaps = {x["attributes"]["productId"]: x["id"] for x in get_all(f"/v1/apps/{APP_ID}/inAppPurchasesV2?limit=50")}
    if LIFETIME["pid"] in iaps:
        for loc in get_all(f"/v2/inAppPurchases/{iaps[LIFETIME['pid']]}/inAppPurchaseLocalizations"):
            ok &= patch_loc("inAppPurchaseLocalizations", loc, {"name": LIFETIME["name"], "description": LIFETIME["desc"]})
    # read-back
    print("--- read-back ---")
    for info in infos:
        for loc in get_all(f"/v1/appInfos/{info['id']}/appInfoLocalizations"):
            print("APP NAME", info["id"], loc["attributes"].get("locale"), repr(loc["attributes"].get("name")))
    for g in get_all(f"/v1/apps/{APP_ID}/subscriptionGroups?limit=50"):
        for loc in get_all(f"/v1/subscriptionGroups/{g['id']}/subscriptionGroupLocalizations"):
            print("GROUP NAME", repr(loc["attributes"].get("name")))
        for x in get_all(f"/v1/subscriptionGroups/{g['id']}/subscriptions?limit=50"):
            for loc in get_all(f"/v1/subscriptions/{x['id']}/subscriptionLocalizations"):
                print("SUB", x["attributes"]["productId"], x["attributes"].get("state"), repr(loc["attributes"].get("name")))
    for pid, iid in iaps.items():
        for loc in get_all(f"/v2/inAppPurchases/{iid}/inAppPurchaseLocalizations"):
            print("IAP", pid, repr(loc["attributes"].get("name")))
    inspect()
    return ok

def audit():
    """Read-only App Review readiness report. Prints PASS/FAIL/MANUAL lines."""
    R = []
    def r(status, item, detail=""): R.append((status, item, detail))
    _, app = call("GET", f"/v1/apps/{APP_ID}")
    a = app.get("data", {}).get("attributes", {})
    r("PASS" if a.get("name") == "Brioche" else "FAIL", "App name", repr(a.get("name")))
    r("INFO", "Bundle ID / SKU / primary locale", f"{a.get('bundleId')} / {a.get('sku')} / {a.get('primaryLocale')}")
    r("PASS" if a.get("contentRightsDeclaration") else "FAIL", "Content rights declaration", str(a.get("contentRightsDeclaration")))
    # app info: categories, privacy URL, subtitle, age rating
    for info in get_all(f"/v1/apps/{APP_ID}/appInfos"):
        st = info["attributes"].get("appStoreState") or info["attributes"].get("state")
        if st in ("READY_FOR_SALE", "READY_FOR_DISTRIBUTION"): continue
        _, cat = call("GET", f"/v1/appInfos/{info['id']}/primaryCategory", quiet=True)
        cid = (cat.get("data") or {}).get("id")
        r("PASS" if cid else "FAIL", "Primary category", str(cid))
        for loc in get_all(f"/v1/appInfos/{info['id']}/appInfoLocalizations"):
            la = loc["attributes"]
            r("PASS" if la.get("privacyPolicyUrl") else "FAIL", "Privacy policy URL", str(la.get("privacyPolicyUrl")))
            r("PASS" if la.get("subtitle") else "WARN", "Subtitle (optional, helps search)", str(la.get("subtitle")))
        s2, age = call("GET", f"/v1/appInfos/{info['id']}/ageRatingDeclaration", quiet=True)
        ad = (age.get("data") or {}).get("attributes", {})
        unanswered = [k for k, v in ad.items() if v is None]
        r("PASS" if ad and not unanswered else "FAIL", "Age rating questionnaire", f"{len(unanswered)} unanswered" if ad else f"HTTP {s2}")
    # app store version
    vers = get_all(f"/v1/apps/{APP_ID}/appStoreVersions?limit=10")
    ed = [v for v in vers if v["attributes"].get("appStoreState") in ("PREPARE_FOR_SUBMISSION", "DEVELOPER_REJECTED", "REJECTED", "METADATA_REJECTED", "WAITING_FOR_REVIEW", "IN_REVIEW")]
    r("PASS" if ed else "FAIL", "App Store version record", ", ".join(f"{v['attributes'].get('versionString')}:{v['attributes'].get('appStoreState')}:{v['attributes'].get('platform')}" for v in vers) or "none")
    for v in ed[:1]:
        vid = v["id"]; va = v["attributes"]
        r("PASS" if va.get("copyright") else "FAIL", "Copyright", str(va.get("copyright")))
        r("INFO", "Release type", str(va.get("releaseType")))
        _, b = call("GET", f"/v1/appStoreVersions/{vid}/build", quiet=True)
        bd = b.get("data")
        r("PASS" if bd else "FAIL", "Build attached to version", (bd or {}).get("attributes", {}).get("version", "none") if bd else "none")
        for loc in get_all(f"/v1/appStoreVersions/{vid}/appStoreVersionLocalizations"):
            la = loc["attributes"]
            for k in ("description", "keywords", "supportUrl"):
                r("PASS" if la.get(k) else "FAIL", f"{la.get('locale')} {k}", (str(la.get(k))[:60] if la.get(k) else "missing"))
            r("PASS" if la.get("description") and "apple.com/legal" in la.get("description", "") + str(la.get("marketingUrl")) else "WARN",
              "Terms of Use (EULA) link in description (needed for subscriptions)")
            sets = get_all(f"/v1/appStoreVersionLocalizations/{loc['id']}/appScreenshotSets")
            have = {}
            for ss in sets:
                n = len(get_all(f"/v1/appScreenshotSets/{ss['id']}/appScreenshots"))
                have[ss["attributes"]["screenshotDisplayType"]] = n
            r("PASS" if any(k.startswith("APP_IPHONE_6") and n for k, n in have.items()) else "FAIL", "iPhone 6.7/6.9in screenshots", str(have) or "none")
            r("PASS" if any(k.startswith("APP_IPAD_PRO_3GEN_129") or k.startswith("APP_IPAD_PRO_129") for k in have) else "FAIL",
              "iPad 13in screenshots (app supports iPad)", "")
        _, rd = call("GET", f"/v1/appStoreVersions/{vid}/appStoreReviewDetail", quiet=True)
        rda = (rd.get("data") or {}).get("attributes", {})
        ok = all(rda.get(k) for k in ("contactFirstName", "contactLastName", "contactPhone", "contactEmail"))
        r("PASS" if ok else "FAIL", "App Review contact info", "set" if ok else "missing")
        r("PASS" if rda.get("notes") else "WARN", "App Review notes", "set" if rda.get("notes") else "missing (explain mic/background audio, no login)")
        r("INFO", "Demo account required", str(rda.get("demoAccountRequired")))
    # pricing
    s3, ps = call("GET", f"/v1/apps/{APP_ID}/appPriceSchedule", quiet=True)
    r("PASS" if s3 == 200 else "FAIL", "App price (Free) schedule", f"HTTP {s3}")
    s4, av = call("GET", f"/v1/apps/{APP_ID}/appAvailabilityV2", quiet=True)
    r("PASS" if s4 == 200 else "FAIL", "App availability / territories", f"HTTP {s4}")
    # builds
    blds = get_all(f"/v1/builds?filter[app]={APP_ID}&sort=-uploadedDate&limit=3")
    for b in blds[:1]:
        ba = b["attributes"]
        r("INFO", "Latest build", f"{ba.get('version')} {ba.get('processingState')} encryption={ba.get('usesNonExemptEncryption')}")
    # IAPs
    for g in get_all(f"/v1/apps/{APP_ID}/subscriptionGroups?limit=50"):
        for x in get_all(f"/v1/subscriptionGroups/{g['id']}/subscriptions?limit=50"):
            xa = x["attributes"]; launch = xa["productId"] in [sp["pid"] for sp in SUBS]
            r(("PASS" if xa.get("state") == "READY_TO_SUBMIT" else "FAIL") if launch else "WARN",
              f"Sub {xa['productId']}", f"{xa.get('state')}" + ("" if launch else " (legacy, not used by app)"))
    for x in get_all(f"/v1/apps/{APP_ID}/inAppPurchasesV2?limit=50"):
        xa = x["attributes"]
        r("PASS" if xa.get("state") == "READY_TO_SUBMIT" else "FAIL", f"IAP {xa['productId']}", xa.get("state"))
    for item in ["Paid Apps Agreement, banking, tax (Business section)", "App Privacy nutrition labels (Audio Data, Other User Content -> used for App Functionality, not linked, no tracking)",
                 "Sandbox purchase test on device", "Submit IAPs together with the first app version"]:
        r("MANUAL", item)
    print("\n===== APP REVIEW READINESS =====")
    for st, it, d in R: print(f"[{st}] {it}" + (f" — {d}" if d else ""))
    return R

if __name__ == "__main__":
    mode = sys.argv[1] if len(sys.argv) > 1 else "inspect"
    if mode == "inspect": inspect()
    elif mode == "apply":
        terrs = territories(); print("territories:", len(terrs))
        gid = ensure_group()
        for spec in SUBS: ensure_sub(gid, spec, terrs)
        ensure_lifetime(terrs)
        sys.exit(0 if verify() else 1)
    elif mode == "verify": sys.exit(0 if verify() else 1)
    elif mode == "rename": sys.exit(0 if rename() else 1)
    elif mode == "audit": audit()
    elif mode == "screenshot": screenshots(sys.argv[2])
