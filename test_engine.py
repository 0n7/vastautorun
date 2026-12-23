"""Offline installer tests. No GPU, network or system package changes."""
import hashlib, io, json, os, tarfile, tempfile, types, unittest
from pathlib import Path
from unittest.mock import Mock

class Engine(unittest.TestCase):
    def setUp(self):
        script=Path(__file__).with_name('glimmer-kawaii.sh').read_text()
        code=script.split("__SIPHON_PYTHON__'\n")[1].split('\n__SIPHON_PYTHON__')[0]
        t=tempfile.TemporaryDirectory()
        self.addCleanup(t.cleanup)
        self.addCleanup(os.chdir,os.getcwd())
        self.addCleanup(os.umask,os.umask(0o077))
        m=self.m=types.ModuleType('installer')
        m.__file__=t.name+'/aurora/manager.py'
        exec(code,m.__dict__)
        m.CTL.mkdir()
        m.listener=Mock(return_value=None)
        m.build=Mock()
        m.notice=Mock()
        self.payload=b'mock executable'
        path=m.D/'test.tar.gz'
        with tarfile.open(path,'w:gz') as tar:
            member=tarfile.TarInfo(m.ASSET+'/siphon')
            member.size=len(self.payload)
            tar.addfile(member,io.BytesIO(self.payload))
        self.asset=dict(name=m.ASSET+'.tar.gz',digest='sha256:'+m.digest_file(path))
        m.command=lambda *a,**kw:json.dumps(dict(tag_name='v0.3.1',assets=[self.asset]))
        m.run=lambda *a,**kw:Path(a[-2]).write_bytes(path.read_bytes())
    def test_release(self):
        m=self.m
        m.prepare_engine({})
        self.assertEqual(m.BIN.read_bytes(),self.payload)
        m.build.assert_not_called()
        m.prebuilt=Mock()
        m.prepare_engine({})
        m.prebuilt.assert_not_called()
    def test_bad_digest(self):
        self.asset['digest']='sha256:'+'0'*64
        self.m.prepare_engine({})
        self.m.build.assert_called_once()
        self.assertFalse(self.m.PRE.exists())
    def test_missing_release(self):
        self.m.command=Mock(side_effect=OSError())
        self.m.prepare_engine({})
        self.m.build.assert_called_once()
    def test_local(self):
        m=self.m
        path=m.D/'local'
        path.write_bytes(self.payload)
        m.prepare_engine(dict(GLIMMER_BINARY=str(path),GLIMMER_BINARY_SHA256=m.digest_file(path)))
        self.assertEqual(m.BIN,m.PRE)
        m.build.assert_not_called()
    def test_crash(self):
        m=self.m
        m.prepare_engine({})
        m.gpu=lambda:['0','','',32000]
        m.start_model=Mock(side_effect=[RuntimeError(),True])
        m.cuda_env=Mock()
        self.assertTrue(m.install_start(m.gpu(),{}))
        self.assertEqual(m.BIN,m.SOURCE_BIN)
        m.build.assert_called_once()
    def test_generation_error(self):
        m=self.m
        m.prepare_engine({})
        m.gpu=lambda:['0','','',32000]
        m.start_model=Mock(return_value=True)
        m.cuda_env=Mock()
        m.terminate=Mock()
        m.api=Mock(side_effect=RuntimeError())
        self.assertTrue(m.install_start(m.gpu(),{}))
        m.terminate.assert_called_once_with(m.LOCAL,'siphon')
        m.build.assert_called_once()
    def test_source_cache(self):
        m=self.m
        m.SOURCE_BIN.parent.mkdir(parents=True)
        m.SOURCE_BIN.touch()
        m.prebuilt=Mock()
        m.prepare_engine({})
        m.prebuilt.assert_not_called()
