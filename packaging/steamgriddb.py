#!/usr/bin/env python3
"""steamgriddb.py -- the macOS and iOS app icons from SteamGridDB (https://www.steamgriddb.com).

    steamgriddb.py key                  store your SteamGridDB API key (asked for, not echoed; or pipe it in)
    steamgriddb.py lookup [GAME...] [--write] [--all]
                                        search SteamGridDB for the games without an id in packaging/steamgriddb.tsv
                                        (--all: every game); --write puts the best match's id in the table
    steamgriddb.py icon GAME [--macos] [--refresh]
                                        print the path of GAME's icon, 1024 px: drawn from its SteamGridDB logo
                                        (packaging/logo_icon.swift; the logo is fetched once, then kept in build-icons/),
                                        else the Linux icon packaging/linux/pkg/<fallback>.png. --macos: macOS's
                                        rounded-square shape; without it, the full square iOS rounds itself

The key comes from $STEAMGRIDDB_API_KEY, else ~/.config/namco-2x-systems/steamgriddb.key (what `key` writes, mode 600).
Get one at https://www.steamgriddb.com/profile/preferences/api. Without a key, or for a game with no id, `icon` gives the
Linux icon and the build goes on. The logos are the SteamGridDB artists' work: they stay in build-icons/
(ignored by git) and in the apps you build, never in the repository.
"""
import getpass
import json
import os
import subprocess
import sys
import time
import urllib.error
import urllib.parse
import urllib.request

TOP = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
TABLE = os.path.join(TOP, 'packaging', 'steamgriddb.tsv')
CACHE = os.path.join(TOP, 'build-icons')
KEYFILE = os.path.expanduser('~/.config/namco-2x-systems/steamgriddb.key')
API = 'https://www.steamgriddb.com/api/v2'
SIZE = 1024                               # the icon every Apple size is made from (logo_icon.swift's)


def log(*a):
    print(*a, file=sys.stderr)


def read_table():
    head, rows = [], []
    for line in open(TABLE):
        if line.startswith('#') or line.startswith('game\t') or not line.strip():
            head.append(line)
            continue
        game, gid, logo, fallback, year, title = line.rstrip('\n').split('\t')
        rows.append(dict(game=game, id=gid, logo=logo, fallback=fallback, year=int(year), title=title))
    return head, rows


def write_table(head, rows):
    with open(TABLE, 'w') as f:
        f.writelines(head)
        for r in rows:
            f.write('\t'.join([r['game'], r['id'], r['logo'], r['fallback'], str(r['year']), r['title']]) + '\n')


def api_key():
    k = os.environ.get('STEAMGRIDDB_API_KEY', '').strip()
    if not k and os.path.exists(KEYFILE):
        k = open(KEYFILE).read().strip()
    return k


def get(url, key=None):
    req = urllib.request.Request(url, headers={'User-Agent': 'namco-2x-systems-build/1'})
    if key:
        req.add_header('Authorization', 'Bearer ' + key)
    with urllib.request.urlopen(req, timeout=30) as r:
        return r.read()


def api(path, key, **q):
    url = API + path + ('?' + urllib.parse.urlencode(q) if q else '')
    j = json.loads(get(url, key))
    if not j.get('success'):
        raise RuntimeError('SteamGridDB: %s' % j.get('errors'))
    return j['data']


def cmd_key(args):
    k = sys.stdin.read().strip() if not sys.stdin.isatty() else getpass.getpass('SteamGridDB API key: ').strip()
    if not k:
        sys.exit('no key given')
    try:
        api('/search/autocomplete/' + urllib.parse.quote('ridge racer'), k)
    except urllib.error.HTTPError as e:
        sys.exit('SteamGridDB refused the key (HTTP %d); nothing stored' % e.code)
    os.makedirs(os.path.dirname(KEYFILE), exist_ok=True)
    fd = os.open(KEYFILE, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    os.write(fd, (k + '\n').encode())
    os.close(fd)
    os.chmod(KEYFILE, 0o600)
    log('key checked and stored in %s' % KEYFILE)


def norm(s):
    s = s.lower().replace(' ii', ' 2').replace(':', ' ').replace('-', ' ')
    return ' '.join(s.split())


def cmd_lookup(args):
    key = api_key() or sys.exit('no SteamGridDB API key: run  packaging/steamgriddb.py key')
    write, everything = '--write' in args, '--all' in args
    want = [a for a in args if not a.startswith('--')]
    head, rows = read_table()
    changed = False
    for r in rows:
        if want and r['game'] not in want:
            continue
        if r['id'] and not everything and not want:
            continue
        found = api('/search/autocomplete/' + urllib.parse.quote(r['title']), key)
        cands = [(g, time.gmtime(g['release_date']).tm_year if g.get('release_date') else None) for g in found]
        # the best: the same name, then the release year nearest the arcade's (home versions came later)
        same = [c for c in cands if norm(c[0]['name']) == norm(r['title'])]
        pick = min(same, key=lambda c: abs((c[1] or 9999) - r['year'])) if same else None
        log('%-10s %-17s (%d)' % (r['game'], r['title'], r['year']))
        for g, y in cands[:8]:
            log('    %s %8d  %s (%s)' % ('*' if pick and g is pick[0] else ' ', g['id'], g['name'], y or '?'))
        if not cands:
            log('    (nothing found)')
        if pick and write and r['id'] != str(pick[0]['id']):
            r['id'] = str(pick[0]['id'])
            changed = True
    if changed:
        write_table(head, rows)
        log('wrote %s' % os.path.relpath(TABLE, TOP))
    elif not write:
        log('(* = the match --write would take; check it on https://www.steamgriddb.com/game/<id>)')


def best_logo(gid, key, pinned=''):
    """the SteamGridDB logo to draw the icon from: the table's `logo` id if it has one; else official before custom,
    then the one that comes out largest in the icon's logo box (a wide logo comes out thin) without being blown up past
    its own pixels"""
    items = [i for i in api('/logos/game/%s' % gid, key, types='static', mimes='image/png', nsfw='false', humor='false')
             if i.get('width') and i.get('height') and not i.get('nsfw') and not i.get('humor') and not i.get('epilepsy')]
    if pinned:
        items = [i for i in items if str(i['id']) == pinned]
        if not items:
            raise RuntimeError('logo %s is not among game %s\'s logos any more' % (pinned, gid))
    def fit(i):
        bw, bh = 0.84 * SIZE, 0.62 * SIZE         # logo_icon.swift's box
        sc = min(bw / i['width'], bh / i['height'])
        area = i['width'] * sc * i['height'] * sc
        return (i.get('style') == 'official', area * min(1.0, 1 / sc), i.get('score', 0), i['width'])
    return max(items, key=fit) if items else None


def logo_icon_tool():
    """packaging/logo_icon.swift, compiled once into build-icons/"""
    srcf = os.path.join(TOP, 'packaging', 'logo_icon.swift')
    exe = os.path.join(CACHE, '.logo_icon')
    if not os.path.exists(exe) or os.path.getmtime(exe) < os.path.getmtime(srcf):
        os.makedirs(CACHE, exist_ok=True)
        subprocess.check_call(['xcrun', 'swiftc', '-O', srcf, '-o', exe])
    return exe


def cmd_icon(args):
    refresh, macos = '--refresh' in args, '--macos' in args
    games = [a for a in args if not a.startswith('--')]
    if len(games) != 1:
        sys.exit('usage: steamgriddb.py icon GAME [--macos] [--refresh]')
    game = games[0]
    _, rows = read_table()
    r = next((r for r in rows if r['game'] == game), None) or sys.exit('unknown game %s (see %s)' % (game, TABLE))
    fallback = os.path.join(TOP, 'packaging', 'linux', 'pkg', r['fallback'] + '.png')
    logo = os.path.join(CACHE, game + '-logo.png')
    out = os.path.join(CACHE, game + ('-macos' if macos else '') + '.png')
    tool_src = os.path.join(TOP, 'packaging', 'logo_icon.swift')
    credit = os.path.join(CACHE, game + '.txt')
    pinned_ok = not r['logo'] or (os.path.exists(credit) and '/logo/%s ' % r['logo'] in open(credit).read())
    if (os.path.exists(out) and not refresh and pinned_ok and os.path.getmtime(out) >= os.path.getmtime(tool_src)
            and os.path.exists(logo) and os.path.getmtime(out) >= os.path.getmtime(logo)):
        print(out)
        return
    try:
        credit = os.path.join(CACHE, game + '.txt')
        stale = r['logo'] and (not os.path.exists(credit) or '/logo/%s ' % r['logo'] not in open(credit).read())
        if refresh or stale or not os.path.exists(logo):
            key = api_key()
            if not r['id'] or not key:
                log('    icon: %s (%s)' % (os.path.relpath(fallback, TOP),
                                           'no SteamGridDB id for %s' % game if not r['id'] else 'no SteamGridDB API key'))
                print(fallback)
                return
            i = best_logo(r['id'], key, r['logo'])
            if not i:
                raise RuntimeError('SteamGridDB has no logo for game %s' % r['id'])
            os.makedirs(CACHE, exist_ok=True)
            with open(logo + '.tmp', 'wb') as f:
                f.write(get(i['url']))
            os.replace(logo + '.tmp', logo)
            with open(credit, 'w') as f:            # where the logo came from (and which), for the credits
                f.write('%s\nhttps://www.steamgriddb.com/logo/%s by %s\n' % (r['title'], i['id'],
                                                                          (i.get('author') or {}).get('name', '?')))
            log('    logo: SteamGridDB logo %d (%dx%d)' % (i['id'], i['width'], i['height']))
        subprocess.check_call([logo_icon_tool(), logo, out] + (['--macos'] if macos else []))
        log('    icon: drawn from the logo -> %s' % os.path.relpath(out, TOP))
        print(out)
    except (urllib.error.URLError, RuntimeError, subprocess.CalledProcessError, OSError, ValueError) as e:
        log('    icon: %s (SteamGridDB logo failed: %s)' % (os.path.relpath(fallback, TOP), e))
        print(fallback)


def main():
    if len(sys.argv) < 2 or sys.argv[1] not in ('key', 'lookup', 'icon'):
        sys.exit(__doc__)
    {'key': cmd_key, 'lookup': cmd_lookup, 'icon': cmd_icon}[sys.argv[1]](sys.argv[2:])


if __name__ == '__main__':
    main()
