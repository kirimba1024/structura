#!/usr/bin/env python3
"""Export a Structure NBT to textured USDZ, viewable natively via macOS
Quick Look (press space on the file in Finder) -- reuses render_hero.py's
own textured-mesh builder so the same blocks/shapes are covered."""
import argparse
import tempfile
from pathlib import Path

import numpy as np
from PIL import Image
from pxr import Gf, Sdf, Usd, UsdGeom, UsdShade, UsdUtils

from mc_textures import TextureBank
from render_hero import build_textured_meshes
from structlib import AIR_NAMES, Structure


def build_material(stage, root, texture_path, name="AtlasMaterial"):
    material = UsdShade.Material.Define(stage, root.AppendPath(name))
    shader = UsdShade.Shader.Define(stage, material.GetPath().AppendPath("PBRShader"))
    shader.CreateIdAttr("UsdPreviewSurface")
    shader.CreateInput("roughness", Sdf.ValueTypeNames.Float).Set(0.9)
    shader.CreateInput("metallic", Sdf.ValueTypeNames.Float).Set(0.0)
    material.CreateSurfaceOutput().ConnectToSource(shader.ConnectableAPI(), "surface")

    st_reader = UsdShade.Shader.Define(stage, material.GetPath().AppendPath("stReader"))
    st_reader.CreateIdAttr("UsdPrimvarReader_float2")
    st_reader.CreateInput("varname", Sdf.ValueTypeNames.Token).Set("st")
    st_reader.CreateOutput("result", Sdf.ValueTypeNames.Float2)

    texture = UsdShade.Shader.Define(stage, material.GetPath().AppendPath("DiffuseTexture"))
    texture.CreateIdAttr("UsdUVTexture")
    texture.CreateInput("file", Sdf.ValueTypeNames.Asset).Set(texture_path)
    texture.CreateInput("st", Sdf.ValueTypeNames.Float2).ConnectToSource(
        st_reader.ConnectableAPI(), "result",
    )
    texture.CreateInput("wrapS", Sdf.ValueTypeNames.Token).Set("clamp")
    texture.CreateInput("wrapT", Sdf.ValueTypeNames.Token).Set("clamp")
    texture.CreateOutput("rgb", Sdf.ValueTypeNames.Float3)
    texture.CreateOutput("a", Sdf.ValueTypeNames.Float)

    shader.CreateInput("diffuseColor", Sdf.ValueTypeNames.Color3f).ConnectToSource(
        texture.ConnectableAPI(), "rgb",
    )
    opacity = shader.CreateInput("opacity", Sdf.ValueTypeNames.Float)
    opacity.ConnectToSource(texture.ConnectableAPI(), "a")
    shader.CreateInput("opacityThreshold", Sdf.ValueTypeNames.Float).Set(0.5)
    return material


def add_mesh(stage, root, name, points, faces, uv, material, center):
    mesh = UsdGeom.Mesh.Define(stage, root.AppendPath(name))
    mesh.CreatePointsAttr([
        Gf.Vec3f(float(p[0] - center[0]), float(p[1] - center[1]), float(p[2] - center[2]))
        for p in points
    ])
    quads = [faces[i + 1:i + 5] for i in range(0, len(faces), 5)]
    counts = [4] * (len(quads) * 2)
    indices = []
    for quad in quads:
        indices.extend(int(v) for v in quad)
        indices.extend(int(v) for v in quad[::-1])
    mesh.CreateFaceVertexCountsAttr(counts)
    mesh.CreateFaceVertexIndicesAttr(indices)
    mesh.CreateSubdivisionSchemeAttr("none")
    mesh.CreateDoubleSidedAttr(True)
    primvars = UsdGeom.PrimvarsAPI(mesh)
    st = primvars.CreatePrimvar(
        "st", Sdf.ValueTypeNames.TexCoord2fArray, UsdGeom.Tokens.vertex,
    )
    st.Set([Gf.Vec2f(float(c[0]), float(c[1])) for c in uv])
    UsdShade.MaterialBindingAPI(mesh).Bind(material)
    return mesh


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("src")
    parser.add_argument("output")
    args = parser.parse_args()

    src = Structure(args.src)
    sx, sy, sz = src.size
    state = np.full((sx, sy, sz), -1, dtype=np.int32)
    for pos, index in src.present.items():
        if src.palette[index] not in AIR_NAMES:
            state[pos] = index
    solid = state >= 0

    index_names, index_props = {}, {}
    for index in np.unique(state[solid]):
        index = int(index)
        index_names[index] = src.palette[index]
        raw = src.palette_raw[index]
        index_props[index] = (
            {str(k): str(v) for k, v in raw["Properties"].items()}
            if "Properties" in raw else {}
        )

    bank = TextureBank()
    meshes, textured_indices = build_textured_meshes(
        src, solid, state, index_names, index_props, bank,
    )
    if not meshes:
        raise SystemExit("nothing textured -- structure may only contain unresolved blocks")
    mesh_obj, texture = meshes[0]

    with tempfile.TemporaryDirectory() as tmp:
        tmp = Path(tmp)
        texture_path = tmp / "atlas.png"
        atlas_array = texture.to_array()
        atlas_image = Image.fromarray(atlas_array)
        scale = 8
        atlas_image = atlas_image.resize(
            (atlas_image.width * scale, atlas_image.height * scale), Image.NEAREST,
        )
        atlas_image.save(texture_path)

        usda_path = tmp / "model.usda"
        stage = Usd.Stage.CreateNew(str(usda_path))
        UsdGeom.SetStageUpAxis(stage, UsdGeom.Tokens.y)
        stage.SetMetadata("metersPerUnit", 1.0)
        root = Sdf.Path("/Model")
        UsdGeom.Xform.Define(stage, root)
        stage.SetDefaultPrim(stage.GetPrimAtPath(root))

        center = np.asarray(src.size, dtype=np.float32) / 2.0
        material = build_material(stage, root, "atlas.png")
        add_mesh(
            stage, root, "Blocks",
            mesh_obj.points, mesh_obj.faces,
            mesh_obj.active_texture_coordinates, material, center,
        )
        stage.GetRootLayer().Save()

        out_path = Path(args.output).resolve()
        out_path.parent.mkdir(parents=True, exist_ok=True)
        ok = UsdUtils.CreateNewUsdzPackage(Sdf.AssetPath(str(usda_path)), str(out_path))
        if not ok:
            raise SystemExit("USDZ packaging failed")

    print(f"{args.output} points={len(mesh_obj.points)} quads={len(mesh_obj.faces) // 5}")


if __name__ == "__main__":
    main()
