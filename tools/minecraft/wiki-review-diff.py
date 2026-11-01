import argparse
import hashlib
import json
from pathlib import Path


ROOT = Path(__file__).resolve().parents[2]
BUNDLE = ROOT / 'Modules/Engine/Assets/Sources/Wiki'


def checksum(value):
    return hashlib.sha256(json.dumps(value, sort_keys=True, separators=(',', ':')).encode()).hexdigest()


def snapshot(root):
    root = root.resolve()

    def read(name, expected=None, size=None):
        path = root / name
        if not path.resolve().is_relative_to(root) or path.stat().st_size > 512 << 10:
            raise ValueError('Unsafe or oversized Wiki input: ' + name)
        data = path.read_bytes()
        if size is not None and len(data) != size:
            raise ValueError('Wiki input size differs: ' + name)
        if expected and hashlib.sha256(data).hexdigest() != expected:
            raise ValueError('Wiki input checksum differs: ' + name)
        return json.loads(data)

    header = read('manifest.json')
    if len(header['files']) > 16:
        raise ValueError('Too many Wiki inventory files')
    records = [r for name in header['resourceFiles'] for r in read(name, header['files'][name])]
    recipes = read(header['recipeFile'], header['files'][header['recipeFile']])
    index = read('catalog.json')
    if index['clientVersion'] != header['clientVersion'] or index['clientSHA256'] != header['clientSHA256']:
        raise ValueError('Mixed Wiki client profiles')
    if len(index['files']) > 256 or sum(f['bytes'] for f in index['files'].values()) > 16 << 20:
        raise ValueError('Wiki article inputs exceed the bundle budget')
    articles = [a for name, info in index['files'].items() for a in read(name, info['sha256'], info['bytes'])]
    if len({a['identity']['articleID'] for a in articles}) != len(articles) or len({r['recipeRef'] for r in recipes}) != len(recipes):
        raise ValueError('Repeated Wiki article or recipe')
    resources = {}
    for record in records:
        for kind in record['kinds']:
            key = kind + '|' + record['resourceID']
            if key in resources:
                raise ValueError('Repeated Wiki resource: ' + key)
            resources[key] = {k: v for k, v in record.items() if k != 'review'}
    return {'profile': {k: header[k] for k in ['edition', 'clientVersion', 'clientSHA256']},
            'resources': resources, 'recipes': {r['recipeRef']: r for r in recipes},
            'articles': {a['identity']['articleID']: {k: v for k, v in a.items() if k not in ['provenance', 'editorialVersion']} for a in articles}}


def changes(before, after):
    shared = before.keys() & after.keys()
    return {'added': sorted(after.keys() - before.keys()), 'removed': sorted(before.keys() - after.keys()),
            'changed': sorted(key for key in shared if checksum(before[key]) != checksum(after[key]))}


def compare(before, after):
    result = {kind: changes(before[kind], after[kind]) for kind in ['resources', 'recipes', 'articles']}
    profile_changed = before['profile'] != after['profile']
    recipes = set(result['recipes']['added'] + result['recipes']['removed'] + result['recipes']['changed'])
    affected = set(result['articles']['added'] + result['articles']['changed'])
    for key in result['resources']['added'] + result['resources']['removed'] + result['resources']['changed']:
        for source in [before, after]:
            if key in source['resources']:
                affected.add(source['resources'][key]['articleID'])
    for source in [before, after]:
        for key, article in source['articles'].items():
            if recipes.intersection(r['recipeRef'] for r in article['recipes']):
                affected.add(key)
    if profile_changed:
        affected.update(after['articles'])
    return dict(result, profileChanged=profile_changed, before=before['profile'], after=after['profile'],
                needsEditorialReview=sorted(affected),
                reviewRule='A client-profile change requires fact review for every candidate article; unchanged inventory alone does not prove unchanged behavior.')


def main():
    parser = argparse.ArgumentParser(description='Compare two prepared Wiki bundles without changing either one or contacting the network')
    parser.add_argument('candidate', type=Path)
    parser.add_argument('--base', type=Path, default=BUNDLE)
    args = parser.parse_args()
    print(json.dumps(compare(snapshot(args.base), snapshot(args.candidate)), indent=2, sort_keys=True))


if __name__ == '__main__':
    main()
