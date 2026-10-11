from pathlib import Path
import subprocess


ROOT = Path(__file__).resolve().parents[1]


def package():
    products = ROOT / "build/dev/derived/release/Build/Products/Release"
    output = ROOT / "build/package"
    output.mkdir(parents=True, exist_ok=True)
    app = output / "Structura.app"
    subprocess.run(["ditto", str(products / app.name), str(app)], check=True)
    subprocess.run(["codesign", "--force", "--deep", "--sign", "-", str(app)], check=True)
    subprocess.run(["codesign", "--verify", "--deep", "--strict", str(app)], check=True)
    subprocess.run(["ditto", "-c", "-k", "--sequesterRsrc", "--keepParent", str(app),
                    str(output / "Structura-macOS-arm64.zip")], check=True)
    symbols = output / "symbols"
    symbols.mkdir(exist_ok=True)
    dsym = symbols / "Structura.app.dSYM"
    subprocess.run(["ditto", str(products / dsym.name), str(dsym)], check=True)
    with (symbols / "build-uuid.txt").open("w") as log:
        for path in [app / "Contents/MacOS/Structura", dsym]:
            subprocess.run(["dwarfdump", "--uuid", str(path)], stdout=log, check=True)
    subprocess.run(["ditto", "-c", "-k", "--sequesterRsrc", "--keepParent", str(symbols),
                    str(output / "Structura-symbols.zip")], check=True)


if __name__ == "__main__":
    package()
