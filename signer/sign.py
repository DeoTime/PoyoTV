"""Signs every new release with your own Apple certificate, so an iPad can install PoyoTV.

It looks at the newest release every five minutes, and at once when the webhook asks (see serve.py). GitHub never gets the
certificate. /certs has Distribution.p12, its password in password.txt, and an ad hoc Distribution.mobileprovision.
"""
import datetime
import hashlib
import html
import io
import json
import os
import pathlib
import plistlib
import re
import shutil
import subprocess
import tempfile
import time
import urllib.parse
import urllib.request
import zipfile

REPO = 'DeoTime/PoyoTV'
# Never the profile's own app ID: another app signed with that one would be replaced by this.
BUNDLE = 'com.poyotv.app'
APP = 'Payload/PoyoTV.app/'
FORMAT = 1   # raise it when this file signs or writes something else than before, so the newest release is signed again
EVERY, AT_LEAST, AGAIN = 300, 10, (15, 30, 60)   # seconds: between looks, between looks asked for, and after one that found nothing yet
MOST = 200_000_000
CERTS, OUT, ASKED = pathlib.Path('/certs'), pathlib.Path('/out'), pathlib.Path('/asked/look')

PAGE = '''<!doctype html><html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<meta name="robots" content="noindex"><meta name="referrer" content="no-referrer"><title>Install PoyoTV</title>
<style>body{margin:0;min-height:100vh;box-sizing:border-box;padding:24px;display:grid;place-content:center;justify-items:center;gap:20px;
background:#1b1428;color:#f6ecf2;font:17px/1.5 -apple-system,system-ui,sans-serif;text-align:center}h1{margin:0;font-size:28px}p{margin:0;max-width:440px}
a{background:#ff92b2;color:#2a0f1c;font-weight:700;font-size:20px;padding:18px 32px;border-radius:16px;text-decoration:none}</style>
<h1>PoyoTV VERSION</h1><a href="LINK">Install PoyoTV</a>
<p>Open this page in Safari on your iPad. Tap Install, then look for PoyoTV on the Home Screen. Installing over an older version keeps your sign-in.</p></html>
'''


class Refused(Exception):
    """A reason that is safe to write in the log."""


def fetch(url, most=1_000_000):
    with urllib.request.urlopen(urllib.request.Request(url, headers={'User-Agent': 'ipa-signer'}), timeout=60) as answer:
        data = answer.read(most + 1)
    if len(data) > most:
        raise Refused('A download is larger than expected.')
    return data


def run(*command):
    done = subprocess.run(command, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=300)
    if done.returncode:
        raise Refused(f'{command[0]} failed: ' + ' | '.join(done.stdout.decode('utf-8', 'replace').splitlines()[-4:]))


def read_profile(data):
    profile = plistlib.loads(data[data.index(b'<?xml'):data.index(b'</plist>') + len(b'</plist>')])
    if profile['ExpirationDate'] <= datetime.datetime.now(datetime.timezone.utc).replace(tzinfo=None):
        raise Refused(f"The profile ended on {profile['ExpirationDate']:%Y-%m-%d}.")
    if not profile.get('ProvisionedDevices') or profile['Entitlements'].get('get-task-allow'):
        raise Refused('The profile isn’t an ad hoc one, which lists the iPads.')
    return profile


def entitlements(profile):
    """Only what the app needs, however much more the profile allows."""
    prefix, own = profile['Entitlements']['application-identifier'].split('.', 1)
    whole = f'{prefix}.{BUNDLE if "*" in own else own}'
    # Apps signed with the same profile would share a keychain, so this one gets a group of its own where the profile allows it.
    group = f'{prefix}.{BUNDLE}'
    allowed = profile['Entitlements'].get('keychain-access-groups', [])
    return {'application-identifier': whole, 'com.apple.developer.team-identifier': profile['TeamIdentifier'][0],
            'get-task-allow': False, 'keychain-access-groups': [group if {group, f'{prefix}.*'} & set(allowed) else whole]}


def prepare(data, version, feed):
    """The release with the address in it where the signed app looks for updates."""
    made = io.BytesIO()
    with zipfile.ZipFile(io.BytesIO(data)) as old, zipfile.ZipFile(made, 'w', zipfile.ZIP_DEFLATED) as new:
        for item in old.infolist():
            content = old.read(item)
            if item.filename == APP + 'Info.plist':
                info = plistlib.loads(content)
                if (info['CFBundleIdentifier'], info['CFBundleShortVersionString']) != (BUNDLE, version):
                    raise Refused('The release has another app or version in it.')
                content = plistlib.dumps({**info, 'SignedFeed': feed})
            new.writestr(item, content)
    return made.getvalue()


def check(before, signed, profile, version, feed):
    """Nothing but the signature may have changed."""
    with zipfile.ZipFile(io.BytesIO(before)) as old, zipfile.ZipFile(signed) as new:
        if new.testzip() is not None:
            raise Refused('The signed app is damaged.')
        info = plistlib.loads(new.read(APP + 'Info.plist'))
        if (info['CFBundleIdentifier'], info['CFBundleShortVersionString'], info['SignedFeed']) != (BUNDLE, version, feed):
            raise Refused('The signed app isn’t the one that went in.')
        if new.read(APP + 'embedded.mobileprovision') != profile or not new.read(APP + '_CodeSignature/CodeResources'):
            raise Refused('The signature isn’t complete.')
        for name in old.namelist():
            if not name.endswith('/') and name not in (APP + 'Info.plist', APP + info['CFBundleExecutable']) and new.read(name) != old.read(name):
                raise Refused(f'Signing changed {name}.')


def replace(path, data):
    """In one step, so that nobody is handed half a file."""
    fresh = path.with_name(path.name + '.new')
    fresh.write_bytes(data)
    os.replace(fresh, path)


def publish(signed, version, site, seal):
    state = read_state()
    folder = OUT / version
    fresh = OUT / 'new'
    shutil.rmtree(fresh, ignore_errors=True)
    fresh.mkdir()
    shutil.copyfile(signed, fresh / 'app.ipa')
    (fresh / 'app.plist').write_bytes(plistlib.dumps({'items': [{
        'assets': [{'kind': 'software-package', 'url': f'{site}/{version}/app.ipa'}],
        'metadata': {'bundle-identifier': BUNDLE, 'bundle-version': version, 'kind': 'software', 'title': 'PoyoTV'},
    }]}))
    shutil.rmtree(folder, ignore_errors=True)
    os.replace(fresh, folder)
    manifest = f'{site}/{version}/app.plist'
    link = 'itms-services://?action=download-manifest&url=' + urllib.parse.quote(manifest, safe='')
    replace(OUT / 'index.html', PAGE.replace('VERSION', version).replace('LINK', html.escape(link)).encode())
    replace(OUT / 'current.json', json.dumps({'version': version, 'manifest': manifest, 'page': f'{site}/'}).encode())
    replace(OUT / 'state.json', json.dumps({'version': version, 'seal': seal}).encode())
    # The one before stays for one more release, for an iPad that is just asking whether to install it.
    for old in OUT.iterdir():
        if old.is_dir() and old.name not in (version, state.get('version')):
            shutil.rmtree(old, ignore_errors=True)


def read_state():
    try:
        return json.loads((OUT / 'state.json').read_text())
    except (OSError, ValueError):
        return {}


def parts(version):
    return [int(part) for part in version.split('.')]


def sign_newest(site):
    released = json.loads(fetch(f'https://github.com/{REPO}/releases/latest/download/update.json'))
    version, file = released['version'], released['file']
    if not re.fullmatch(r'\d+\.\d+\.\d+', version) or not re.fullmatch(r'\w+\.ipa', file):
        raise Refused('The release says nothing usable of itself.')
    p12, profile_data = (CERTS / 'Distribution.p12').read_bytes(), (CERTS / 'Distribution.mobileprovision').read_bytes()
    profile = read_profile(profile_data)
    seal = hashlib.sha256(p12 + profile_data + f'{site} {FORMAT}'.encode()).hexdigest()
    state = read_state()
    if state and (OUT / state['version'] / 'app.ipa').is_file():
        if parts(version) < parts(state['version']) or (version == state['version'] and seal == state['seal']):
            return None

    listed = json.loads(fetch(f'https://api.github.com/repos/{REPO}/releases/tags/v{version}'))
    digest = next(asset['digest'] for asset in listed['assets'] if asset['name'] == file)
    data = fetch(f'https://github.com/{REPO}/releases/download/v{version}/{file}', MOST)
    if digest != 'sha256:' + hashlib.sha256(data).hexdigest():
        raise Refused('The download isn’t what the release lists.')

    with tempfile.TemporaryDirectory() as name:
        work = pathlib.Path(name)
        ready = prepare(data, version, f'{site}/current.json')
        (work / 'in.ipa').write_bytes(ready)
        (work / 'entitlements.plist').write_bytes(plistlib.dumps(entitlements(profile)))
        # zsign takes a password only on its command line, where others on the machine could read it. This is in memory only.
        source = ('openssl', 'pkcs12', '-in', str(CERTS / 'Distribution.p12'), '-passin', f"file:{CERTS / 'password.txt'}", '-legacy')
        run(*source, '-nodes', '-nocerts', '-out', str(work / 'key.pem'))
        run(*source, '-nokeys', '-clcerts', '-out', str(work / 'cert.pem'))
        run('openssl', 'x509', '-in', str(work / 'cert.pem'), '-outform', 'DER', '-out', str(work / 'cert.der'))
        # zsign signs with any certificate, but an app signed with one that isn't in the profile never installs.
        if (work / 'cert.der').read_bytes() not in [bytes(each) for each in profile['DeveloperCertificates']]:
            raise Refused('The certificate isn’t the profile’s.')
        run('zsign', '-k', str(work / 'key.pem'), '-c', str(work / 'cert.pem'), '-m', str(CERTS / 'Distribution.mobileprovision'),
            '-e', str(work / 'entitlements.plist'), '-z', '6', '-t', str(work), '-o', str(work / 'out.ipa'), str(work / 'in.ipa'))
        check(ready, work / 'out.ipa', profile_data, version, f'{site}/current.json')
        publish(work / 'out.ipa', version, site, seal)
    return f"signed {version}, good until {profile['ExpirationDate']:%Y-%m-%d}"


def asked_at():
    try:
        return os.stat(ASKED, follow_symlinks=False).st_mtime_ns
    except OSError:
        return None


def wait(seconds, at_least, seen):
    """Tells whether someone asked for a look before the time was over."""
    start = time.monotonic()
    while (waited := time.monotonic() - start) < seconds:
        if waited >= at_least and asked_at() != seen:
            return True
        time.sleep(min(2, seconds - waited))
    return False


def main():
    site = f"{os.environ['ORIGIN'].rstrip('/')}/{os.environ['KEY']}"
    if not re.fullmatch(r'https://[^/]+/[0-9a-f]{64}', site):
        raise SystemExit('ORIGIN has to be https and KEY 64 hex digits.')
    os.umask(0o022)
    said, trouble, again = None, 0, []
    while True:
        seen = asked_at()   # read first, so that asking during a look brings another one
        line = None
        try:
            line, trouble = sign_newest(site), 0
        except Refused as reason:
            line, trouble = f'not signed: {reason}', trouble + 1
        except Exception as error:
            line, trouble = f'not signed: {type(error).__name__} {getattr(error, "code", "")}'.rstrip(), trouble + 1
        if line and line != said:   # the same trouble is said once
            print(f'{datetime.datetime.now(datetime.timezone.utc):%Y-%m-%dT%H:%M:%SZ} {line}')
        said = line
        if trouble:
            asked = wait(min(EVERY * 2 ** min(trouble, 4), 3600), 60, seen)
        else:
            asked = wait(again.pop(0) if again and not line else EVERY, AT_LEAST, seen)
        if asked:
            again = list(AGAIN)


if __name__ == '__main__':
    main()
