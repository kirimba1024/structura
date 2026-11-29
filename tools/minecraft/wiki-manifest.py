import argparse
import collections
import hashlib
import json
from pathlib import Path
import re
import zipfile


ROOT = Path(__file__).resolve().parents[2]
OUTPUT = ROOT / 'Modules/Engine/Assets/Sources/Wiki'
VERSION = '1.21.1'


def digest(path):
    value = hashlib.sha256()
    with path.open('rb') as stream:
        for chunk in iter(lambda: stream.read(1 << 20), b''):
            value.update(chunk)
    return value.hexdigest()


def encoded(value):
    return json.dumps(value, ensure_ascii=False, separators=(',', ':'))


def rows(values):
    return ('[\n' + ',\n'.join(encoded(value) for value in values) + '\n]\n').encode()


def inventory(client):
    registries = ROOT / 'fixtures/client-resource-ids-1.21.1.json'
    aliases_file = ROOT / 'Modules/Engine/Minecraft/Sources/EntityIdentifier.swift'
    ids = json.loads(registries.read_text())
    profiles = json.loads((ROOT / 'Modules/Engine/Assets/Sources/CreativeCatalogs.json').read_text())
    expected = next(value['clientSHA256'] for value in profiles if value['version'] == VERSION)
    client_hash = digest(client)
    if client_hash != expected:
        raise ValueError('The installed client does not match the verified Java 1.21.1 profile')
    aliases = dict(re.findall(r'"([^"\n]+)"\s*:\s*"([^"\n]+)"', aliases_file.read_text()))
    memberships = collections.defaultdict(set)
    for kind, identifiers in ids.items():
        if len(identifiers) != len(set(identifiers)):
            raise ValueError('Repeated registry identifier: ' + kind)
        for identifier in identifiers:
            memberships[identifier].add(kind)
    review = {'editorialState': 'unassigned', 'visualState': 'unreviewed', 'sources': []}
    files = {}
    with zipfile.ZipFile(client) as archive:
        language = json.loads(archive.read('assets/minecraft/lang/en_us.json'))
        if json.loads(archive.read('version.json'))['id'] != VERSION:
            raise ValueError('Wrong client version')

        def name(identifier, kind):
            namespace, path = identifier.split(':', 1)
            return language.get(kind + '.' + namespace + '.' + path,
                                path.replace('/', ' ').replace('_', ' ').title())

        def tag_members(tag, seen=()):
            if tag in seen or len(seen) >= 32:
                raise ValueError('Cyclic or excessive family tag: ' + tag)
            namespace, path = tag.split(':', 1)
            data = json.loads(archive.read('data/' + namespace + '/tags/block/' + path + '.json'))
            result = set()
            for value in data['values']:
                value = value if isinstance(value, str) else value['id']
                result.update(tag_members(value[1:], seen + (tag,)) if value.startswith('#') else [value])
            return result

        families = {tag: tag_members('minecraft:' + tag) for tag in ['planks', 'fence_gates']}
        for members in families.values():
            if not members <= set(ids['block']):
                raise ValueError('Family contains a block outside the selected registry')
        recipes = []
        by_result = collections.defaultdict(list)
        for path in sorted(archive.namelist()):
            if not path.startswith('data/minecraft/recipe/') or not path.endswith('.json'):
                continue
            raw = json.loads(archive.read(path))
            result = raw.get('result')
            result_id = result if isinstance(result, str) else result.get('id', result.get('item')) if isinstance(result, dict) else None
            reference = 'minecraft:' + path[len('data/minecraft/recipe/'):-5]
            recipe = {'recipeRef': reference, 'type': raw['type']}
            if result_id is not None:
                if result_id not in ids['item']:
                    raise ValueError('Recipe output is outside the item registry: ' + reference)
                recipe.update(resultID=result_id, count=result.get('count', 1) if isinstance(result, dict) else 1)
                by_result[result_id].append(reference)
            else:
                recipe['blocker'] = 'The client computes the result from its inputs; no fixed result is declared.'
            recipes.append(recipe)
        files['recipes.json'] = rows(recipes)
        records = []
        for identifier, kinds in sorted(memberships.items()):
            book_name = name(identifier, next(kind for kind in ['block', 'item', 'entity', 'effect'] if kind in kinds))
            groups = [sorted(kinds & {'block', 'item'})] if kinds & {'block', 'item'} else []
            groups += [[kind] for kind in ['entity', 'effect'] if kind in kinds]
            for group in groups:
                kind = group[0]
                display_kind = 'item' if 'item' in group and 'item.' + identifier.replace(':', '.') in language else kind
                display_name = name(identifier, display_kind)
                namespace, path = identifier.split(':', 1)
                record = {'resourceID': identifier, 'kinds': group, 'name': display_name,
                          'articleID': namespace + ':' + kind + '/' + path,
                          'variantID': identifier, 'bookTitles': sorted({book_name} | {name(identifier, value) for value in group}),
                          'aliases': [], 'recipeRefs': by_result[identifier] if 'item' in group else [],
                          'relatedIDs': [], 'review': review}
                if kind == 'entity':
                    record['aliases'] = sorted({value for alias, target in aliases.items() if target == identifier
                                                for value in [alias, name(alias, 'entity')]})
                for tag, members in families.items():
                    if 'block' in group and identifier in members:
                        topic = 'planks' if tag == 'planks' else 'fence_gate'
                        record.update(articleID='minecraft:topic/' + topic, familyID='minecraft:' + tag)
                records.append(record)
        for kind, filename in [('block', 'blocks.json'), ('item', 'items.json'),
                               ('entity', 'entities.json'), ('effect', 'effects.json')]:
            files[filename] = rows([record for record in records if record['kinds'][0] == kind])
    topics = [{'articleID': 'minecraft:topic/' + path, 'title': title, 'review': review}
              for path, title in [('planks', 'Planks'), ('fence_gate', 'Fence Gate'), ('crafting', 'Crafting')]]
    topics[0]['familyID'] = 'minecraft:planks'
    topics[1]['familyID'] = 'minecraft:fence_gates'
    manifest = {'schemaVersion': 1, 'edition': 'java', 'clientVersion': VERSION, 'clientSHA256': client_hash,
                'registrySHA256': digest(registries), 'entityAliasesSHA256': digest(aliases_file),
                'resourceFiles': ['blocks.json', 'items.json', 'entities.json', 'effects.json'],
                'recipeFile': 'recipes.json', 'topics': topics,
                'files': {filename: hashlib.sha256(data).hexdigest() for filename, data in files.items()}}
    files['manifest.json'] = (json.dumps(manifest, ensure_ascii=False, indent=2) + '\n').encode()
    if any(len(data) > 512 << 10 for data in files.values()):
        raise ValueError('A Wiki resource exceeds the repository file budget')
    return files, {'uniqueResourceIDs': len(memberships), 'resourceRecords': len(records),
                   'registryMemberships': sum(map(len, ids.values())), 'registryCounts': {k: len(v) for k, v in ids.items()},
                   'plannedArticles': len({record['articleID'] for record in records} | {topic['articleID'] for topic in topics}),
                   'recipes': len(recipes), 'dynamicRecipes': sum('resultID' not in value for value in recipes),
                   'acceptedResources': 0, 'bytes': sum(map(len, files.values()))}


def verify(files, output):
    expected = json.loads(files['manifest.json'])
    current = json.loads((output / 'manifest.json').read_text())
    for key in ['schemaVersion', 'edition', 'clientVersion', 'clientSHA256', 'registrySHA256', 'entityAliasesSHA256']:
        if current.get(key) != expected[key]:
            raise ValueError('The bundled inventory source differs: ' + key)
    for filename, checksum in current['files'].items():
        if Path(filename).name != filename or '..' in filename:
            raise ValueError('Unsafe Wiki resource path')
        path = output / filename
        if path.stat().st_size > 512 << 10 or digest(path) != checksum:
            raise ValueError('The bundled inventory checksum differs: ' + filename)

    def native(records):
        return {tuple([value['resourceID'], *value['kinds']]):
                {key: item for key, item in value.items() if key not in {'review', 'relatedIDs', 'articleID', 'familyID'}}
                for value in records}

    records = [record for name in current['resourceFiles'] for record in json.loads((output / name).read_text())]
    original = [record for name in expected['resourceFiles'] for record in json.loads(files[name])]
    counts = collections.Counter((record['name'], tuple(record['kinds'])) for record in original)
    actual, wanted = native(records), native(original)

    def matches(record, baseline):
        if counts[baseline['name'], tuple(baseline['kinds'])] > 1:
            titles = set(record['bookTitles'])
            if record['name'] in titles and set(baseline['bookTitles']) <= titles:
                record = dict(record, name=baseline['name'], bookTitles=baseline['bookTitles'])
        return record == baseline

    changed = {'added': sorted(set(wanted) - set(actual)), 'removed': sorted(set(actual) - set(wanted)),
               'changed': sorted(key for key in set(actual) & set(wanted) if not matches(actual[key], wanted[key]))}
    if any(changed.values()) or len(actual) != len(records):
        raise ValueError('The native resource inventory differs: ' + json.dumps(changed))
    if json.loads((output / current['recipeFile']).read_text()) != json.loads(files[expected['recipeFile']]):
        raise ValueError('The native recipe inventory differs')
    return collections.Counter(record['review']['editorialState'] for record in records)


def main():
    parser = argparse.ArgumentParser(description='Inventory the installed Java 1.21.1 resources without network access')
    parser.add_argument('--client', type=Path, required=True)
    parser.add_argument('--write', action='store_true')
    args = parser.parse_args()
    files, summary = inventory(args.client)
    if args.write:
        for path in OUTPUT.glob('*.json'):
            existing = json.loads(path.read_text())
            records = existing if isinstance(existing, list) else existing.get('topics', [])
            if any(record.get('review', {'editorialState': 'unassigned', 'visualState': 'unreviewed', 'sources': []}) !=
                   {'editorialState': 'unassigned', 'visualState': 'unreviewed', 'sources': []} for record in records):
                raise ValueError('Refusing to overwrite assigned or reviewed Wiki work')
        OUTPUT.mkdir(parents=True, exist_ok=True)
        for filename, data in files.items():
            (OUTPUT / filename).write_bytes(data)
    else:
        states = verify(files, OUTPUT)
        current = json.loads((OUTPUT / 'manifest.json').read_text())
        records = [record for name in current['resourceFiles'] for record in json.loads((OUTPUT / name).read_text())]
        summary.update(editorialStates=dict(states), acceptedResources=states['accepted'],
                       plannedArticles=len({record['articleID'] for record in records} | {topic['articleID'] for topic in current['topics']}),
                       bytes=sum((OUTPUT / name).stat().st_size for name in [*current['files'], 'manifest.json']))
    print(json.dumps(summary, sort_keys=True))


if __name__ == '__main__':
    main()
