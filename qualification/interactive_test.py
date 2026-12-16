"""Local pairing tests. No external requests, credentials or process launches."""
import http.client
import importlib.util
import io
from pathlib import Path
import threading
import unittest
from unittest.mock import patch

spec=importlib.util.spec_from_file_location("panel",Path(__file__).resolve().parents[1]/"deploy/interactive.py")
panel=importlib.util.module_from_spec(spec)
spec.loader.exec_module(panel)


class InteractiveTests(unittest.TestCase):
    def setUp(self):
        with patch.object(panel,'PORT',0):
            self.server=panel.Session({'/':(b'test','text/html')},lambda: self.fail("Unexpected launch"))
        threading.Thread(target=self.server.serve_forever,args=(.01,),daemon=True).start()
        self.addCleanup(self.server.server_close)
        self.addCleanup(self.server.shutdown)

    def post(self,path,**headers):
        client=http.client.HTTPConnection(panel.HOST,self.server.server_port,timeout=2)
        self.addCleanup(client.close)
        client.request('POST',path,b'',{'Content-Type':'application/octet-stream','Origin':self.server.origin,
                                        'Sec-Fetch-Site':'same-origin'}|headers)
        response=client.getresponse()
        return response.status,response.read()

    def test_bound_to_local_origin_and_single_code(self):
        self.assertEqual(self.post('/pair',Origin='https://example.org')[0],403)
        self.assertEqual(self.post('/pair',Host='example.org')[0],403)
        self.assertEqual(self.post('/pair',**{'Sec-Fetch-Site':'cross-site'})[0],403)
        self.assertEqual(self.post('/screen')[0],403)
        self.assertEqual(self.post('/pair')[0],200)
        self.assertNotEqual(self.post('/pair')[0],200)
        self.assertEqual(self.post('/screen',**{'X-Session':self.server.secret})[0],403)
        with patch('sys.stdin',io.StringIO('mismatch\n')),patch.object(panel.select,'select',return_value=([1],[],[])),patch.object(panel.pty,'fork') as start:
            self.assertFalse(self.server.confirm())
            start.assert_not_called()

    def test_session_and_sequence_required_before_io(self):
        self.assertTrue(self.server.pair())
        self.server.fd=1000
        self.assertEqual(self.post('/screen',**{'X-Session':'wrong'})[0],403)
        headers={'X-Session':self.server.secret,'X-Sequence':'0','X-Rows':'25','X-Cols':'80'}
        self.server.size=(25,80)
        with patch.object(panel.os,'read',return_value=b'hello') as read, patch.object(panel.select,'select',return_value=([1000],[],[])):
            self.assertEqual(self.post('/screen',**headers),(200,b'hello'))
            self.assertEqual(self.post('/screen',**headers)[0],409)
            read.assert_called_once()
        self.assertEqual(self.post('/end')[0],403)
        self.assertEqual(self.post('/end',**headers)[0],204)
        self.assertTrue(self.server.closed)

    def test_expired_or_unverified_renderer(self):
        self.server.until=0
        self.assertEqual(self.post('/pair')[0],403)
        with patch.object(panel.urllib.request,'urlopen',return_value=io.BytesIO(b'invalid')):
            with self.assertRaises(ValueError):
                panel.assets()
