#!/usr/bin/env python3
"""What the Mac App Store needs once, before scripts/app-store.sh can upload.

    scripts/app-store-setup.py            says what is there and what is missing
    scripts/app-store-setup.py --create   registers the bundle id and makes the provisioning profile

Reads release.env (see release.env.example). The app's record in App Store Connect can't be made this way:
that takes a person, at appstoreconnect.apple.com (Apps, New App, macOS).
"""
import base64, json, os, re, subprocess, sys, time, urllib.error, urllib.parse, urllib.request

os.chdir(os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))
env = dict(re.findall(r'^(\w+)="?([^"\n]*)"?$', open("release.env").read(), re.M))
path = lambda p: os.path.expanduser(os.path.expandvars(p))
bundle, profile, team = env["APP_STORE_BUNDLE_ID"], path(env["APP_STORE_PROFILE"]), env["TEAM_ID"]
key = json.load(open(path(env["ASC_KEY_JSON"])))
pem = os.path.expanduser(f"~/.appstoreconnect/private_keys/AuthKey_{key['key_id']}.p8")


def token():
    pack = lambda b: base64.urlsafe_b64encode(b).rstrip(b"=")
    now = int(time.time())
    text = b".".join(pack(json.dumps(x).encode()) for x in (
        {"alg": "ES256", "kid": key["key_id"], "typ": "JWT"},
        {"iss": key["issuer_id"], "iat": now, "exp": now + 600, "aud": "appstoreconnect-v1"}))
    der = subprocess.run(["openssl", "dgst", "-sha256", "-sign", pem], input=text, capture_output=True, check=True).stdout
    # openssl writes the two halves of the signature as ASN.1 numbers; a token wants 32 bytes of each.
    halves, i = [], 2
    for _ in range(2):
        n = der[i + 1]
        halves.append(der[i + 2:i + 2 + n].lstrip(b"\0").rjust(32, b"\0"))
        i += 2 + n
    return (text + b"." + pack(b"".join(halves))).decode()


TOKEN = token()


def call(what, query=None, body=None):
    url = "https://api.appstoreconnect.apple.com/v1/" + what + ("?" + urllib.parse.urlencode(query) if query else "")
    r = urllib.request.Request(url, json.dumps(body).encode() if body else None,
                               {"Authorization": "Bearer " + TOKEN, "Content-Type": "application/json"})
    try:
        return json.load(urllib.request.urlopen(r))["data"]
    except urllib.error.HTTPError as e:
        sys.exit(f"App Store Connect refused {what}: " + "; ".join(x.get("detail", "") for x in json.load(e).get("errors", [])))


create = "--create" in sys.argv[1:]
ids = [b for b in call("bundleIds", {"filter[identifier]": bundle}) if b["attributes"]["identifier"] == bundle]
if not ids and create:
    ids = [call("bundleIds", body={"data": {"type": "bundleIds", "attributes": {"identifier": bundle, "name": "RabbitSDR", "platform": "MAC_OS"}}})]
print("bundle id", bundle + ":", "registered" if ids else "not registered")

# The certificates of this kind whose private key is in the keychain.
have = subprocess.run(["security", "find-certificate", "-a", "-c", "Apple Distribution", "-p"], capture_output=True, text=True).stdout
serials = {subprocess.run(["openssl", "x509", "-noout", "-serial"], input=c, capture_output=True, text=True).stdout.strip().split("=")[-1].lstrip("0")
           for c in re.findall(r"-----BEGIN.*?END CERTIFICATE-----", have, re.S)}
certs = [c for c in call("certificates", {"filter[certificateType]": "DISTRIBUTION"}) if c["attributes"]["serialNumber"].upper().lstrip("0") in serials]
print("Apple Distribution certificate in the keychain:", certs[0]["attributes"]["name"] if certs else "none")

if ids and certs and create and not os.path.exists(profile):
    made = call("profiles", body={"data": {"type": "profiles", "attributes": {"name": "RabbitSDR Mac App Store", "profileType": "MAC_APP_STORE"},
                                           "relationships": {"bundleId": {"data": {"type": "bundleIds", "id": ids[0]["id"]}},
                                                             "certificates": {"data": [{"type": "certificates", "id": c["id"]} for c in certs]}}}})
    os.makedirs(os.path.dirname(profile), exist_ok=True)
    open(profile, "wb").write(base64.b64decode(made["attributes"]["profileContent"]))
print("provisioning profile:", profile if os.path.exists(profile) else "missing")

apps = [a for a in call("apps", {"filter[bundleId]": bundle}) if a["attributes"]["bundleId"] == bundle]
print("app record:", f"{apps[0]['attributes']['name']} ({apps[0]['id']})" if apps else "missing. Make it at appstoreconnect.apple.com: Apps, New App, macOS")
