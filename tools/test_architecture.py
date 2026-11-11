import importlib.util
import unittest
from pathlib import Path


path = Path(__file__).with_name("check-architecture.py")
spec = importlib.util.spec_from_file_location("architecture", path)
architecture = importlib.util.module_from_spec(spec)
spec.loader.exec_module(architecture)


class ArchitectureTests(unittest.TestCase):
    def setUp(self):
        self.targets = architecture.read_targets()

    def path(self, relative):
        owner, name = relative.split("/", 1)
        target = self.targets[owner]
        base = architecture.MODULES / target["path"]
        if target["sources"]:
            base = base / target["sources"][0]
        return base / name

    def relative(self, path):
        return str(self.path(path).relative_to(architecture.MODULES))

    def test_canonical_game_values_reject_numeric_copies_but_allow_messages(self):
        source = {self.path("Shell/Example.swift"): 'let version = 3955\nlet bound = 30_000_000\n'}
        problems = architecture.violations(source)
        self.assertTrue(any("MinecraftTarget.dataVersion" in item for item in problems))
        self.assertTrue(any("WorldLimits" in item for item in problems))
        self.assertEqual(architecture.violations({self.path("Minecraft/Target.swift"): 'let version = 3955\nlet bound = 30_000_000\n'}), [])
        self.assertEqual(architecture.violations({self.path("Shell/Message.swift"): 'let message = "3955 30_000_000"\n'}), [])

    def check(self, sources, baseline=None):
        known = {field: {self.relative(path): value for path, value in entries.items()}
                 for field, entries in (baseline or {}).items()}
        return architecture.violations({self.path(path): text for path, text in sources.items()}, known, self.targets)

    def test_formats_and_document_cannot_depend_on_storage_even_with_a_baseline(self):
        sources = {
            "WorldFiles/Store.swift": "struct Store {}",
            "Formats/Codec.swift": "struct Codec { let store: Store }",
            "Document/State.swift": "struct State { let store: Store }",
        }
        baseline = {"dependencies": {
            "Formats/Codec.swift": {"WorldFiles": ["Store"]},
            "Document/State.swift": {"WorldFiles": ["Store"]},
        }}
        problems = self.check(sources, baseline)
        self.assertEqual(len(problems), 2)
        self.assertTrue(all("WorldFiles types: Store" in problem for problem in problems))

    def test_nested_data_files_keep_their_owner(self):
        problems = self.check({
            "Shell/Editor.swift": "class Editor {}",
            "Document/Selection/State.swift": "struct State { let editor: Editor }",
        })
        self.assertEqual(len(problems), 1)
        self.assertIn("depends on Shell types: Editor", problems[0])

    def test_attributed_and_scoped_ui_imports_are_rejected(self):
        problems = self.check({"Voxel/Shape.swift": "@preconcurrency import struct AppKit.NSPoint\nstruct Shape {}"})
        self.assertEqual(len(problems), 1)
        self.assertIn("imports UI/GPU modules: AppKit", problems[0])

    def test_numeric_parts_cannot_own_a_scheduler_or_renderer(self):
        problems = self.check({
            "Streaming/Scheduler.swift": "actor Scheduler {}",
            "Rendering/Renderer.swift": "actor Renderer {}",
            "Voxel/Mesh.swift": "struct Mesh { let scheduler: Scheduler; let renderer: Renderer }",
        })
        self.assertEqual(len(problems), 2)

    def test_executor_does_not_depend_on_document_data(self):
        problems = self.check({
            "Document/Page.swift": "struct Page {}",
            "Concurrency/Worker.swift": "class Worker { let page: Page }",
        })
        self.assertEqual(len(problems), 1)
        self.assertIn("depends on Document types: Page", problems[0])

    def test_delivery_and_diagnostics_can_use_headless_values(self):
        problems = self.check({
            "WorldModel/Page.swift": "struct Page {}",
            "Meshing/MapFrame.swift": "struct MapFrame { let page: Page }",
            "Streaming/Status.swift": "struct Status {}",
            "Streaming/Map.swift": "actor WorldMap { let frame: MapFrame }",
            "Diagnostics/Report.swift": "struct Report { let page: Page }",
            "Shell/Scene.swift": "class Scene { let map: WorldMap }",
        })
        self.assertEqual(problems, [])

    def test_editing_cannot_reintroduce_native_file_choices(self):
        problems = self.check({"Editing/Files.swift": "import AppKit\nlet panel = NSOpenPanel()\n"})
        self.assertEqual(len(problems),2)
        self.assertIn("native file choices belong to Shell composition",problems[0])
        self.assertEqual(self.check({"Shell/Files.swift": "import AppKit\nlet panel = NSOpenPanel()\n"}),[])
        self.assertEqual(self.check({"Editing/Files.swift": 'let message = "NSOpenPanel DialogPresenter"\n// NSSavePanel\n'}),[])

    def test_editing_cannot_depend_on_native_views_or_reusable_forms(self):
        problems = self.check({
            "DataUI/Form.swift": "struct Form {}",
            "Editing/State.swift": "import SwiftUI\nstruct State { let form: Form }",
        })
        self.assertEqual(len(problems), 2)
        self.assertTrue(any("imports UI/GPU modules: SwiftUI" in item for item in problems))
        self.assertTrue(any("depends on DataUI types: Form" in item for item in problems))

    def test_editing_and_inspection_cannot_depend_on_gpu_resources(self):
        problems = self.check({
            "Rendering/Preview.swift": "struct RenderPreview {}",
            "Editing/State.swift": "struct State { let preview: RenderPreview }",
            "Inspection/State.swift": "struct Target { let preview: RenderPreview }",
        })
        self.assertEqual(len(problems), 2)
        self.assertTrue(all("depends on Rendering types: RenderPreview" in item for item in problems))
        problems = self.check({"Editing/GPU.swift": "import Metal\n", "Inspection/GPU.swift": "import MetalKit\n"})
        self.assertEqual(len(problems), 2)
        self.assertTrue(all("imports UI/GPU modules" in item for item in problems))

    def test_shared_geometry_and_atlas_do_not_depend_on_local_maps(self):
        problems = self.check({
            "MapsCore/Frame.swift": "struct MapFrame {}",
            "Meshing/Raster.swift": "struct Raster { let frame: MapFrame }",
            "AtlasCore/Surface.swift": "struct Surface { let frame: MapFrame }",
        })
        self.assertEqual(len(problems), 2)
        self.assertTrue(all("depends on MapsCore types: MapFrame" in item for item in problems))

    def test_model_remains_a_leaf_even_with_an_exception(self):
        problems = self.check({
            "Document/Page.swift": "struct Page {}",
            "WorldModel/State.swift": "struct State { let page: Page }",
        }, {"dependencies": {"WorldModel/State.swift": ["Document.Page"]}})
        self.assertEqual(len(problems), 1)
        self.assertIn("depends on Document types: Page", problems[0])

    def test_known_dependencies_do_not_allow_new_files_or_symbols(self):
        baseline = {"dependencies": {"Assets/Old.swift": ["Voxel.Shape"]}}
        problems = self.check({
            "Voxel/Shapes.swift": "struct Shape {}\nstruct Mesh {}",
            "Assets/Old.swift": "struct Old { let shape: Shape; let mesh: Mesh }",
            "Assets/New.swift": "struct New { let shape: Shape }",
        }, baseline)
        self.assertEqual(len(problems), 2)
        self.assertIn("depends on Voxel types: Shape", problems[0])
        self.assertIn("depends on Voxel types: Mesh, Shape", problems[1])

    def test_reverse_dependency_is_rejected(self):
        problems = self.check({
            "Document/Page.swift": "struct Page {}",
            "Voxel/Mesh.swift": "struct Mesh { let page: Page }",
        })
        self.assertEqual(len(problems), 1)

    def test_geometry_cannot_use_document_types_even_with_a_legacy_exception(self):
        problems = self.check({
            "Document/Patch.swift": "struct Patch {}",
            "Voxel/Fill.swift": "struct Fill { let patch: Patch }",
        }, {"dependencies": {"Voxel/Fill.swift": ["Document.Patch"]}})
        self.assertEqual(problems, [self.relative("Voxel/Fill.swift")+" depends on Document types: Patch"])

    def test_literals_and_nested_comments_do_not_create_dependencies(self):
        problems = self.check({
            "Shell/Editor.swift": "class Editor {}",
            "WorldModel/Page.swift": 'struct Page {}\n// Editor\n/* Editor /* import Metal */ */\nlet label = #"Editor"#\nlet detail = """\nEditor\n"""',
        })
        self.assertEqual(problems, [])

    def test_interpolations_keep_dependencies_including_nested_raw_strings(self):
        problems = self.check({
            "Shell/Editor.swift": "class Editor {}",
            "WorldModel/Page.swift": r'let label = ##"Ignored \##(function(#"\#(Editor.self)"#))"##',
        })
        self.assertEqual(len(problems), 1)
        self.assertIn("depends on Shell types: Editor", problems[0])

    def test_escaped_interpolation_does_not_create_dependencies(self):
        problems = self.check({
            "Shell/Editor.swift": "class Editor {}",
            "WorldModel/Page.swift": r'let label = "Ignored \\(Editor.self)"',
        })
        self.assertEqual(problems, [])

    def test_top_level_helpers_and_aliases_have_owners(self):
        problems = self.check({
            "Document/Helpers.swift": "func pageIndex() -> Int { 0 }\ntypealias PageID = Int",
            "WorldModel/State.swift": "struct State { let id: PageID = pageIndex() }",
        })
        self.assertEqual(len(problems), 1)
        self.assertIn("PageID, pageIndex", problems[0])

    def test_foreign_extensions_require_the_exact_known_site(self):
        sources = {
            "WorldModel/Page.swift": "struct Page {}",
            "Document/Old.swift": "extension Page {}",
            "Document/New.swift": "extension Page {}",
        }
        problems = self.check(sources, {"extensions": {"Document/Old.swift": ["Page"]}})
        self.assertEqual(problems, [self.relative("Document/New.swift")+" extends foreign type: Page"])

    def test_new_work_pools_cannot_hide_next_to_an_existing_pool(self):
        problems = self.check({
            "Concurrency/WorkPool.swift": "class WorkPool {}",
            "Shell/Jobs.swift": 'let first = WorkPool ()\nlet second = WorkPool( )\nlet label = "WorkPool()"',
        }, {"workPools": {"Shell/Jobs.swift": 1}})
        self.assertEqual(problems, [self.relative("Shell/Jobs.swift")+" creates 2 WorkPool instances (baseline: 1)"])

    def test_new_observable_objects_are_rejected(self):
        problems = self.check({
            "Shell/Models.swift": "final class Old: ObservableObject {}\nfinal class New: NSObject, ObservableObject {}",
        }, {"observableObjects": {"Shell/Models.swift": ["Old"]}})
        self.assertEqual(problems, [self.relative("Shell/Models.swift")+" adds ObservableObject: New"])

    def test_detached_tasks_and_main_dispatch_cannot_bypass_the_scheduler_ratchet(self):
        sources = {"Shell/Jobs.swift": "Task.detached {}\nTask <Void, Never> . detached {}\nDispatchQueue . main . async {}"}
        problems = self.check(sources, {"detachedTasks": {"Shell/Jobs.swift": 1}})
        self.assertEqual(len(problems), 2)
        self.assertTrue(any("creates 2 detached tasks (baseline: 1)" in item for item in problems))
        self.assertTrue(any("creates 1 main queue dispatches" in item for item in problems))
        self.assertEqual(self.check({"Shell/Jobs.swift": 'let text = "Task.detached {}"\n// DispatchQueue.main.async {}'}), [])

    def test_metal_surface_setup_has_one_owner_and_whole_environment_is_rejected(self):
        self.assertEqual(self.check({"PixelUI/MetalSurface.swift": "let layer = CAMetalLayer()\nlet link = CAMetalDisplayLink(metalLayer: layer)"}), [])
        problems = self.check({"Shell/Canvas.swift": r"let layer = CAMetalLayer(); @Environment(\.self) var environment"})
        self.assertEqual(len(problems), 2)
        self.assertTrue(any("Metal surface setup belongs" in item for item in problems))
        self.assertTrue(any("specific environment values" in item for item in problems))

    def test_multiline_conformance_and_scoped_extension_are_checked(self):
        problems = self.check({
            "WorldModel/Page.swift": "struct Page {}",
            "Shell/State.swift": "@MainActor\nfinal class State:\n    NSObject,\n    ObservableObject {}\npublic extension Page {}",
        })
        self.assertEqual(problems, [self.relative("Shell/State.swift")+" extends foreign type: Page", self.relative("Shell/State.swift")+" adds ObservableObject: State"])

    def test_indirect_enums_have_an_owner(self):
        problems = self.check({
            "WorldFiles/Tag.swift": "indirect enum Tag { case list([Tag]) }",
            "WorldModel/State.swift": "struct State { let tag: Tag }",
        })
        self.assertEqual(len(problems), 1)
        self.assertIn("depends on WorldFiles types: Tag", problems[0])

    def test_single_target_requires_unique_swift_filenames(self):
        problems = self.check({
            "WorldModel/First/Height.swift": "struct Height {}",
            "WorldModel/Second/height.swift": "struct HeightReader {}",
        })
        paths = sorted([self.relative("WorldModel/First/Height.swift"), self.relative("WorldModel/Second/height.swift")])
        self.assertEqual(problems, ["Duplicate Swift filename: " + ", ".join(paths)])

    def test_separate_targets_can_use_the_same_swift_filename(self):
        self.assertEqual(self.check({
            "WorldModel/Height.swift": "struct Height {}",
            "WorldFiles/Height.swift": "struct HeightReader {}",
        }), [])

    def test_pruning_only_removes_resolved_exceptions(self):
        known = {
            "schema": 2,
            "dependencies": {"old": ["Voxel.Shape", "Voxel.Mesh"]},
            "extensions": {"old": ["Page"]},
            "workPools": {"old": 2},
            "observableObjects": {"old": ["Old"]},
        }
        current = {
            "dependencies": {"old": ["Voxel.Shape"], "new": ["Voxel.Mesh"]},
            "extensions": {"new": ["Page"]},
            "workPools": {"old": 1, "new": 3},
            "observableObjects": {"old": ["Old", "New"]},
        }
        result = architecture.prune(known, current)
        self.assertEqual(result["dependencies"], {"old": ["Voxel.Shape"]})
        self.assertEqual(result["extensions"], {})
        self.assertEqual(result["workPools"], {"old": 1})
        self.assertEqual(result["observableObjects"], {"old": ["Old"]})
        current["workPools"]["old"] = 4
        self.assertEqual(architecture.prune(known, current)["workPools"], {"old": 2})

    def test_graph_reports_only_mutually_reachable_groups(self):
        edges = {"Shell": {"Document"}, "Document": {"Voxel"}, "Voxel": {"Document", "WorldModel"}, "WorldModel": set()}
        self.assertEqual(architecture.cycles(edges), [["Document", "Voxel"]])

    def test_declared_target_graph_and_real_paths_are_reported(self):
        sources = {self.path("Voxel/Shape.swift"): "struct Shape {}",
                   self.path("Meshing/Mesh.swift"): "struct Mesh { let shape: Shape }",
                   architecture.MODULES / "Features/Editing/Composition/Panel.swift": "struct Panel {}"}
        files = architecture.analyze(sources, self.targets)
        report = architecture.report(files, self.targets)
        self.assertEqual(report["dependencies"]["Meshing"], sorted(self.targets["Meshing"]["dependencies"]))
        self.assertEqual(report["references"]["Meshing"], ["Voxel"])
        self.assertEqual(report["owners"]["Features/Editing/Composition/Panel.swift"], "Shell")
        self.assertEqual(report["owners"]["Engine/Voxel/Sources/Shape.swift"], "Voxel")
        self.assertEqual(report["cycles"], [])
        self.assertNotIn("Geometry", report["dependencies"])

    def test_declaring_an_edge_does_not_remove_a_hard_boundary(self):
        self.targets["Voxel"]["dependencies"].append("Document")
        problems = self.check({"Document/Page.swift": "struct Page {}",
                               "Voxel/Shape.swift": "struct Shape { let page: Page }"})
        self.assertEqual(len(problems), 1)
        self.assertIn("depends on Document types: Page", problems[0])

    def test_cache_cannot_depend_on_delivery_inside_the_same_target(self):
        problems = self.check({"Streaming/Delivery/Scheduler.swift": "actor Scheduler {}",
                               "Streaming/Cache/Packet.swift": "struct Packet { let scheduler: Scheduler }"})
        self.assertEqual(problems, [self.relative("Streaming/Cache/Packet.swift")+" depends on Streaming delivery types: Scheduler"])

    def test_undeclared_source_has_no_owner(self):
        path = architecture.MODULES / "Unlisted/Value.swift"
        self.assertEqual(architecture.violations({path: "struct Value {}"}, targets=self.targets),
                         ["Unlisted/Value.swift has no declared owner"])


if __name__ == "__main__":
    unittest.main()
