"""Usage: python -m unittest discover -s signer. Needs no certificate, no Docker and no network."""
import datetime
import http.client
import http.server
import io
import json
import os
import pathlib
import plistlib
import sys
import tempfile
import threading
import unittest
import zipfile

KEY = 'ab' * 32
os.environ['KEY'] = KEY
sys.path.insert(0, str(pathlib.Path(__file__).parent))
import serve  # noqa: E402
import sign  # noqa: E402

FEED = f'https://tv.example/{KEY}/current.json'


def make_ipa(bundle=sign.BUNDLE, version='1.0.7'):
    made = io.BytesIO()
    with zipfile.ZipFile(made, 'w') as app:
        app.writestr(sign.APP + 'Info.plist', plistlib.dumps(
            {'CFBundleIdentifier': bundle, 'CFBundleShortVersionString': version, 'CFBundleExecutable': 'PoyoTV'}))
        app.writestr(sign.APP + 'PoyoTV', b'code')
        app.writestr(sign.APP + 'Assets.car', b'pictures')
    return made.getvalue()


def make_profile(days=30, **more):
    end = datetime.datetime.now(datetime.timezone.utc).replace(tzinfo=None) + datetime.timedelta(days=days)
    return b'signature' + plistlib.dumps({
        'ExpirationDate': end, 'ProvisionedDevices': ['ipad'], 'TeamIdentifier': ['TEAM'],
        'Entitlements': {'application-identifier': 'TEAM.some.other.app', 'keychain-access-groups': ['TEAM.*'], **more}}) + b'signature'


class Signing(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.out = pathlib.Path(folder.name)
        self.addCleanup(setattr, sign, 'OUT', sign.OUT)
        sign.OUT = self.out

    def test_profile(self):
        self.assertEqual(sign.read_profile(make_profile())['TeamIdentifier'], ['TEAM'])
        with self.assertRaises(sign.Refused):
            sign.read_profile(make_profile(days=-1))
        with self.assertRaises(sign.Refused):
            sign.read_profile(make_profile(**{'get-task-allow': True}))

    def test_keeps_the_profiles_id_and_a_keychain_of_its_own(self):
        given = sign.entitlements(sign.read_profile(make_profile()))
        self.assertEqual(given['application-identifier'], 'TEAM.some.other.app')
        self.assertEqual(given['keychain-access-groups'], ['TEAM.com.poyotv.app'])

    def test_only_the_feed_is_added(self):
        with zipfile.ZipFile(io.BytesIO(sign.prepare(make_ipa(), '1.0.7', FEED))) as app:
            self.assertEqual(plistlib.loads(app.read(sign.APP + 'Info.plist'))['SignedFeed'], FEED)
            self.assertEqual(app.read(sign.APP + 'Assets.car'), b'pictures')
        for wrong in (make_ipa(bundle='dev.poyonotes.app'), make_ipa(version='1.0.6')):
            with self.assertRaises(sign.Refused):
                sign.prepare(wrong, '1.0.7', FEED)

    def test_a_changed_file_is_noticed(self):
        before = sign.prepare(make_ipa(), '1.0.7', FEED)
        for pictures, fine in ((b'pictures', True), (b'other', False)):
            signed = io.BytesIO()
            with zipfile.ZipFile(io.BytesIO(before)) as old, zipfile.ZipFile(signed, 'w') as new:
                for name in old.namelist():
                    new.writestr(name, pictures if name.endswith('.car') else old.read(name))
                new.writestr(sign.APP + 'embedded.mobileprovision', b'profile')
                new.writestr(sign.APP + '_CodeSignature/CodeResources', b'seal')
            if fine:
                sign.check(before, signed, b'profile', '1.0.7', FEED)
            else:
                with self.assertRaises(sign.Refused):
                    sign.check(before, signed, b'profile', '1.0.7', FEED)

    def test_published_release_is_served_and_the_one_before_stays(self):
        site, signed = f'https://tv.example/{KEY}', self.out / 'signed.ipa'
        signed.write_bytes(b'0123456789')
        for version in ('1.0.7', '1.0.8', '1.0.9'):
            sign.publish(signed, version, site, 'seal')
        self.assertEqual(sorted(each.name for each in self.out.iterdir() if each.is_dir()), ['1.0.8', '1.0.9'])

        asked = self.out / 'asked'
        asked.mkdir()
        serve.OUT, serve.ASKED = self.out, asked
        server = http.server.ThreadingHTTPServer(('127.0.0.1', 0), serve.Handler)
        self.addCleanup(server.server_close)
        self.addCleanup(server.shutdown)
        threading.Thread(target=server.serve_forever, daemon=True).start()

        def ask(path, method='GET', headers={}):
            line = http.client.HTTPConnection('127.0.0.1', server.server_port, timeout=10)
            line.request(method, path, headers=headers)
            answer = line.getresponse()
            body = answer.read()
            line.close()
            return answer.status, body

        current = json.loads(ask(f'/{KEY}/current.json')[1])
        self.assertEqual(set(current), {'version', 'manifest', 'page'})
        self.assertEqual(current['manifest'], f'{site}/1.0.9/app.plist')
        item = plistlib.loads(ask(f'/{KEY}/1.0.9/app.plist')[1])['items'][0]
        self.assertEqual((item['metadata']['bundle-identifier'], item['assets'][0]['url']), (sign.BUNDLE, f'{site}/1.0.9/app.ipa'))
        self.assertEqual(ask(f'/{KEY}/1.0.9/app.ipa'), (200, b'0123456789'))
        self.assertEqual(ask(f'/{KEY}/1.0.9/app.ipa', headers={'Range': 'bytes=2-4'}), (206, b'234'))
        self.assertIn(b'itms-services://', ask(f'/{KEY}/')[1])
        for hidden in ('/', '/current.json', f'/{"cd" * 32}/', f'/{KEY}/state.json', f'/{KEY}/../signer.env'):
            self.assertEqual(ask(hidden)[0], 404, hidden)
        self.assertFalse((asked / 'look').exists())
        self.assertEqual(ask('/look', 'POST')[0], 202)
        self.assertTrue((asked / 'look').exists())


if __name__ == '__main__':
    unittest.main()
