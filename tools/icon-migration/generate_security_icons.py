#!/usr/bin/env python3
"""把安全分类卡的多色 SVG 按底色档位与深浅主题生成媒体资源。

源图标用三档灰：`#222`（主体）、`#bbb`（次要，输出为 40% 透明）、`#fff`（镂空）。
生成时分别替换为卡内文字色、同色 40%、卡片底色，产物写入
`products/default/src/main/resources/{base,dark}/media/`。
"""

import json
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
TOOL_DIR = Path(__file__).resolve().parent
SOURCE_DIR = TOOL_DIR / "security-icons"
CONFIG_PATH = TOOL_DIR / "security_icons.json"
RES_DIR = ROOT / "products/default/src/main/resources"

# 源图标的三档灰，按 fill 值归属；#000/#d8d8d8 是早期版本的同类色。
PRIMARY_FILLS = {"#222", "#000"}
SECONDARY_FILLS = {"#bbb", "#d8d8d8"}
CUTOUT_FILLS = {"#fff"}

FILL_PATTERN = re.compile(r'fill="([^"]+)"')


def load_tokens(theme: str) -> dict[str, str]:
    color_path = RES_DIR / theme / "element/color.json"
    data = json.loads(color_path.read_text(encoding="utf-8"))
    return {entry["name"]: entry["value"] for entry in data["color"]}


def paint(source: str, content: str, background: str) -> str:
    def replace(match: re.Match) -> str:
        value = match.group(1)
        lowered = value.lower()
        if lowered in PRIMARY_FILLS:
            return f'fill="{content}"'
        if lowered in SECONDARY_FILLS:
            return f'fill="{content}" fill-opacity="0.4"'
        if lowered in CUTOUT_FILLS:
            return f'fill="{background}"'
        return match.group(0)

    return FILL_PATTERN.sub(replace, source)


def main() -> None:
    config = json.loads(CONFIG_PATH.read_text(encoding="utf-8"))
    tones = config["tones"]
    written: list[str] = []

    for theme in ("base", "dark"):
        tokens = load_tokens(theme)
        out_dir = RES_DIR / theme / "media"
        out_dir.mkdir(parents=True, exist_ok=True)
        for icon in config["icons"]:
            source = (SOURCE_DIR / icon["file"]).read_text(encoding="utf-8")
            # 每个分类两档：它自己的语义底色 + 0 项/未检测用的中性底色。
            for tone in (icon["tone"], "neutral"):
                palette = tones[tone]
                svg = paint(source, tokens[palette["content"]], tokens[palette["background"]])
                name = f"security_{icon['key']}_{tone}.svg"
                (out_dir / name).write_text(svg, encoding="utf-8")
                written.append(f"{theme}/media/{name}")

    print(f"生成 {len(written)} 个文件")


if __name__ == "__main__":
    main()
