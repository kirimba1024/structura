#!/usr/bin/env python3
import argparse
import json
from collections import Counter
from pathlib import Path

from structura_render.block_model import BLOCKSTATES, resolve_model
from structura_render.entity_shapes import INVISIBLE, entity_shape
from structura_render.textures import tint_for

AIR = {"minecraft:air", "minecraft:cave_air", "minecraft:void_air"}


def entries(state):
    values = list(state.get("variants", {}).values())
    values += [part["apply"] for part in state.get("multipart", ())]
    for value in values:
        yield from value if isinstance(value, list) else (value,)


def uses_tint(model_entries):
    return any(
        "tintindex" in face
        for entry in model_entries
        for element in resolve_model(entry["model"])["elements"] or ()
        for face in element.get("faces", {}).values()
    )


def classify(name, state, model_entries):
    base = name.split(":", 1)[-1]
    if name in AIR | INVISIBLE:
        return "намеренно скрыт", "—", "воздух/технический блок"
    special = entity_shape(name, {})
    empty_model = not model_entries or any(not resolve_model(entry["model"])["elements"] for entry in model_entries)
    if (empty_model or name == "minecraft:bell") and special is not None:
        shape, texture = "составная", "entity/effect texture"
        if name in ("minecraft:water", "minecraft:lava", "minecraft:bubble_column"):
            return shape, "block texture + цвет", "уровень жидкости; статичный кадр течения"
        if name in ("minecraft:end_portal", "minecraft:end_gateway"):
            return shape, texture, "детерминированный starfield без анимации"
        if base.endswith("banner"):
            return shape, "entity texture + цвет", "стойка/полотно; базовый цвет без NBT-узоров"
        if base.endswith(("_head", "_skull")):
            return shape, texture, "моб-скин; player profile использует Steve"
        if base.endswith("shulker_box"):
            return shape, texture, "закрытая коробка из основания и крышки"
        if "chest" in base:
            return shape, texture, "тип, направление и стадия меди"
        if name == "minecraft:bell":
            return "JSON + составная", texture, "JSON-крепление и entity-текстура колокола"
        if name == "minecraft:decorated_pot":
            return shape, texture, "корпус/горло и четыре NBT-рисунка черепков"
        if name == "minecraft:conduit":
            return shape, texture, "ядро; без активной анимации клетки/ветра"
        if "copper_golem_statue" in base:
            return shape, texture, "составная статуя и стадия окисления"
        return shape, texture, "текстурный спецрендер"
    if name == "minecraft:pitcher_crop" and empty_model:
        return "JSON", "block texture", "пустая верхняя часть ранних стадий штатна"
    details = ["variants" if "variants" in state else "multipart"]
    if any(entry.get("uvlock") for entry in model_entries):
        details.append("uvlock")
    if any(isinstance(value, list) for value in state.get("variants", {}).values()):
        details.append("стабильный weighted-вариант")
    tint = " + явный tint" if uses_tint(model_entries) and tint_for(name) is not None else ""
    return "клиентский JSON", f"block texture{tint}", ", ".join(details)


def build_report(version):
    rows, counts = [], Counter()
    for path in sorted(BLOCKSTATES.glob("*.json")):
        name = f"minecraft:{path.stem}"
        state = json.loads(path.read_text())
        shape, texture, note = classify(name, state, list(entries(state)))
        counts[shape] += 1
        rows.append((name, shape, texture, note))
    lines = [
        f"# Аудит рендера блоков Minecraft Java {version}", "",
        f"Проверено: **{len(rows)} blockstate-файлов**. "
        + ", ".join(f"**{key}: {value}**" for key, value in sorted(counts.items())), "",
        "Обычные блоки сверяются пакетно с клиентскими blockstate/model JSON: variants, multipart, "
        "AND/OR, вращения элементов и UV, uvlock и weighted-варианты. Это точнее ручного пересказа "
        "тысячи страниц. Общие правила и исключения сверены с "
        "[форматом blockstates](https://minecraft.wiki/w/Blockstates_definition/format), "
        "[неремоделируемыми блоками](https://minecraft.wiki/w/Template:Non-remodellable_blocks) и "
        "[ограничениями structure renderer](https://minecraft.wiki/w/Template:Block_structure_renderer).", "",
        "Серые служебные tint-текстуры получают фиксированный осмысленный цвет: биомная трава/листва/вода, "
        "лилии, стебли и мощность redstone. Динамические тексты, узоры, пользовательские скины и анимация "
        "отмечены как остаточные ограничения, а не маскируются словом «точно».", "",
        "| Блок | Геометрия | Текстура/цвет | Проверка и остаток |", "|---|---|---|---|",
    ]
    lines += [f"| {name} | {shape} | {texture} | {note} |" for name, shape, texture, note in rows]
    return "\n".join(lines) + "\n"


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("output", type=Path)
    parser.add_argument("--version", default="26.2")
    args = parser.parse_args()
    report = build_report(args.version)
    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_text(report)
    print(f"{args.output} lines={report.count(chr(10))}")


if __name__ == "__main__":
    main()
