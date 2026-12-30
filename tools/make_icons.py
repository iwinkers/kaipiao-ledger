#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
由浅/深两张 1536 设计稿生成 Xcode Icon Composer 图标包 AppIcon.icon。

设计稿圆角外是不透明白底：从图像边缘泛洪抠除与外界连通的白色角区，内收一圈
吃掉“白↔主体”抗锯齿混合边并轻微羽化，输出满幅 1024 透明圆角图。

icon.json 采用与「少年先生的电台 / 更新雷达」一致的单组双层写法：
浅色层默认显示、dark 外观隐藏；深色层默认隐藏、dark 外观显示。
系统据此编译出 Aqua / DarkAqua 两套 IconImageStack，随系统外观自动切换，
无需运行时换图标，也不改写 bundle。
"""
import json
import shutil
import sys
from pathlib import Path

from PIL import Image, ImageDraw, ImageFilter, ImageOps

MARKER = (255, 0, 255)
CANVAS = 1024
# 在 1536 源稿上把“外部背景”向形状内膨胀的半径，吃掉白→主体的抗锯齿混合边。
EDGE_EAT = 3

ICON_JSON = {
    "groups": [
        {
            "layers": [
                {
                    "glass": False,
                    "hidden-specializations": [
                        {"value": False},
                        {"appearance": "dark", "value": True},
                    ],
                    "name": "light",
                    "image-name": "icon-light.png",
                    "position": {"scale": 1.0, "translation-in-points": [0, 0]},
                },
                {
                    "glass": False,
                    "hidden-specializations": [
                        {"value": True},
                        {"appearance": "dark", "value": False},
                    ],
                    "name": "dark",
                    "image-name": "icon-dark.png",
                    "position": {"scale": 1.0, "translation-in-points": [0, 0]},
                },
            ],
            "shadow": {"kind": "neutral", "opacity": 0.0},
            "translucency": {"enabled": False, "value": 0.0},
        }
    ],
    "supported-platforms": {"squares": ["macOS"]},
}


def cut_corners(src: Path) -> Image.Image:
    """泛洪抠除边缘连通白底，内收羽化，返回满幅 RGBA。"""
    img = Image.open(src)
    rgb = img.convert("RGB")
    w, h = rgb.size
    px = rgb.load()

    # 沿四边每隔一段找近白种子（直边中段是图标本色，会自动跳过）。
    step = 24
    seeds = []
    for x in range(0, w, step):
        seeds += [(x, 0), (x, h - 1)]
    for y in range(0, h, step):
        seeds += [(0, y), (w - 1, y)]
    for xy in seeds:
        r, g, b = px[xy]
        if min(r, g, b) >= 228:
            ImageDraw.floodfill(rgb, xy, MARKER, thresh=95)

    # 外部背景掩码；膨胀吃掉圆角边缘的白色抗锯齿混合像素。
    mask = Image.new("L", (w, h), 0)
    mpx = mask.load()
    for y in range(h):
        for x in range(w):
            if px[x, y] == MARKER:
                mpx[x, y] = 255
    if EDGE_EAT > 0:
        mask = mask.filter(ImageFilter.MaxFilter(EDGE_EAT * 2 + 1))

    alpha = ImageOps.invert(mask).filter(ImageFilter.GaussianBlur(radius=0.8))
    out = img.convert("RGBA")
    out.putalpha(alpha)
    return out.resize((CANVAS, CANVAS), Image.LANCZOS)


def dock_check(light: Image.Image, dark: Image.Image, path: Path):
    """模拟 Dock：深浅壁纸条上放 128/64/32，并放大深色角部查白边。"""
    W, H = 1100, 720
    out = Image.new("RGB", (W, H), (245, 245, 247))
    d = ImageDraw.Draw(out)

    def row(y, bg, icon, label):
        d.rectangle([0, y, W, y + 280], fill=bg)
        d.text((24, y + 14), label, fill=(130, 130, 135))
        for i, sz in enumerate((128, 64, 32)):
            t = icon.resize((sz, sz), Image.LANCZOS)
            out.paste(t, (40 + i * 170, y + 60), t)

    row(0, (214, 216, 222), light, "light / 浅壁纸")
    row(280, (40, 41, 48), dark, "dark / 深壁纸")

    corner = dark.crop((0, 0, 220, 220)).resize((300, 300), Image.NEAREST)
    cb = Image.new("RGBA", (300, 300), (30, 30, 36, 255))
    cb.alpha_composite(corner)
    out.paste(cb.convert("RGB"), (760, 300))
    d.rectangle([760, 300, 1060, 600], outline=(255, 80, 80), width=2)
    d.text((760, 612), "dark corner 3x", fill=(40, 40, 45))
    out.save(path, "PNG")


def main():
    base = Path(__file__).resolve().parents[1]
    src_dir = Path(sys.argv[1]) if len(sys.argv) > 1 else Path(
        "/Users/iwinkers/Desktop/少年先生的文件夹/少年先生/头像与壁纸/少年先生的会计助手"
    )
    light_src = src_dir / "少年先生的会计助手（浅色模式）.png"
    dark_src = src_dir / "少年先生的会计助手（深色模式）.png"

    icon_dir = base / "AppIcon.icon"
    assets = icon_dir / "Assets"
    assets.mkdir(parents=True, exist_ok=True)
    for p in assets.glob("*.png"):
        p.unlink()

    light = cut_corners(light_src)
    dark = cut_corners(dark_src)
    light.save(assets / "icon-light.png", "PNG")
    dark.save(assets / "icon-dark.png", "PNG")

    # 侧边栏品牌头使用的独立深浅图（按当前外观加载）。
    resources = base / "Resources"
    resources.mkdir(exist_ok=True)
    shutil.copyfile(assets / "icon-light.png", resources / "brand-light.png")
    shutil.copyfile(assets / "icon-dark.png", resources / "brand-dark.png")

    (icon_dir / "icon.json").write_text(
        json.dumps(ICON_JSON, ensure_ascii=False, indent=2), encoding="utf-8"
    )

    prev = base / "build"
    prev.mkdir(exist_ok=True)
    dock_check(light, dark, prev / "icon_dock_check.png")
    print("生成完成 ->", icon_dir)
    print("预览 ->", prev / "icon_dock_check.png")


if __name__ == "__main__":
    main()
