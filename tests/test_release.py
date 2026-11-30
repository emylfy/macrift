"""Release scripts run against disposable Git and a fake gh; no network writes."""
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
FAKE = '''#!/usr/bin/env python3
import json,os,sys,shutil
from pathlib import Path
args=sys.argv[1:]
with open(os.environ['EVENTS'],'a') as f:f.write(json.dumps(args)+'\\n')
if args[:2]==['run','list']:
 print(os.environ['SHA']+'\\tcompleted\\t'+os.environ.get('CI_RESULT','success'))
elif args[:2]==['release','view']:
 print(os.environ.get('DRAFT','true'))
elif args[:2]==['release','upload']:
 if os.environ.get('FAIL_UPLOAD'):sys.exit(1)
 for x in args[3:5]:shutil.copy2(x,Path(os.environ['REMOTE'])/Path(x).name)
elif args[:2]==['release','download']:
 dest=Path(args[args.index('--dir')+1])
 for p in Path(os.environ['REMOTE']).iterdir():shutil.copy2(p,dest/p.name)
 if os.environ.get('CORRUPT'):
  next(dest.glob('*.tar.gz')).write_bytes(b'broken')
'''


class ReleaseTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.root = Path(self.tmp.name)
        self.repo = self.root / 'repo'
        self.repo.mkdir()
        shutil.copytree(ROOT / 'scripts', self.repo / 'scripts')
        (self.repo / 'VERSION').write_text('26.11.1\n')
        for args in [('init','-q'), ('add','.'), ('-c','user.name=Test','-c','user.email=test@example.com','commit','-qm','fixture'), ('tag','v26.11.1')]:
            self.git(*args)
        binary = self.root / 'bin'
        binary.mkdir()
        gh = binary / 'gh'
        gh.write_text(FAKE)
        gh.chmod(0o755)
        remote = self.root / 'remote'
        remote.mkdir()
        self.events = self.root / 'events'
        self.env = dict(os.environ, PATH=str(binary)+os.pathsep+os.environ['PATH'],
                        SHA=self.git('rev-parse','HEAD').strip(), EVENTS=str(self.events), REMOTE=str(remote))

    def git(self, *args):
        return subprocess.check_output(('git',*args),cwd=self.repo,text=True)

    def execute(self, **env):
        return subprocess.run(('bash','scripts/release-assets.sh','v26.11.1'),cwd=self.repo,
                              env=dict(self.env,**env),capture_output=True,text=True)

    def calls(self):
        return [json.loads(x) for x in self.events.read_text().splitlines()]

    def test_ci_failure_blocks_all_release_operations(self):
        self.assertNotEqual(self.execute(CI_RESULT='failure').returncode,0)
        self.assertTrue(all(x[0]=='run' for x in self.calls()))

    def test_upload_failure_leaves_draft(self):
        self.assertNotEqual(self.execute(FAIL_UPLOAD='1').returncode,0)
        self.assertFalse(any(x[:2]==['release','edit'] for x in self.calls()))

    def test_corruption_blocks_publish(self):
        self.assertNotEqual(self.execute(CORRUPT='1').returncode,0)
        self.assertFalse(any(x[:2]==['release','edit'] for x in self.calls()))

    def test_verified_download_precedes_publish(self):
        result=self.execute()
        self.assertEqual(result.returncode,0,result.stderr)
        calls=[x[:2] for x in self.calls()]
        self.assertLess(calls.index(['release','download']),calls.index(['release','edit']))

    def test_public_assets_not_reuploaded(self):
        self.assertEqual(self.execute().returncode,0)
        self.events.unlink()
        result=self.execute(DRAFT='false')
        self.assertEqual(result.returncode,0,result.stderr)
        self.assertFalse(any(x[:2] in (['release','edit'],['release','upload']) for x in self.calls()))

    def test_draft_retry(self):
        self.execute(FAIL_UPLOAD='1')
        self.assertEqual(self.execute().returncode,0)

    def test_version_mismatch_blocks_release(self):
        self.git('tag','v26.11.2')
        result=subprocess.run(('bash','scripts/release-assets.sh','v26.11.2'),cwd=self.repo,env=self.env,capture_output=True)
        self.assertNotEqual(result.returncode,0)
        self.assertFalse(self.events.exists())
