"""Inline the wing (from BrandMark.swift) and the picture of today's settings into one file."""
import base64, pathlib, re
here = pathlib.Path(__file__).parent
swift = (here.parents[1] / "Sources/PWEAIBar/Brand/BrandMark.swift").read_text()
block = swift.split("feathers: [String] = [", 1)[1].split("]", 1)[0]
d = ""
for feather in re.findall(r'"([^"]+)"', block):
    pts = [p.split(",") for p in feather.split()]
    d += "M" + "L".join(f"{float(x) * 1.618:.3f} {float(y):.3f}" for x, y in pts) + "Z"
img = "data:image/png;base64," + base64.b64encode((here / "settings-today.png").read_bytes()).decode()
html = (here / "src.html").read_text().replace('d="WING"', f'd="{d}"').replace("OLD_IMG", img)
(here / "prototype.html").write_text(html)
print(len(html))
