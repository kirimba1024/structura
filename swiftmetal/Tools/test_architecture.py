import importlib.util
import unittest
from pathlib import Path


path = Path(__file__).with_name("check-architecture.py")
spec = importlib.util.spec_from_file_location("architecture", path)
architecture = importlib.util.module_from_spec(spec)
spec.loader.exec_module(architecture)


class ArchitectureTests(unittest.TestCase):
    def check(self, sources):
        return architecture.violations({architecture.SOURCE / path: text for path, text in sources.items()})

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
            "Document/Page.swift": "struct Page {}",
            "Geometry/MapFrame.swift": "struct MapFrame { let page: Page }",
            "Streaming/Status.swift": "struct Status {}",
            "Streaming/Map.swift": "actor WorldMap { let frame: MapFrame }",
            "Diagnostics/Report.swift": "struct Report { let status: Status }",
            "App/Scene.swift": "class Scene { let map: WorldMap }",
        })
        self.assertEqual(problems, [])


if __name__ == "__main__":
    unittest.main()
