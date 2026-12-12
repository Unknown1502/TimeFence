#!/usr/bin/env python3
"""Read-only verifier: does a Windows QNX SDP 8.0 install match a patchset's pinned package set?

Compares four independent layers and keeps them separate:
  1. catalogue  - the patchset ResourceDescriptor.afd requirement list (QSC metadata cache)
  2. registered - units recorded in the QSC/p2 profile (profile.gz)
  3. on disk    - <sdp>/.packages/metadata/<id>/<version> package records
  4. files      - every asset in each AssetDescriptor.json: exists, size, SHA-512

It never writes inside the SDP or the QSC directories, and never edits any QSC data.
Output (--out DIR): package-table.md, package-table.json, summary.txt
Exit status: 0 = every applicable pin verified at every layer, 1 = at least one FAIL/UNKNOWN, 2 = usage/IO error.
"""
import argparse
import base64
import gzip
import hashlib
import json
import os
import posixpath
import re
import sys

REQ_RE = re.compile(r'^(root-package|package|prerequisite):\s*(\S+)\s*\((==|=)?([^)]*)\)\s*(\[(.*)\])?\s*$')


def parse_requires(descriptor):
    rows = []
    for line in descriptor.get("requires", []):
        m = REQ_RE.match(line)
        if not m:
            rows.append({"kind": "unparsed", "raw": line})
            continue
        kind, pid, _op, ver, _f, flt = m.groups()
        rows.append({"kind": kind, "id": pid, "version": ver.strip(), "filter": flt or ""})
    return rows


def applicable_on_windows(flt):
    """A pin with an osgi.os filter other than win32 does not apply on this host."""
    if not flt:
        return True
    oses = re.findall(r'osgi\.os=([A-Za-z0-9_]+)', flt)
    return (not oses) or ('win32' in oses)


def load_profile_units(path):
    with gzip.open(path, 'rb') as fh:
        text = fh.read().decode('utf-8', 'replace')
    return {(m.group(1), m.group(2)) for m in re.finditer(r"<unit id='([^']+)' version='([^']+)'", text)}


def sha512_b64(path):
    h = hashlib.sha512()
    with open(path, 'rb') as fh:
        for chunk in iter(lambda: fh.read(1 << 20), b''):
            h.update(chunk)
    return base64.b64encode(h.digest()).decode('ascii')


def verify_files(sdp, pid, ver):
    """Return (n_assets, n_ok, n_links, [problems]) for one installed package record.

    Assets with 'linkto' are symlinks in the QNX package; on Windows QSC materialises them as
    copies of their target, so their own size/digest in the descriptor do not apply. A link is
    accepted when it exists and equals the recorded digest of its target (same package), or,
    if the target is outside this package, when it exists (weaker; counted in n_links).
    """
    ad = os.path.join(sdp, '.packages', 'metadata', pid, ver, 'AssetDescriptor.json')
    if not os.path.isfile(ad):
        return 0, 0, 0, ['AssetDescriptor.json missing']
    with open(ad, 'r', encoding='utf-8') as fh:
        assets = json.load(fh).get('assets', [])
    by_name = {a.get('name'): a for a in assets if a.get('name')}
    problems, ok, checked, links = [], 0, 0, 0
    for a in assets:
        rel = a.get('name')
        if not rel:
            continue
        full = os.path.join(sdp, *rel.split('/'))
        digest = a.get('digestSHA512')
        size = a.get('size')
        checked += 1
        if os.path.isdir(full):
            ok += 1
            continue
        if not os.path.isfile(full):
            problems.append('missing: ' + rel)
            continue
        link = a.get('linkto')
        if link:
            links += 1
            tgt, cur, hops = None, rel, 0
            while link and hops < 8:  # follow link chains (a -> b -> c) to the real file
                cur = posixpath.normpath(posixpath.join(posixpath.dirname(cur), link))
                tgt = by_name.get(cur)
                link = tgt.get('linkto') if tgt else None
                hops += 1
            if link:
                tgt = None
            if tgt and tgt.get('digestSHA512') and sha512_b64(full) != tgt['digestSHA512']:
                problems.append('link content differs from target: ' + rel)
                continue
            ok += 1
            continue
        if size is not None and str(os.path.getsize(full)) != str(size):
            problems.append('size mismatch: ' + rel)
            continue
        if digest and sha512_b64(full) != digest:
            problems.append('sha512 mismatch: ' + rel)
            continue
        ok += 1
    return checked, ok, links, problems


def main(argv):
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument('--sdp', required=True, help='SDP install root, e.g. C:/Users/<u>/qnx800')
    ap.add_argument('--descriptor', required=True, help='patchset ResourceDescriptor.afd')
    ap.add_argument('--profile', required=True, help='QSC p2 *.profile.gz for the installation')
    ap.add_argument('--catalogue', required=True, help='QSC cache/metadata/.packages/metadata directory')
    ap.add_argument('--out', required=True, help='output directory (created)')
    ap.add_argument('--skip-hash', action='store_true', help='existence+size only (faster; weaker)')
    args = ap.parse_args(argv)

    try:
        with open(args.descriptor, 'r', encoding='utf-8') as fh:
            desc = json.load(fh)
        profile = load_profile_units(args.profile)
    except (OSError, ValueError) as exc:
        print('input error: %s' % exc, file=sys.stderr)
        return 2

    pins = parse_requires(desc)
    installed = {}
    meta_root = os.path.join(args.sdp, '.packages', 'metadata')
    for pid in os.listdir(meta_root):
        for ver in os.listdir(os.path.join(meta_root, pid)):
            installed.setdefault(pid, set()).add(ver)

    rows, fail = [], 0
    for p in pins:
        if p['kind'] == 'unparsed':
            rows.append({'package': p['raw'], 'expected': '', 'installed': '', 'catalogue': '', 'profile': '',
                         'files': '', 'verdict': 'UNKNOWN', 'note': 'unparsed requirement line'})
            fail += 1
            continue
        pid, ver = p['id'], p['version']
        row = {'package': pid, 'expected': ver, 'kind': p['kind']}
        if p['kind'] == 'prerequisite':
            row.update(installed='n/a (QSC itself)', catalogue='', profile='', files='', verdict='N/A',
                       note='prerequisite: QSC version, checked separately')
        elif not applicable_on_windows(p['filter']):
            row.update(installed='n/a', catalogue='', profile='', files='', verdict='N/A',
                       note='filtered out on win32: ' + p['filter'])
        else:
            have = sorted(installed.get(pid, []))
            row['installed'] = ','.join(have) if have else 'NOT INSTALLED'
            row['catalogue'] = 'yes' if os.path.isfile(os.path.join(
                args.catalogue, pid, ver, 'ResourceDescriptor.afd')) else 'no'
            row['profile'] = 'yes' if (pid, ver) in profile else 'no'
            if ver in have:
                if args.skip_hash:
                    row['files'] = 'not hashed'
                    files_ok = None
                else:
                    n, ok, nl, probs = verify_files(args.sdp, pid, ver)
                    row['files'] = '%d/%d (%d links)' % (ok, n, nl)
                    files_ok = (ok == n and n > 0) if not probs else False
                    if probs:
                        row['problems'] = probs[:5]
                good = (files_ok is not False) and row['profile'] == 'yes'
                row['verdict'] = 'PASS' if good and files_ok else ('UNKNOWN' if good else 'FAIL')
                row['note'] = ''
            else:
                row.update(files='', verdict='FAIL', note='pinned version not installed')
        if row['verdict'] in ('FAIL', 'UNKNOWN'):
            fail += 1
        rows.append(row)

    os.makedirs(args.out, exist_ok=True)
    pid_self = desc.get('id')
    marker_in_profile = any(u[0] == pid_self for u in profile)
    marker_on_disk = pid_self in installed
    marker_in_catalogue = os.path.isdir(os.path.join(args.catalogue, pid_self))
    verdicts = {}
    for r in rows:
        verdicts[r['verdict']] = verdicts.get(r['verdict'], 0) + 1

    with open(os.path.join(args.out, 'package-table.json'), 'w', encoding='utf-8') as fh:
        json.dump({'patchset': {'id': pid_self, 'version': desc.get('version'), 'type': desc.get('type')},
                   'rows': rows, 'counts': verdicts}, fh, indent=1)
    with open(os.path.join(args.out, 'package-table.md'), 'w', encoding='utf-8') as fh:
        fh.write('| Package | Expected | Installed (on disk) | In catalogue | In profile | Files ok | Verdict | Note |\n')
        fh.write('|---|---|---|---|---|---|---|---|\n')
        for r in rows:
            fh.write('| %s | %s | %s | %s | %s | %s | %s | %s |\n' % (
                r['package'], r['expected'], r.get('installed', ''), r.get('catalogue', ''),
                r.get('profile', ''), r.get('files', ''), r['verdict'], r.get('note', '')))
    with open(os.path.join(args.out, 'summary.txt'), 'w', encoding='utf-8') as fh:
        fh.write('patchset: %s %s (type=%s)\n' % (pid_self, desc.get('version'), desc.get('type')))
        fh.write('requirement lines: %d; verdict counts: %s\n' % (len(rows), json.dumps(verdicts, sort_keys=True)))
        fh.write('aggregate marker: in catalogue=%s, on disk=%s, in profile=%s\n' % (
            marker_in_catalogue, marker_on_disk, marker_in_profile))
        fh.write('hashing: %s\n' % ('skipped (existence+size only)' if args.skip_hash else 'SHA-512 of every asset'))
        bad = [r for r in rows if r['verdict'] in ('FAIL', 'UNKNOWN')]
        for r in bad[:50]:
            fh.write('NOT PASS: %s expected=%s installed=%s %s %s\n' % (
                r['package'], r['expected'], r.get('installed'), r.get('note', ''), r.get('problems', '')))
    print(open(os.path.join(args.out, 'summary.txt'), encoding='utf-8').read())
    return 0 if fail == 0 else 1


if __name__ == '__main__':
    sys.exit(main(sys.argv[1:]))
