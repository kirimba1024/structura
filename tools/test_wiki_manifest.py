import hashlib
import importlib.util
import json
from pathlib import Path
import tempfile
import unittest


spec = importlib.util.spec_from_file_location('wiki_manifest', Path(__file__).parent / 'minecraft/wiki-manifest.py')
wiki = importlib.util.module_from_spec(spec)
spec.loader.exec_module(wiki)


class WikiInventoryTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory()
        self.addCleanup(self.temporary.cleanup)
        self.root = Path(self.temporary.name)
        record = {'resourceID': 'minecraft:stone', 'kinds': ['block', 'item'], 'name': 'Stone',
                  'articleID': 'minecraft:block/stone', 'variantID': 'minecraft:stone', 'bookTitles': ['Stone'],
                  'aliases': [], 'recipeRefs': [], 'relatedIDs': [], 'review': {'editorialState': 'unassigned'}}
        self.files = {'blocks.json': json.dumps([record]).encode(), 'recipes.json': b'[]'}
        header = {'schemaVersion': 1, 'edition': 'java', 'clientVersion': '1.21.1',
                  'clientSHA256': 'a'*64, 'registrySHA256': 'b'*64, 'entityAliasesSHA256': 'c'*64,
                  'resourceFiles': ['blocks.json'], 'recipeFile': 'recipes.json',
                  'files': {name: hashlib.sha256(data).hexdigest() for name, data in self.files.items()}}
        self.files['manifest.json'] = json.dumps(header).encode()
        for name, data in self.files.items():
            (self.root / name).write_bytes(data)

    def rewrite(self, records):
        data = json.dumps(records).encode()
        (self.root / 'blocks.json').write_bytes(data)
        header = json.loads(self.files['manifest.json'])
        header['files']['blocks.json'] = hashlib.sha256(data).hexdigest()
        (self.root / 'manifest.json').write_text(json.dumps(header))

    def test_native_comparison_preserves_authored_routes_reviews_and_related_links(self):
        records = json.loads(self.files['blocks.json'])
        records[0].update(articleID='minecraft:topic/stone', familyID='minecraft:stone', relatedIDs=['minecraft:item/stick'],
                          review={'editorialState': 'drafted', 'author': 'Author'})
        self.rewrite(records)
        before = (self.root / 'blocks.json').read_bytes()
        self.assertEqual(wiki.verify(self.files, self.root), {'drafted': 1})
        self.assertEqual((self.root / 'blocks.json').read_bytes(), before)

    def test_changed_native_names_and_duplicates_are_detected_even_with_updated_hashes(self):
        records = json.loads(self.files['blocks.json'])
        records[0]['name'] = 'A different resource'
        self.rewrite(records)
        with self.assertRaisesRegex(ValueError, 'native resource inventory differs'):
            wiki.verify(self.files, self.root)
        records = json.loads(self.files['blocks.json'])
        self.rewrite(records + records)
        with self.assertRaisesRegex(ValueError, 'native resource inventory differs'):
            wiki.verify(self.files, self.root)

    def test_disambiguated_variants_must_keep_the_native_book_title(self):
        records = json.loads(self.files['blocks.json'])
        records.append(dict(records[0], resourceID='minecraft:smooth_stone', variantID='minecraft:smooth_stone',
                            articleID='minecraft:block/smooth_stone'))
        self.rewrite(records)
        self.files['blocks.json'] = (self.root / 'blocks.json').read_bytes()
        self.files['manifest.json'] = (self.root / 'manifest.json').read_bytes()

        records[1].update(name='Smooth Stone', bookTitles=['Stone', 'Smooth Stone'])
        self.rewrite(records)
        self.assertEqual(wiki.verify(self.files, self.root), {'unassigned': 2})

        records[1]['bookTitles'] = ['Smooth Stone']
        self.rewrite(records)
        with self.assertRaisesRegex(ValueError, 'native resource inventory differs'):
            wiki.verify(self.files, self.root)

    def test_changed_bytes_cannot_hide_behind_editorial_flexibility(self):
        (self.root / 'blocks.json').write_bytes(b'[]')
        with self.assertRaisesRegex(ValueError, 'checksum differs'):
            wiki.verify(self.files, self.root)
