#!/usr/bin/env python3
"""Pre-write recovery records. Native operations are deliberately not run on import."""
import base64
import contextlib
import copy
import datetime
import fcntl
import hashlib
import json
import os
from pathlib import Path
import plistlib
import shutil
import stat
import subprocess
import sys
import tempfile
import uuid

SORT_KEYS = ('ExtendedListViewSettingsV2:sortColumn', 'ColumnViewSettings:sortColumn',
             'IconViewSettings:arrangeBy', 'GalleryViewSettings:arrangeBy')


def run(*args):
    return subprocess.run(args, check=True, stdout=subprocess.PIPE,
                          stderr=None if args[0] == 'sudo' else subprocess.PIPE).stdout


def pack(value):
    return base64.b64encode(plistlib.dumps({'v': value}, sort_keys=True)).decode()


def unpack(value):
    return plistlib.loads(base64.b64decode(value))['v']


def domain_state(domain):
    result = subprocess.run(('defaults', 'read', domain), capture_output=True)
    if result.returncode:
        error = result.stderr.decode(errors='replace')
        if 'does not exist' in error:
            return None
        raise RuntimeError('Cannot read preference domain: ' + error)
    result = subprocess.run(('defaults', 'export', domain, '-'), capture_output=True)
    if result.returncode or result.stderr.strip():
        raise RuntimeError('Cannot export preference domain: ' + result.stderr.decode(errors='replace'))
    return plistlib.loads(result.stdout)


def file_state(path):
    p = Path(path)
    result = {'exists': p.exists(), 'resolved': os.path.realpath(p)}
    if p.is_symlink():
        return dict(result, symlink=os.readlink(p))
    if p.exists():
        info = p.stat()
        if not stat.S_ISREG(info.st_mode):
            raise ValueError('Not a regular file: ' + str(p))
        result.update(sha256=hashlib.sha256(p.read_bytes()).hexdigest(), mode=stat.S_IMODE(info.st_mode))
    return result


def snapshot(r):
    kind = r['kind']
    if kind == 'dotfile':
        return file_state(r['dest'])
    if kind in ('default', 'plist'):
        d = domain_state(r['domain'])
        exists = d is not None if kind == 'plist' else d is not None and r['key'] in d
        return {'exists': exists, 'data': pack(d if kind == 'plist' else d[r['key']]) if exists else None}
    if kind == 'nvram':
        raw = run('nvram', r['key']).decode().strip().split('\t', 1)[-1]
        if raw not in ('%00', '%01'):
            raise ValueError('Unsupported nvram value: ' + raw)
        return {'value': raw == '%00'}
    if kind == 'chflags':
        return {'value': not bool(os.stat(r['dest']).st_flags & stat.UF_HIDDEN)}
    if kind == 'finder_sort':
        p = Path(r['dest'])
        d = plistlib.loads(p.read_bytes()).get('FK_StandardViewSettings', {}) if p.exists() else {}
        return {k: {'exists': k.split(':')[1] in d.get(k.split(':')[0], {}),
                    'data': pack(d[k.split(':')[0]][k.split(':')[1]]) if k.split(':')[1] in d.get(k.split(':')[0], {}) else None}
                for k in SORT_KEYS}
    raise ValueError('Unsupported recovery kind: ' + kind)


def scalar_args(value):
    if isinstance(value, bool):
        return '-bool', str(value).lower()
    if isinstance(value, int):
        return '-int', str(value)
    if isinstance(value, float):
        return '-float', str(value)
    if isinstance(value, str):
        return '-string', value
    raise ValueError('Compound preference cannot be restored by the scalar writer')


def scalar(kind, value):
    if kind == '-bool':
        if value.lower() not in ('true', 'false', '1', '0'):
            raise ValueError('Invalid boolean')
        return value.lower() in ('true', '1')
    return {'-int': int, '-float': float, '-string': str}[kind](value)


def identity(r):
    return r['kind'], r.get('dest'), r.get('domain'), r.get('key')


def sync_dir(path):
    fd = os.open(path, os.O_RDONLY)
    try:
        os.fsync(fd)
    finally:
        os.close(fd)


def atomic_copy(src, dest, mode):
    p = Path(dest)
    p.parent.mkdir(parents=True, exist_ok=True)
    fd, temp = tempfile.mkstemp(dir=p.parent)
    os.close(fd)
    try:
        shutil.copy2(src, temp)
        os.chmod(temp, mode)
        with open(temp, 'rb') as f:
            os.fsync(f.fileno())
        os.replace(temp, p)
        sync_dir(p.parent)
    finally:
        if os.path.exists(temp):
            os.unlink(temp)


class Journal:
    def __init__(self, path, session='', macos=''):
        self.path, self.session, self.macos = Path(path), session, macos

    @contextlib.contextmanager
    def locked(self):
        self.path.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
        with open(str(self.path) + '.lock', 'a') as lock:
            fcntl.flock(lock, fcntl.LOCK_EX)
            yield

    def read(self):
        return [json.loads(x) for x in self.path.read_text().splitlines() if x.strip()] if self.path.exists() else []

    def write(self, rows):
        fd, temp = tempfile.mkstemp(dir=self.path.parent)
        try:
            with os.fdopen(fd, 'w') as f:
                for r in rows:
                    f.write(json.dumps(r) + '\n')
                f.flush()
                os.fsync(f.fileno())
            os.replace(temp, self.path)
            sync_dir(self.path.parent)
        finally:
            if os.path.exists(temp):
                os.unlink(temp)

    def prepare(self, r):
        r.update(recovery=1, record_id=uuid.uuid4().hex, session=self.session, macos=self.macos,
                 ts=datetime.datetime.now(datetime.timezone.utc).isoformat(), status='pending')
        with self.locked():
            rows = self.read()
            r['before'] = snapshot(r)
            if r['kind'] == 'default' and r['before']['exists']:
                scalar_args(unpack(r['before']['data']))
            if r['kind'] == 'dotfile':
                src = file_state(r['src'])
                if not src['exists'] or 'symlink' in src or 'symlink' in r['before']:
                    raise ValueError('Configuration source and destination must not be symlinks')
                r['expected'] = dict(src, resolved=r['before']['resolved'],
                                     mode=int(r['mode'], 8) if r.get('mode') else r['before'].get('mode', src['mode']))
            if r['kind'] in ('dotfile', 'plist') and r['before']['exists']:
                backups = self.path.parent / 'recovery-backups'
                backups.mkdir(mode=0o700, exist_ok=True)
                backup = backups / r['record_id']
                if r['kind'] == 'dotfile':
                    shutil.copy2(r['dest'], backup)
                    if file_state(backup)['sha256'] != r['before']['sha256']:
                        raise RuntimeError('File changed during backup')
                else:
                    backup.write_bytes(plistlib.dumps(unpack(r['before']['data'])))
                with open(backup, 'rb') as f:
                    os.fsync(f.fileno())
                sync_dir(backups)
                r['old'] = str(backup)
            if snapshot(r) != r['before']:
                raise RuntimeError('Target changed during preparation')
            rows.append(r)
            self.write(rows)
        return r['record_id']

    def get(self, token):
        return next(r for r in self.read() if r.get('record_id') == token)

    def finish(self, token, status):
        with self.locked():
            rows = self.read()
            r = next(r for r in rows if r.get('record_id') == token)
            try:
                r['observed'] = snapshot(r)
                if status == 'applied' and r['observed'] != r['expected']:
                    status = 'failed'
            except Exception as exc:
                r['error'], status = str(exc), 'failed'
            r['status'] = status
            self.write(rows)
        return status == 'applied'

    def groups(self, session):
        groups = {}
        for r in self.read():
            if not r.get('recovery') or r['session'] != session:
                continue
            key = identity(r)
            if key not in groups:
                groups[key] = copy.deepcopy(r)
            else:
                g = groups[key]
                if r['before'] != g['expected'] and r['before'] != g['before']:
                    g['discontinuous'] = True
                g.update(expected=r['expected'], status=r['status'])
        return list(groups.values())

    def undo(self, session, preview=False):
        ok = True
        with self.locked():
            for r in self.groups(session):
                try:
                    state = disposition(r)
                    if state == 'ready' and not preview:
                        restore(r)
                        if snapshot(r) != r['before']:
                            raise RuntimeError('Restoration verification failed')
                        rows = self.read()
                        for entry in rows:
                            if entry.get('recovery') and entry['session'] == session and identity(entry) == identity(r):
                                entry['status'] = 'restored'
                        self.write(rows)
                        state = 'restored'
                    print(f"{r.get('label', r.get('dest'))}: {state}")
                    ok = ok and state != 'conflict'
                except Exception as exc:
                    print(f"Recovery failed: {exc}")
                    ok = False
        return ok


def disposition(r):
    current = snapshot(r)
    if current == r['before']:
        return 'already restored'
    if r.get('status') == 'restored' or r.get('discontinuous') or current != r['expected']:
        return 'conflict'
    return 'ready'


def restore(r):
    if disposition(r) != 'ready':
        raise RuntimeError('Target changed after preview')
    b, kind = r['before'], r['kind']
    if kind == 'dotfile':
        if b['exists']:
            if file_state(r['old'])['sha256'] != b['sha256']:
                raise RuntimeError('Backup missing or modified')
            atomic_copy(r['old'], r['dest'], b['mode'])
        else:
            os.unlink(r['dest'])
    elif kind == 'plist':
        if b['exists']:
            if pack(plistlib.loads(Path(r['old']).read_bytes())) != b['data']:
                raise RuntimeError('Backup modified')
            run('defaults', 'import', r['domain'], r['old'])
        else:
            run('defaults', 'delete', r['domain'])
    elif kind == 'default':
        args = ('defaults', 'write', r['domain'], r['key'], *scalar_args(unpack(b['data']))) if b['exists'] else ('defaults', 'delete', r['domain'], r['key'])
        if r.get('sudo') == 'sudo':
            args = ('sudo', *args)
        try:
            run(*args)
        except subprocess.CalledProcessError:
            if args[0] == 'sudo':
                raise
            subprocess.run(('sudo', *args), check=True)
    elif kind == 'nvram':
        run('sudo', 'nvram', r['key'] + ('=%00' if b['value'] else '=%01'))
    elif kind == 'chflags':
        run('chflags', 'nohidden' if b['value'] else 'hidden', r['dest'])
    elif kind == 'finder_sort':
        for key, value in b.items():
            command = f"Set :FK_StandardViewSettings:{key} {unpack(value['data'])}" if value['exists'] else f'Delete :FK_StandardViewSettings:{key}'
            run('/usr/libexec/PlistBuddy', '-c', command, r['dest'])


def main():
    action, path, session, macos, *args = sys.argv[1:]
    j = Journal(path, session, macos)
    if action == 'append':
        with j.locked():
            rows = j.read()
            rows.append(json.load(sys.stdin))
            j.write(rows)
    elif action in ('prepare-setting', 'prepare-reset'):
        kind, label, domain, key, typ, value, sudo = args
        r = dict(kind=kind, label=label, domain=domain, key=key, type=typ, value=value, sudo=sudo)
        if kind == 'default':
            r['expected'] = {'exists': False, 'data': None} if action == 'prepare-reset' and value == 'default' else {'exists': True, 'data': pack(scalar(typ, value))}
        elif kind in ('nvram', 'chflags'):
            if value not in ('true', 'false'):
                raise ValueError('Unknown original boolean state')
            r['expected'] = {'value': value == 'true'}
            if kind == 'chflags':
                r['dest'] = os.path.expanduser('~/Library')
        elif kind == 'finder_sort':
            r['dest'] = os.path.expanduser('~/Library/Preferences/com.apple.finder.plist')
            r['expected'] = {k: {'exists': True, 'data': pack(value)} for k in SORT_KEYS}
        print(j.prepare(r))
    elif action == 'guard':
        r = j.get(args[0])
        if snapshot(r) != r['before']:
            raise RuntimeError('Target changed before write')
    elif action == 'finish':
        return 0 if j.finish(*args) else 1
    elif action in ('copy', 'import-plist'):
        if action == 'copy':
            src, dest, *mode = args
            r = dict(kind='dotfile', src=os.path.abspath(src), dest=os.path.abspath(dest), mode=mode[0] if mode else '')
        else:
            domain, src = args
            r = dict(kind='plist', domain=domain, expected={'exists': True, 'data': pack(plistlib.loads(Path(src).read_bytes()))})
        token = j.prepare(r)
        try:
            if snapshot(r) != r['before']:
                raise RuntimeError('Target changed before write')
            if action == 'copy':
                atomic_copy(src, dest, r['expected']['mode'])
            else:
                run('defaults', 'import', domain, src)
        except Exception:
            j.finish(token, 'failed')
            raise
        return 0 if j.finish(token, 'applied') else 1
    elif action == 'has-session':
        return 0 if j.groups(session) else 3
    elif action in ('preview', 'undo'):
        return 0 if j.undo(session, action == 'preview') else 1
    elif action == 'drift':
        print(disposition(j.get(args[0])))
    return 0


if __name__ == '__main__':
    try:
        sys.exit(main())
    except Exception as exc:
        print('Recovery: ' + str(exc), file=sys.stderr)
        sys.exit(1)
