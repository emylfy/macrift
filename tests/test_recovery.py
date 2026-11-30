import contextlib
import importlib.util
import io
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

spec = importlib.util.spec_from_file_location('recovery', Path(__file__).resolve().parents[1] / 'lib/recovery.py')
r = importlib.util.module_from_spec(spec)
spec.loader.exec_module(r)


class RecoveryTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.root = Path(self.tmp.name)
        self.src, self.dest = self.root / 'src', self.root / 'dest'
        self.src.write_text('new')
        self.dest.write_text('original')
        self.dest.chmod(0o640)
        self.j = r.Journal(self.root / 'state/journal.jsonl', 'session')

    def prepare(self):
        token = self.j.prepare(dict(kind='dotfile', src=str(self.src), dest=str(self.dest)))
        return token, self.j.get(token)

    def apply(self):
        token, record = self.prepare()
        r.atomic_copy(self.src, self.dest, record['expected']['mode'])
        self.assertTrue(self.j.finish(token, 'applied'))
        return token, self.j.get(token)

    def undo(self):
        with contextlib.redirect_stdout(io.StringIO()):
            return self.j.undo('session')

    def test_pending_before_write(self):
        _, record = self.prepare()
        self.assertEqual(record['status'], 'pending')
        self.assertEqual(self.dest.read_text(), 'original')
        self.assertEqual(Path(record['old']).read_text(), 'original')

    def test_content_and_mode_restored(self):
        self.apply()
        self.assertTrue(self.undo())
        self.assertEqual(self.dest.read_text(), 'original')
        self.assertEqual(self.dest.stat().st_mode & 0o777, 0o640)

    def test_new_file_removed(self):
        self.dest.unlink()
        self.apply()
        self.assertTrue(self.undo())
        self.assertFalse(self.dest.exists())

    def test_later_edit_preserved(self):
        self.apply()
        self.dest.write_text('manual')
        self.assertFalse(self.undo())
        self.assertEqual(self.dest.read_text(), 'manual')

    def test_permission_change_is_conflict(self):
        self.apply()
        self.dest.chmod(0o600)
        self.assertFalse(self.undo())

    def test_modified_backup_preserved(self):
        _, record = self.apply()
        Path(record['old']).write_text('bad')
        self.assertFalse(self.undo())
        self.assertEqual(self.dest.read_text(), 'new')

    def test_pending_after_interruption_recovers(self):
        _, record = self.prepare()
        r.atomic_copy(self.src, self.dest, record['expected']['mode'])
        self.assertTrue(self.undo())
        self.assertEqual(self.dest.read_text(), 'original')

    def test_failed_verification(self):
        token, _ = self.prepare()
        self.dest.write_text('partial')
        self.assertFalse(self.j.finish(token, 'applied'))
        self.assertEqual(self.j.get(token)['status'], 'failed')
        self.assertFalse(self.undo())

    def test_corrupt_journal_blocks_prepare(self):
        self.j.path.parent.mkdir()
        self.j.path.write_text('not json')
        with self.assertRaises(json.JSONDecodeError):
            self.prepare()
        self.assertEqual(self.dest.read_text(), 'original')

    def test_disk_failure_leaves_target(self):
        with patch.object(self.j, 'write', side_effect=OSError('disk full')):
            with self.assertRaises(OSError):
                self.prepare()
        self.assertEqual(self.dest.read_text(), 'original')

    def test_failed_finalization_retains_pending(self):
        token, record = self.prepare()
        r.atomic_copy(self.src, self.dest, record['expected']['mode'])
        with patch.object(self.j, 'write', side_effect=OSError('disk full')):
            with self.assertRaises(OSError):
                self.j.finish(token, 'applied')
        self.assertEqual(self.j.get(token)['status'], 'pending')
        self.assertTrue(self.undo())

    def test_symlink_refused(self):
        self.dest.unlink()
        self.dest.symlink_to(self.src)
        with self.assertRaises(ValueError):
            self.prepare()

    def test_repeat_uses_first_baseline(self):
        self.apply()
        self.src.write_text('second')
        self.apply()
        self.assertTrue(self.undo())
        self.assertEqual(self.dest.read_text(), 'original')

    def test_intervening_edit_is_conflict(self):
        self.apply()
        self.dest.write_text('manual')
        self.src.write_text('second')
        self.apply()
        self.assertFalse(self.undo())

    def test_separate_sessions(self):
        self.apply()
        self.j.session = 'other'
        self.src.write_text('second')
        self.apply()
        with contextlib.redirect_stdout(io.StringIO()):
            self.assertTrue(self.j.undo('other'))
        self.assertEqual(self.dest.read_text(), 'new')
        self.assertTrue(self.undo())

    def test_preview_rechecked(self):
        _, record = self.apply()
        self.assertEqual(r.disposition(record), 'ready')
        self.dest.write_text('manual')
        with self.assertRaises(RuntimeError):
            r.restore(record)

    def test_typed_default(self):
        data = {'key': 2, 'unrelated': 'keep'}
        def command(*args):
            self.assertEqual(args, ('defaults', 'write', 'test', 'key', '-int', '2'))
            data['key'] = 2
        with patch.object(r, 'domain_state', return_value=data), patch.object(r, 'run', side_effect=command):
            token = self.j.prepare(dict(kind='default', domain='test', key='key', expected={'exists': True, 'data': r.pack(True)}))
            data['key'] = True
            self.j.finish(token, 'applied')
            self.assertTrue(self.undo())
        self.assertEqual(data['unrelated'], 'keep')

    def test_compound_original_refused(self):
        with patch.object(r, 'domain_state', return_value={'key': ['a']}):
            with self.assertRaises(ValueError):
                self.j.prepare(dict(kind='default', domain='test', key='key', expected={}))

    def test_plist_unrelated_edit_conflict(self):
        data = {'key': 1}
        with patch.object(r, 'domain_state', side_effect=lambda _: data.copy()):
            token = self.j.prepare(dict(kind='plist', domain='test', expected={'exists': True, 'data': r.pack({'key': 2})}))
            data['key'] = 2
            self.j.finish(token, 'applied')
            data['extra'] = 'manual'
            self.assertFalse(self.undo())

    def test_restored_record_does_not_revert_new_manual_value(self):
        self.apply()
        self.undo()
        self.dest.write_text('new')
        self.assertFalse(self.undo())

    def test_export_diagnostic_even_with_success_is_refused(self):
        import subprocess
        results = [subprocess.CompletedProcess([], 0, b'', b''),
                   subprocess.CompletedProcess([], 0, b'empty', b'Operation not permitted')]
        with patch.object(r.subprocess, 'run', side_effect=results):
            with self.assertRaises(RuntimeError):
                r.domain_state('test')

    def test_missing_domain_is_distinguished_from_denied(self):
        import subprocess
        with patch.object(r.subprocess, 'run', return_value=subprocess.CompletedProcess([], 1, b'', b'does not exist')):
            self.assertIsNone(r.domain_state('test'))
        with patch.object(r.subprocess, 'run', return_value=subprocess.CompletedProcess([], 1, b'', b'Operation not permitted')):
            with self.assertRaises(RuntimeError):
                r.domain_state('test')

    def test_reset_to_absent_can_restore_original_type(self):
        data = {'key': False}
        def command(*args):
            self.assertEqual(args, ('defaults', 'write', 'test', 'key', '-bool', 'false'))
            data['key'] = False
        with patch.object(r, 'domain_state', return_value=data), patch.object(r, 'run', side_effect=command):
            token = self.j.prepare(dict(kind='default', domain='test', key='key', expected={'exists': False, 'data': None}))
            del data['key']
            self.assertTrue(self.j.finish(token, 'applied'))
            self.assertTrue(self.undo())


if __name__ == '__main__':
    unittest.main()
