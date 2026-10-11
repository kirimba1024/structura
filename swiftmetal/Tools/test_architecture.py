import importlib.util
import unittest
from pathlib import Path


path = Path(__file__).with_name("check-architecture.py")
spec = importlib.util.spec_from_file_location("architecture", path)
architecture = importlib.util.module_from_spec(spec)
spec.loader.exec_module(architecture)


class ArchitectureTests(unittest.TestCase):
    def test_canonical_game_values_reject_numeric_copies_but_allow_messages(self):
        source = {architecture.SOURCE / "App/Example.swift": 'let version = 3955\nlet bound = 30_000_000\n'}
        problems = architecture.violations(source)
        self.assertTrue(any("MinecraftTarget.dataVersion" in item for item in problems))
        self.assertTrue(any("WorldLimits" in item for item in problems))
        self.assertEqual(architecture.violations({architecture.SOURCE / "Minecraft/Target.swift": 'let version = 3955\nlet bound = 30_000_000\n'}), [])
        self.assertEqual(architecture.violations({architecture.SOURCE / "App/Message.swift": 'let message = "3955 30_000_000"\n'}), [])

    def check(self, sources, baseline=None):
        return architecture.violations({architecture.SOURCE / path: text for path, text in sources.items()}, baseline)

    def test_formats_and_document_cannot_depend_on_storage_even_with_a_baseline(self):
        sources = {
            "WorldIO/Store.swift": "struct Store {}",
            "Formats/Codec.swift": "struct Codec { let store: Store }",
            "Document/State.swift": "struct State { let store: Store }",
        }
        baseline = {"dependencies": {
            "Formats/Codec.swift": {"WorldIO": ["Store"]},
            "Document/State.swift": {"WorldIO": ["Store"]},
        }}
        problems = self.check(sources, baseline)
        self.assertEqual(len(problems), 2)
        self.assertTrue(all("WorldIO types: Store" in problem for problem in problems))

    def test_nested_data_files_keep_their_owner(self):
        problems = self.check({
            "App/Editor.swift": "class Editor {}",
            "Document/Selection/State.swift": "struct State { let editor: Editor }",
        })
        self.assertEqual(len(problems), 1)
        self.assertIn("depends on App types: Editor", problems[0])

    def test_attributed_and_scoped_ui_imports_are_rejected(self):
        problems = self.check({"Geometry/Shape.swift": "@preconcurrency import struct AppKit.NSPoint\nstruct Shape {}"})
        self.assertEqual(len(problems), 1)
        self.assertIn("imports UI/GPU modules: AppKit", problems[0])

    def test_numeric_parts_cannot_own_a_scheduler_or_renderer(self):
        problems = self.check({
            "Streaming/Scheduler.swift": "actor Scheduler {}",
            "Rendering/Renderer.swift": "actor Renderer {}",
            "Geometry/Mesh.swift": "struct Mesh { let scheduler: Scheduler; let renderer: Renderer }",
        })
        self.assertEqual(len(problems), 2)

    def test_executor_does_not_depend_on_document_data(self):
        problems = self.check({
            "Document/Page.swift": "struct Page {}",
            "Execution/Worker.swift": "class Worker { let page: Page }",
        })
        self.assertEqual(len(problems), 1)
        self.assertIn("depends on Document types: Page", problems[0])

    def test_delivery_and_diagnostics_can_use_headless_values(self):
        problems = self.check({
            "Model/Page.swift": "struct Page {}",
            "Geometry/MapFrame.swift": "struct MapFrame { let page: Page }",
            "Streaming/Status.swift": "struct Status {}",
            "Streaming/Map.swift": "actor WorldMap { let frame: MapFrame }",
            "Diagnostics/Report.swift": "struct Report { let page: Page }",
            "App/Scene.swift": "class Scene { let map: WorldMap }",
        })
        self.assertEqual(problems, [])

    def test_model_remains_a_leaf_even_with_an_exception(self):
        problems = self.check({
            "Document/Page.swift": "struct Page {}",
            "Model/State.swift": "struct State { let page: Page }",
        }, {"dependencies": {"Model/State.swift": ["Document.Page"]}})
        self.assertEqual(len(problems), 1)
        self.assertIn("depends on Document types: Page", problems[0])

    def test_known_dependencies_do_not_allow_new_files_or_symbols(self):
        baseline = {"dependencies": {"Resources/Old.swift": ["Geometry.Shape"]}}
        problems = self.check({
            "Geometry/Shapes.swift": "struct Shape {}\nstruct Mesh {}",
            "Resources/Old.swift": "struct Old { let shape: Shape; let mesh: Mesh }",
            "Resources/New.swift": "struct New { let shape: Shape }",
        }, baseline)
        self.assertEqual(len(problems), 2)
        self.assertIn("depends on Geometry types: Shape", problems[0])
        self.assertIn("depends on Geometry types: Mesh, Shape", problems[1])

    def test_reverse_dependency_is_rejected(self):
        problems = self.check({
            "Document/Page.swift": "struct Page {}",
            "Geometry/Mesh.swift": "struct Mesh { let page: Page }",
        })
        self.assertEqual(len(problems), 1)

    def test_geometry_cannot_use_document_types_even_with_a_legacy_exception(self):
        problems = self.check({
            "Document/Patch.swift": "struct Patch {}",
            "Geometry/Fill.swift": "struct Fill { let patch: Patch }",
        }, {"dependencies": {"Geometry/Fill.swift": ["Document.Patch"]}})
        self.assertEqual(problems, ["Geometry/Fill.swift depends on Document types: Patch"])

    def test_literals_and_nested_comments_do_not_create_dependencies(self):
        problems = self.check({
            "App/Editor.swift": "class Editor {}",
            "Model/Page.swift": 'struct Page {}\n// Editor\n/* Editor /* import Metal */ */\nlet label = #"Editor"#\nlet detail = """\nEditor\n"""',
        })
        self.assertEqual(problems, [])

    def test_interpolations_keep_dependencies_including_nested_raw_strings(self):
        problems = self.check({
            "App/Editor.swift": "class Editor {}",
            "Model/Page.swift": r'let label = ##"Ignored \##(function(#"\#(Editor.self)"#))"##',
        })
        self.assertEqual(len(problems), 1)
        self.assertIn("depends on App types: Editor", problems[0])

    def test_escaped_interpolation_does_not_create_dependencies(self):
        problems = self.check({
            "App/Editor.swift": "class Editor {}",
            "Model/Page.swift": r'let label = "Ignored \\(Editor.self)"',
        })
        self.assertEqual(problems, [])

    def test_top_level_helpers_and_aliases_have_owners(self):
        problems = self.check({
            "Document/Helpers.swift": "func pageIndex() -> Int { 0 }\ntypealias PageID = Int",
            "Model/State.swift": "struct State { let id: PageID = pageIndex() }",
        })
        self.assertEqual(len(problems), 1)
        self.assertIn("PageID, pageIndex", problems[0])

    def test_foreign_extensions_require_the_exact_known_site(self):
        sources = {
            "Model/Page.swift": "struct Page {}",
            "Document/Old.swift": "extension Page {}",
            "Document/New.swift": "extension Page {}",
        }
        problems = self.check(sources, {"extensions": {"Document/Old.swift": ["Page"]}})
        self.assertEqual(problems, ["Document/New.swift extends foreign type: Page"])

    def test_new_work_pools_cannot_hide_next_to_an_existing_pool(self):
        problems = self.check({
            "Execution/WorkPool.swift": "class WorkPool {}",
            "App/Jobs.swift": 'let first = WorkPool ()\nlet second = WorkPool( )\nlet label = "WorkPool()"',
        }, {"workPools": {"App/Jobs.swift": 1}})
        self.assertEqual(problems, ["App/Jobs.swift creates 2 WorkPool instances (baseline: 1)"])

    def test_new_observable_objects_are_rejected(self):
        problems = self.check({
            "App/Models.swift": "final class Old: ObservableObject {}\nfinal class New: NSObject, ObservableObject {}",
        }, {"observableObjects": {"App/Models.swift": ["Old"]}})
        self.assertEqual(problems, ["App/Models.swift adds ObservableObject: New"])

    def test_multiline_conformance_and_scoped_extension_are_checked(self):
        problems = self.check({
            "Model/Page.swift": "struct Page {}",
            "App/State.swift": "@MainActor\nfinal class State:\n    NSObject,\n    ObservableObject {}\npublic extension Page {}",
        })
        self.assertEqual(problems, ["App/State.swift extends foreign type: Page", "App/State.swift adds ObservableObject: State"])

    def test_indirect_enums_have_an_owner(self):
        problems = self.check({
            "WorldIO/Tag.swift": "indirect enum Tag { case list([Tag]) }",
            "Model/State.swift": "struct State { let tag: Tag }",
        })
        self.assertEqual(len(problems), 1)
        self.assertIn("depends on WorldIO types: Tag", problems[0])

    def test_single_target_requires_unique_swift_filenames(self):
        problems = self.check({
            "Model/Height.swift": "struct Height {}",
            "WorldIO/Height.swift": "struct HeightReader {}",
        })
        self.assertEqual(problems, ["Duplicate Swift filename: Model/Height.swift, WorldIO/Height.swift"])

    def test_pruning_only_removes_resolved_exceptions(self):
        known = {
            "schema": 1,
            "dependencies": {"old": ["Geometry.Shape", "Geometry.Mesh"]},
            "extensions": {"old": ["Page"]},
            "workPools": {"old": 2},
            "observableObjects": {"old": ["Old"]},
        }
        current = {
            "dependencies": {"old": ["Geometry.Shape"], "new": ["Geometry.Mesh"]},
            "extensions": {"new": ["Page"]},
            "workPools": {"old": 1, "new": 3},
            "observableObjects": {"old": ["Old", "New"]},
        }
        result = architecture.prune(known, current)
        self.assertEqual(result["dependencies"], {"old": ["Geometry.Shape"]})
        self.assertEqual(result["extensions"], {})
        self.assertEqual(result["workPools"], {"old": 1})
        self.assertEqual(result["observableObjects"], {"old": ["Old"]})
        current["workPools"]["old"] = 4
        self.assertEqual(architecture.prune(known, current)["workPools"], {"old": 2})

    def test_graph_reports_only_mutually_reachable_groups(self):
        edges = {"App": {"Document"}, "Document": {"Geometry"}, "Geometry": {"Document", "Model"}, "Model": set()}
        self.assertEqual(architecture.cycles(edges), [["Document", "Geometry"]])

    def test_allowed_directions_form_an_acyclic_graph(self):
        self.assertEqual(architecture.cycles(architecture.ALLOWED), [])


if __name__ == "__main__":
    unittest.main()
