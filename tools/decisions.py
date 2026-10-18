import argparse
from pathlib import Path
import re

from package_targets import ROOT


INDEX = Path("docs/decisions/README.md")


def read_decisions(root=ROOT):
    decisions, numbers = [], set()
    for path in sorted((root / "docs/decisions").glob("[0-9][0-9][0-9][0-9]-*.md")):
        number = path.name[:4]
        if number in numbers:
            raise ValueError(f"Duplicate decision number: {number}")
        numbers.add(number)
        text = path.read_text()
        lines = [line.strip() for line in text.splitlines() if line.strip()]
        heading = next((index for index, line in enumerate(lines) if line.startswith("# ")), None)
        if heading is None or not lines[heading][2:].strip():
            raise ValueError(f"Missing decision heading: {path.relative_to(root)}")
        title = re.sub(r"^" + number + r"(?=\s|[.:—–-]|$)\s*[.:—–-]?\s*", "", lines[heading][2:].strip())
        metadata = lines[heading + 1] if heading + 1 < len(lines) else ""
        status = re.fullmatch(r"Статус:[ \t]*(\S.*)", metadata)
        decisions.append({"number": number, "title": title, "status": status[1].strip() if status else "—",
                          "path": path, "text": text})
    return decisions


def decision_index(root=ROOT):
    def escape(value):
        return value.replace("\\", "\\\\").replace("|", "\\|").replace("[", "\\[").replace("]", "\\]")

    lines = ["# Решения", "",
             "Индекс генерируется из файлов: `python3 tools/agent-map.py --write` из корня.",
             "Свежесть проверяет `./dev check --quick`. Поиск по всему тексту: `./dev decisions <слова>`.",
             "Статус берётся из строки «Статус:» сразу после заголовка; «—» означает, что поля нет.",
             "Условия, исключения и замены нужно читать в самом решении.", "",
             "| № | Решение | Явный статус |", "|---|---|---|"]
    for decision in read_decisions(root):
        lines.append(f"| {decision['number']} | [{escape(decision['title'])}]({decision['path'].name})"
                     f" | {escape(decision['status'])} |")
    return "\n".join(lines) + "\n"


def show_decisions(words=(), root=ROOT):
    terms = [word.casefold() for word in words]
    matches = [decision for decision in read_decisions(root)
               if all(term in decision["text"].casefold() or term in decision["path"].name.casefold() for term in terms)]
    for decision in matches:
        print(f"{decision['number']} · {decision['title']} · {decision['status']}")
        path = decision["path"].relative_to(root)
        hit = next(((number, line) for number, line in enumerate(decision["text"].splitlines(), 1)
                    if any(term in line.casefold() for term in terms)), None)
        if hit:
            number, line = hit
            excerpt = " ".join(line.split())
            print(f"  {path}:{number}: {excerpt[:200]}" + ("…" if len(excerpt) > 200 else ""))
        else:
            print(f"  {path}")
    if not matches:
        print("No decisions match: " + " ".join(words))


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("words", nargs="*")
    show_decisions(parser.parse_args().words)
