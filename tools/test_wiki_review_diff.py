import copy
import importlib.util
from pathlib import Path
import unittest


spec = importlib.util.spec_from_file_location('wiki_review_diff', Path(__file__).parent / 'minecraft/wiki-review-diff.py')
wiki = importlib.util.module_from_spec(spec)
spec.loader.exec_module(wiki)


class WikiReviewDiffTests(unittest.TestCase):
    def source(self):
        return {'profile': {'edition': 'java', 'clientVersion': '1.21.1', 'clientSHA256': 'a' * 64},
                'resources': {'item|minecraft:stick': {'articleID': 'minecraft:item/stick', 'name': 'Stick'}},
                'recipes': {'minecraft:stick': {'count': 4}},
                'articles': {'minecraft:item/stick': {'summary': 'A handle.', 'recipes': [{'recipeRef': 'minecraft:stick', 'slots': [{'index': 0}]}]}}}

    def test_ingredient_changes_require_review_even_when_the_recipe_result_is_unchanged(self):
        before = self.source()
        after = copy.deepcopy(before)
        after['articles']['minecraft:item/stick']['recipes'][0]['slots'][0]['index'] = 1
        result = wiki.compare(before, after)
        self.assertEqual(result['recipes']['changed'], [])
        self.assertEqual(result['articles']['changed'], ['minecraft:item/stick'])
        self.assertEqual(result['needsEditorialReview'], ['minecraft:item/stick'])

    def test_native_changes_and_removals_keep_the_affected_old_article_visible(self):
        before = self.source()
        after = copy.deepcopy(before)
        after['resources'] = {}
        after['recipes']['minecraft:stick']['count'] = 2
        result = wiki.compare(before, after)
        self.assertEqual(result['resources']['removed'], ['item|minecraft:stick'])
        self.assertEqual(result['recipes']['changed'], ['minecraft:stick'])
        self.assertEqual(result['needsEditorialReview'], ['minecraft:item/stick'])

    def test_profile_changes_cannot_silently_accept_unchanged_facts(self):
        before = self.source()
        self.assertEqual(wiki.compare(before, copy.deepcopy(before))['needsEditorialReview'], [])
        after = copy.deepcopy(before)
        after['profile']['clientVersion'] = '1.21.2'
        result = wiki.compare(before, after)
        self.assertTrue(result['profileChanged'])
        self.assertEqual(result['needsEditorialReview'], ['minecraft:item/stick'])
        self.assertEqual(before['profile']['clientVersion'], '1.21.1')
