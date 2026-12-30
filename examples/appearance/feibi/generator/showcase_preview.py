#!/usr/bin/env python3
"""Offline schemaVersion 3 native-contract composites; never launches or installs Char."""
import json
import numpy as np
from PIL import Image, ImageDraw

from art import resize_premultiplied
from showcase import P, ROOT, affine

M = json.loads((P / "manifest.json").read_text())
OUT = ROOT / "preview"
OUT.mkdir(exist_ok=True)


def resolve(theme, edge):
    pet_mod = M["modules"]["pet"]
    p = {
        "anchor": dict(pet_mod["anchor"]),
        "tracking": pet_mod["tracking"],
        "rotation": 0,
        "mirrorX": False,
        "clips": dict(pet_mod["clips"]),
    }
    edge_var = pet_mod.get("variants", {}).get(edge, {})
    theme_pet = M.get("themes", {}).get(theme, {}).get("pet", {})
    theme_edge = theme_pet.get("variants", {}).get(edge, {})
    for v in (edge_var, theme_pet, theme_edge):
        p["clips"].update(v.get("clips", {}))
        for k in ("tracking", "rotation", "mirrorX", "anchor"):
            if k in v:
                p[k] = v[k]
    return p


def frame(theme, edge, clip, i, gaze=(0, 0)):
    p = resolve(theme, edge)
    c = p["clips"][clip]
    i = min(i, len(c["frames"]) - 1)
    out = Image.open(P / c["frames"][i]).convert("RGBA")
    f = c.get("trackingFrames", [{}] * len(c["frames"]))[i]
    tracking = p["tracking"]
    state = tracking.get("states", {}).get(f.get("state"), tracking)
    layer = Image.new("RGBA", out.size)
    head = state.get("head")
    gx, gy = gaze
    if head:
        direction = ("n" if gy < -0.25 else "s" if gy > 0.25 else "") + ("e" if gx > 0.25 else "w" if gx < -0.25 else "")
        layer.alpha_composite(Image.open(P / head["poses"].get(direction or "center", head["poses"]["center"])))
    for eye in state.get("eyes", []):
        moved = Image.new("RGBA", out.size)
        moved.alpha_composite(
            Image.open(P / eye["image"]),
            (round(gx * eye.get("travelX", 0.025) * 192), round(gy * eye.get("travelY", 0.025) * 192)),
        )
        if "clipRegion" in eye:
            r = eye["clipRegion"]
            mask = Image.new("L", out.size)
            ImageDraw.Draw(mask).ellipse(
                (r["x"] * 192, r["y"] * 192, (r["x"] + r["width"]) * 192, (r["y"] + r["height"]) * 192),
                fill=255,
            )
            moved.putalpha(Image.fromarray(np.minimum(np.array(moved.getchannel("A")), np.array(mask))))
        layer.alpha_composite(moved)
    t = f.get("transform", [1, 0, 0, 1, 0, 0])
    a, b, c_val, d, tx, ty = t
    mat = np.array([[a, c_val, tx * 192], [b, d, ty * 192], [0, 0, 1]])
    layer = affine(layer, mat)
    layer.putalpha(layer.getchannel("A").point(lambda al: round(al * f.get("opacity", 1))))
    out.alpha_composite(layer)
    return out


def placed(image, p, size, edge):
    canvas = Image.new("RGBA", (size * 3, size * 3))
    scaled = resize_premultiplied(image, (size, size))
    anchor = p["anchor"]
    x = round(size * 1.5 - anchor["x"] * size)
    y = round(size * 1.5 - anchor["y"] * size)
    canvas.alpha_composite(scaled, (x, y))
    center = size * 1.5
    if p.get("mirrorX"):
        canvas = canvas.transpose(Image.Transpose.FLIP_LEFT_RIGHT)
    canvas = canvas.rotate(p.get("rotation", 0), resample=Image.Resampling.BICUBIC, center=(center, center))
    if edge != "desktop":
        inset = size * M["modules"]["behavior"]["behavior"].get("edgeInset", 8 / size)
        mask = Image.new("L", canvas.size)
        d = ImageDraw.Draw(mask)
        boxes = {
            "left": (center - inset, 0, size * 3, size * 3),
            "right": (0, 0, center + inset, size * 3),
            "top": (0, center - inset, size * 3, size * 3),
            "bottom": (0, 0, size * 3, center + inset),
        }
        d.rectangle(boxes[edge], fill=255)
        canvas.putalpha(Image.composite(canvas.getchannel("A"), Image.new("L", canvas.size), mask))
    return canvas


def main():
    themes = list(M["themes"].keys())
    board = Image.new("RGB", (1280, 40 + len(themes) * 370), "#F5F6FA")
    d = ImageDraw.Draw(board)
    for ti, theme in enumerate(themes):
        for bg in range(2):
            y = 30 + ti * 370 + bg * 180
            d.rounded_rectangle((15, y, 1265, y + 170), 18, fill="#222532" if bg else "#FFFFFF")
            d.text((30, y + 10), f"{theme} / {'dark' if bg else 'light'}", fill="#A3ADC3")
            for ci, edge in enumerate(["desktop", "left", "right", "top", "bottom"]):
                p = resolve(theme, edge)
                pic = placed(frame(theme, edge, "idle", 0), p, 88, edge)
                board.paste(pic, (25 + ci * 245, y - 10), pic)
                d.text((110 + ci * 245, y + 146), edge, fill="#8F98AB")
    board.save(OUT / "themes-edges.png")

    # Showcase sheet: new v3 expressions (starry, chupi, pray, concern, happy), Ring of Mirrors bubbles, badges, particles, icons
    kit = Image.new("RGB", (1280, 520), "#1D2133")
    kd = ImageDraw.Draw(kit)
    kd.rounded_rectangle((20, 20, 1260, 255), 18, fill="#F7F9FD")
    kd.rounded_rectangle((20, 275, 1260, 500), 18, fill="#252A40")
    kd.text((38, 32), "Phoebe v3.0 Expressions & Chupi States (Light)", fill="#5A657D")
    kd.text((38, 287), "Ring of Mirrors Shells, +N Portals, Acolyte CLI Badges, Spectro Particles & Icons (Dark)", fill="#B2BEDB")

    pose_samples = [
        ("idle (open)", "day", "idle", 0),
        ("curious (starry)", "day", "curious", 22),
        ("chupi (blush bounce)", "chupi", "chupi", 5),
        ("pray (serene bow)", "day", "pray", 22),
        ("celebrate (happy)", "day", "celebrate", 9),
        ("concern (worried)", "night", "concern", 22),
    ]
    for idx, (label, th, cl, fi) in enumerate(pose_samples):
        pic = frame(th, "desktop", cl, fi).resize((156, 156), Image.Resampling.LANCZOS)
        x = 36 + idx * 202
        kit.paste(pic, (x, 58), pic)
        kd.text((x + 18, 224), label, fill="#4E5970")

    # Bottom row: day/night/chupi shells, overflowShells, cliBadges, 3 particles, and 3 icons
    x_cursor = 42
    for th in ("day", "night", "chupi"):
        b_mod = M["themes"][th]["bubbles"]
        for b_key, sz in [("shell", 82), ("overflowShell", 82), ("cliBadge", 46)]:
            asset = Image.open(P / b_mod[b_key]).convert("RGBA").resize((sz, sz), Image.Resampling.LANCZOS)
            kit.paste(asset, (x_cursor, 330 + (82 - sz) // 2), asset)
            x_cursor += sz + 14
        ic = Image.open(P / M["themes"][th]["icon"]["appIcon"]).convert("RGBA").resize((82, 82), Image.Resampling.LANCZOS)
        kit.paste(ic, (x_cursor, 330), ic)
        kd.text((x_cursor - 210, 430), f"[{th}] shell / +N / CLI / icon", fill="#9AA8CA")
        x_cursor += 108

    for p_idx, p_key in enumerate(["petClick", "bubbleShatter", "returnHome"]):
        p_rel = M["modules"]["effects"]["particles"][p_key]["image"]
        p_img = Image.open(P / p_rel).convert("RGBA").resize((56, 56), Image.Resampling.LANCZOS)
        py = 315 + p_idx * 56
        kit.paste(p_img, (1185, py), p_img)
    kit.save(OUT / "v3-motifs-showcase.png")

    sheet = Image.new("RGB", (1200, 620), "#F4F6FA")
    sd = ImageDraw.Draw(sheet)
    for row, theme in enumerate(themes):
        for col, size in enumerate([36, 48, 88]):
            for i, g in enumerate([(0, 0), (-1, 0), (1, 0)]):
                pic = frame(theme, "desktop", "idle", 0, g).resize((size, size), Image.Resampling.LANCZOS)
                x = col * 400 + i * 120 + 40
                y = row * 195 + 45
                sheet.paste(pic, (x, y), pic)
                sd.text((x, y + size + 8), f"{theme} {size}pt", fill="#68738B")
    sheet.save(OUT / "sizes-tracking.png")

    # Edge settle seam and transparent migration endpoints verification across all 3 themes
    for theme in themes:
        for edge in ["left", "right", "top", "bottom"]:
            peek_frames = resolve(theme, edge)["clips"]["edgePeek"]["frames"]
            peek = frame(theme, edge, "edgePeek", len(peek_frames) - 1)
            rest = frame(theme, edge, "idle", 0)
            assert np.max(np.abs(np.array(peek).astype(int) - np.array(rest).astype(int))) <= 1, (theme, edge)
        for edge in ["desktop", "left", "right", "top", "bottom"]:
            for clip, idx in [
                ("depart", len(M["modules"]["pet"]["clips"]["depart"]["frames"]) - 1),
                ("arrive", 0),
                ("edgeHide", len(resolve(theme, edge)["clips"]["edgeHide"]["frames"]) - 1),
                ("edgePeek", 0),
            ]:
                assert frame(theme, edge, clip, idx).getbbox() is None, (theme, edge, clip, idx)
    print("Preview: 3 themes (day/night/chupi), five placements, 36/48/88pt, v3 motifs showcase, seams and transparent endpoints passed")


if __name__ == "__main__":
    main()
