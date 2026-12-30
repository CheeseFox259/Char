#!/usr/bin/env python3
"""Reproducible layered Phoebe & 菲比啾比 v3.0.0 showcase. Run with Pillow + NumPy.

The master is the sole character art source; motion is authored in normalized canvas space,
while Ring of Mirrors bubbles, Shamir Spectro particles, and crystal prism chimes complete
every customizable schemaVersion 3 module without intruding on daily coding.
"""
from pathlib import Path
import hashlib
import json
import math
import shutil
import zipfile
import numpy as np
from PIL import Image, ImageDraw

from art import inpaint, resize_premultiplied, stroke_lid
from build import matrix, build_icon
from motifs import (
    apply_chupi_warmth,
    build_acolyte_cli_badge,
    build_particle_chupi_mote,
    build_particle_prism_shard,
    build_particle_spectro_star,
    build_preview_card,
    build_ring_of_mirrors_shell,
    paint_chupi_blush_head,
    paint_starry_pupils,
    write_crystal_chime_wav,
)

ROOT = Path(__file__).resolve().parents[1]
SIZE, SS, FPS = 192, 3, 30
P = ROOT / "packages/feibi.charpet"
ZIP_P = ROOT / "packages/feibi.charpet.zip"
RECT = dict(x=0, y=0, width=1, height=1)
REST = dict(sx=1.0, sy=1.0, rot=0.0, skew=0.0, dx=0.0, dy=0.0, alpha=1.0)
DIRECTIONS = {
    "center": (0, 0),
    "n": (0, -1),
    "ne": (1, -1),
    "e": (1, 0),
    "se": (1, 1),
    "s": (0, 1),
    "sw": (-1, 1),
    "w": (-1, 0),
    "nw": (-1, -1),
}


def save(image, directory, label):
    key = hashlib.sha256(image.tobytes()).hexdigest()[:16]
    name = f"{directory}/{label}-{key}.png" if directory else f"{label}.png"
    path = P / name
    path.parent.mkdir(parents=True, exist_ok=True)
    if not path.exists():
        image.save(path, optimize=True)
    return name


def affine(image, m, size=None):
    inverse = np.linalg.inv(m)
    return image.transform(
        size or image.size,
        Image.Transform.AFFINE,
        tuple(inverse[:2].flatten()),
        Image.Resampling.BICUBIC,
    )


def theme_tint(image, mode):
    if mode == "day":
        return image.copy()
    if mode == "chupi":
        return apply_chupi_warmth(image)
    # Night ("星海晚祷 · 告解"): cool moonlit sapphire sheen on eyes/ink/hat while preserving warm skin & hair continuity
    a = np.array(image).astype(float)
    rgb = a[:, :, :3]
    warm = ((rgb[:, :, 0] - rgb[:, :, 2]) > 10.0) & (rgb[:, :, 0] > 155.0)
    tinted = rgb * np.array([0.84, 0.88, 1.0]) + np.array([8, 11, 26])
    rgb[:] = np.where(warm[:, :, None], rgb, tinted)
    return Image.fromarray(np.clip(a, 0, 255).astype("uint8"), "RGBA")


def layers():
    from PIL import ImageFilter

    master = Image.open(ROOT / "art/master.png").convert("RGBA")
    box = master.getbbox()
    cut = master.crop(box)
    h = SIZE * SS * 0.88
    w = h * cut.width / cut.height
    placed = resize_premultiplied(cut, (round(w), round(h)))
    source = Image.new("RGBA", (SIZE * SS, SIZE * SS))
    x = round((SIZE * SS - w) / 2)
    y = round(SIZE * SS * 0.07)
    source.alpha_composite(placed, (x, y))

    scale = h / cut.height

    def point(px, py):
        return (x + (px - box[0]) * scale, y + (py - box[1]) * scale)

    eye_boxes = []
    for cx, cy, rx, ry in [(480, 657, 74, 84), (744, 657, 76, 86)]:
        l, t = point(cx - rx, cy - ry)
        r, b = point(cx + rx, cy + ry)
        eye_boxes.append((l, t, r, b))

    # 1. Cleanly skin-inpaint eyes + tiny mouth to build `cleaned` (retains 100% original hair, bangs,
    #    eyebrows, hat, face contour, and clothes — zero hair or bangs pixels are ever erased!)
    rgba = np.array(source)
    ml, mt = point(575, 719)
    mr, mb = point(634, 754)
    eye_mask = Image.new("L", source.size)
    ed = ImageDraw.Draw(eye_mask)
    for l, t, r, b in eye_boxes:
        ed.ellipse((l - 2, t - 2, r + 2, b + 2), fill=255)
    skin_no_eyes = inpaint(rgba[:, :, :3].astype(float), np.array(eye_mask) > 0, coarse=4, coarse_iters=600, fine_iters=100)
    cleaned = Image.fromarray(np.dstack([skin_no_eyes, rgba[:, :, 3]]).clip(0, 255).astype("uint8"), "RGBA")

    body_holes = eye_mask.copy()
    ImageDraw.Draw(body_holes).ellipse((ml, mt, mr, mb), fill=255)
    blank_face_rgb = inpaint(rgba[:, :, :3].astype(float), np.array(body_holes) > 0, coarse=4, coarse_iters=600, fine_iters=100)
    body = Image.fromarray(np.dstack([blank_face_rgb, rgba[:, :, 3]]).clip(0, 255).astype("uint8"), "RGBA")

    def make_open_face(dx_px=0.0, dy_px=0.0):
        canvas_face = cleaned.copy()
        for l, t, r, b in eye_boxes:
            ImageDraw.Draw(canvas_face).ellipse(
                (l - 1 + dx_px, t - 1 + dy_px, r + 1 + dx_px, b + 1 + dy_px),
                fill=(255, 250, 247, 255),
                outline=(37, 15, 21, 255),
                width=4,
            )
        return canvas_face

    opened = make_open_face(0.0, 0.0)
    pupils = Image.new("RGBA", source.size)
    for l, t, r, b in eye_boxes:
        iris_mask = Image.new("L", source.size)
        ImageDraw.Draw(iris_mask).ellipse((l + 3, t + 3, r - 3, b - 3), fill=255)
        pupils.alpha_composite(Image.composite(source, Image.new("RGBA", source.size), iris_mask))

    starry_pupils = paint_starry_pupils(pupils, eye_boxes)

    expressions = {"open": opened}
    # Worried mouth replaces the smile cleanly
    mouthmask = Image.new("L", source.size)
    ImageDraw.Draw(mouthmask).ellipse((ml, mt, mr, mb), fill=255)
    face = np.array(opened)
    filled = inpaint(face[:, :, :3].astype(float), np.array(mouthmask) > 0, coarse=3, coarse_iters=400, fine_iters=80)
    concern = Image.fromarray(np.dstack([filled, face[:, :, 3]]).clip(0, 255).astype("uint8"), "RGBA")
    points = [
        (ml + (mr - ml) * (0.2 + 0.6 * i / 24), mt + (mb - mt) * (0.65 - 0.22 * math.sin(math.pi * i / 24)))
        for i in range(25)
    ]
    ImageDraw.Draw(concern).line(points, fill=(170, 94, 122, 255), width=3, joint="curve")
    expressions["concern"] = concern

    for name, bow in [("blink", -0.25), ("happy", 0.28)]:
        image = cleaned.copy()
        draw = ImageDraw.Draw(image)
        for eye in eye_boxes:
            stroke_lid(draw, eye, (43, 18, 25, 255), max(3, round((eye[3] - eye[1]) * 0.09)), bow)
        expressions[name] = image

    # Signature "菲比啾比" rosy-blush smiling face
    expressions["chupi"] = paint_chupi_blush_head(cleaned, eye_boxes, stroke_lid)

    # Softly feathered inner-face mask strictly below bangs/eyebrows (y>=562) and above chin ink (y<=766),
    # completely inside uniform face skin — never crosses bangs, hair locks, hat, or jaw outline!
    facemask = Image.new("L", source.size, 0)
    fd = ImageDraw.Draw(facemask)
    fl, ft = point(386, 562)
    fr, fb = point(838, 764)
    fd.rounded_rectangle((fl, ft, fr, fb), radius=(fb - ft) * 0.34, fill=255)
    facemask = facemask.filter(ImageFilter.GaussianBlur(4.5))
    char_alpha = rgba[:, :, 3].astype(np.float32) / 255.0
    fm_arr = np.asarray(facemask, dtype=np.float32) * char_alpha
    facemask = Image.fromarray(np.clip(fm_arr, 0, 255).astype(np.uint8), "L")

    empty = Image.new("RGBA", source.size, (0, 0, 0, 0))
    heads = {k: Image.composite(v, empty, facemask) for k, v in expressions.items()}
    directional_open = {
        direction: Image.composite(make_open_face(gx * 1.8, gy * 1.3), empty, facemask)
        for direction, (gx, gy) in DIRECTIONS.items()
    }
    return source, body, facemask, heads, directional_open, pupils, starry_pupils, eye_boxes


def keyed(t, keys):
    for (a, va), (b, vb) in zip(keys, keys[1:]):
        if t <= b:
            x = max(0, min(1, (t - a) / (b - a)))
            e = x * x * (3 - 2 * x)
            return va + (vb - va) * e
    return keys[-1][1]


def pose(t, clip):
    p = REST.copy()
    state = None
    s = round(math.sin(2 * math.pi * t), 5)
    if clip in ("idle", "focus", "curious", "concern", "drag", "sparkle", "pray"):
        p.update(sx=1 - 0.012 * s, sy=1 + 0.017 * s, dy=-0.45 * s, rot=0.55 * s)
        if clip == "curious":
            tilt = round(math.sin(math.pi * t), 5)
            p.update(sx=1 - 0.010 * tilt, sy=1 + 0.015 * tilt, dy=-1.1 * tilt, rot=2.8 * tilt)
            if 0.14 < t < 0.86:
                state = "starry"
        elif clip == "sparkle":
            if 0.08 < t < 0.92:
                state = "starry"
        elif clip == "pray":
            if 0.12 < t < 0.88:
                state = "blink"
        elif clip == "concern":
            state = "concern"
        if state is None and 0.73 < t < 0.81:
            state = "blink"
    elif clip == "press":
        a = keyed(t, [(0, 0), (0.12, -0.14), (0.32, 1), (0.57, -0.3), (0.78, 0.1), (1, 0)])
        p.update(sx=1 + 0.085 * a, sy=1 - 0.095 * a, dy=1.6 * a, rot=-1.2 * a)
        state = "blink" if 0.12 < t < 0.55 else None
    elif clip in ("return", "celebrate"):
        a = math.sin(math.pi * t) ** 2
        p.update(sx=1 - 0.025 * a, sy=1 + 0.035 * a, dy=-4 * a, rot=1.9 * math.sin(2 * math.pi * t) * a)
        state = "happy" if 0.15 < t < 0.8 else None
    elif clip == "chupi":
        # Q-dango "菲比啾比 · 团子摇摇": bouncy twin-beat jelly squish on body + playful head sway
        env = math.sin(math.pi * t)
        bounce = round(abs(math.sin(2 * math.pi * t)) * env, 5)
        env_r = round(env, 5)
        p.update(
            sx=1 + 0.055 * bounce - 0.022 * (1 - bounce) * env_r,
            sy=1 - 0.052 * bounce + 0.030 * (1 - bounce) * env_r,
            dy=-2.8 * bounce,
        )
        state = "chupi" if 0.08 < t < 0.92 else None
    elif clip in ("depart", "arrive"):
        f = t if clip == "depart" else 1 - t
        e = f * f * (3 - 2 * f)
        p.update(sx=1 - 0.055 * e, sy=1 - 0.025 * e, dy=2 * e, alpha=1 - e)
        if clip == "arrive":
            rebound = keyed(t, [(0, 0), (0.65, 0), (0.8, 0.018), (0.92, -0.006), (1, 0)])
            p["sx"] += rebound
            p["sy"] -= rebound
    return p, state


def metadata(p, state):
    m = matrix(p, 1, (SIZE * 0.5, SIZE * 0.73))
    m[0, 2] /= SIZE
    m[1, 2] /= SIZE
    f = {
        "transform": [round(float(v), 6) for v in (m[0, 0], m[1, 0], m[0, 1], m[1, 1], m[0, 2], m[1, 2])],
        "opacity": round(p["alpha"], 6),
    }
    if state:
        f["state"] = state
    return f


def build_eye_layers(pupil_source, eyes, mode_key, mode_tint, prefix="iris"):
    out = []
    for index, (l, t, r, b) in enumerate(eyes):
        pupil = Image.new("RGBA", pupil_source.size)
        box = tuple(round(v) for v in (l, t, r, b))
        pupil.paste(pupil_source.crop(box), box[:2])
        iris = save(resize_premultiplied(theme_tint(pupil, mode_tint), (SIZE, SIZE)), "layers", f"{mode_key}-{prefix}-{index}")
        clip = {
            "x": l / (SIZE * SS),
            "y": t / (SIZE * SS),
            "width": (r - l) / (SIZE * SS),
            "height": (b - t) / (SIZE * SS),
            "shape": "ellipse",
        }
        out.append({"image": iris, "rect": RECT, "clipRegion": clip, "travelX": 0.022, "travelY": 0.020})
    return out


def apply_fade_alpha(image, facemask_small, a):
    """Preserve 100% solid uncut body at a=1, while matching exact Porter-Duff fade at 0 <= a < 1."""
    if a >= 0.999999:
        return image
    if a <= 0.000001:
        out = image.copy()
        out.putalpha(Image.new("L", image.size, 0))
        return out
    sil = np.asarray(image.getchannel("A"), dtype=np.float32) / 255.0
    ah = np.asarray(facemask_small, dtype=np.float32) / 255.0
    denom = np.maximum(1.0 - a * ah, 1e-5)
    ab = sil * (a * (1.0 - ah) / denom)
    out = image.copy()
    out.putalpha(Image.fromarray(np.clip(np.round(ab * 255.0), 0, 255).astype(np.uint8), "L"))
    return out


def main():
    if P.exists():
        shutil.rmtree(P)
    P.mkdir(parents=True)
    source, body, facemask, heads, directional_open, pupils, starry_pupils, eyes = layers()

    # Package preview card (256x256) for Settings gallery
    preview_rel = save(build_preview_card(source, 256), "", "preview")

    tracks = {}
    icons = {}
    for key in ("day", "night"):
        hposes = {}
        for direction in DIRECTIONS:
            # Eye-socket follow is painted directly inside the stationary inner-face plane (zero bangs/hair shift!)
            hposes[direction] = save(
                resize_premultiplied(theme_tint(directional_open[direction], key), (SIZE, SIZE)),
                "layers",
                f"{key}-{direction}",
            )
        eye_layers = build_eye_layers(pupils, eyes, key, key, "iris")
        star_eye_layers = build_eye_layers(starry_pupils, eyes, key, key, "star-iris")
        track = {"head": {"rect": RECT, "poses": hposes}, "eyes": eye_layers, "states": {}}
        for expression in ("blink", "happy", "concern", "chupi"):
            path = save(
                resize_premultiplied(theme_tint(heads[expression], key), (SIZE, SIZE)),
                "layers",
                f"{key}-{expression}",
            )
            track["states"][expression] = {
                "head": {"rect": RECT, "poses": {"center": path}},
                "eyes": eye_layers if expression == "concern" else [],
            }
        # Shamir starry-eyed state keeps directional open heads while upgrading irises to 4-point Spectro stars!
        track["states"]["starry"] = {
            "head": {"rect": RECT, "poses": hposes},
            "eyes": star_eye_layers,
        }
        tracks[key] = track
        icons[key] = save(build_icon(theme_tint(source, key), SIZE * SS, 1024, palette=key), "icons", key)

    # "菲比啾比" (chupi) theme: reuses daytime body & open gaze layers for lean memory budget,
    # while adding warm pastel 512px Chupi icon and rosy Chupi blush default resting expression accents.
    chupi_open_center = save(
        resize_premultiplied(theme_tint(heads["open"], "chupi"), (SIZE, SIZE)),
        "layers",
        "chupi-center",
    )
    chupi_hposes = dict(tracks["day"]["head"]["poses"])
    chupi_hposes["center"] = chupi_open_center
    tracks["chupi"] = {
        "head": {"rect": RECT, "poses": chupi_hposes},
        "eyes": tracks["day"]["states"]["starry"]["eyes"],  # Sparkling starry eyes by default in Chupi mode!
        "states": dict(tracks["day"]["states"]),
    }
    icons["chupi"] = save(build_icon(theme_tint(source, "chupi"), SIZE * SS, 512, palette="chupi"), "icons", "chupi")

    clips = {}
    counts = {
        "idle": 44,
        "press": 12,
        "return": 19,
        "depart": 14,
        "arrive": 16,
        "curious": 17,
        "focus": 44,
        "concern": 44,
        "celebrate": 19,
        "drag": 44,
        "pray": 44,
        "sparkle": 44,
        "chupi": 19,
    }
    for name, n in counts.items():
        frames = []
        tf = []
        motion = name if name in ("idle", "press", "return", "depart", "arrive", "celebrate", "curious", "chupi") else "idle"
        reuse_idle_body = motion == "idle" and name != "idle"
        for i in range(n):
            t = i / n if motion == "idle" else i / (n - 1)
            # 1:1 unified body & head transform (`headpose == p`) guarantees zero layer shear anywhere!
            p, state = pose(t, name)
            if name == "celebrate":
                p_body, _ = pose(t, "return")
                p = dict(p_body)
            if reuse_idle_body:
                frames.append(clips["idle"]["frames"][i])
            else:
                t_mat = matrix(p, SS, (SIZE * 0.5, SIZE * 0.73))
                warped_body = resize_premultiplied(affine(body, t_mat), (SIZE, SIZE))
                if p["alpha"] < 0.999999:
                    warped_fm = affine(facemask, t_mat).resize((SIZE, SIZE), Image.Resampling.LANCZOS)
                    warped_body = apply_fade_alpha(warped_body, warped_fm, p["alpha"])
                frames.append(save(warped_body, "frames", "body"))
            tf.append(metadata(p, state))
        clips[name] = {"frames": frames, "fps": FPS, "trackingFrames": tf}

    variants = {}
    for edge, rot, _lean, anchor, mirror in [
        ("left", -90, -2.5, {"x": 0.5, "y": 0.64}, False),
        ("right", 90, 2.5, {"x": 0.5, "y": 0.64}, True),
        ("top", 180, -1.2, {"x": 0.5, "y": 0.64}, False),
        ("bottom", 0, 1.2, {"x": 0.5, "y": 0.64}, False),
    ]:
        edgeclips = {}
        for name, n in [("edgePeek", 7), ("edgeHide", 6)]:
            frames = []
            tf = []
            for i in range(n):
                t = i / (n - 1)
                p, _ = pose(t, "idle")
                f = 1 - t if name == "edgePeek" else t
                e = f * f * (3 - 2 * f)
                p.update(dy=SIZE * 0.70 * e, alpha=1 - e)
                headpose = dict(p)
                t_mat = matrix(p, SS, (SIZE * 0.5, SIZE * 0.73))
                warped_body = resize_premultiplied(affine(body, t_mat), (SIZE, SIZE))
                warped_fm = affine(facemask, t_mat).resize((SIZE, SIZE), Image.Resampling.LANCZOS)
                warped_body = apply_fade_alpha(warped_body, warped_fm, p["alpha"])
                frames.append(save(warped_body, "frames", "body"))
                tf.append(metadata(headpose, None))
            edgeclips[name] = {"frames": frames, "fps": FPS, "trackingFrames": tf}
        variants[edge] = {"rotation": rot, "mirrorX": mirror, "anchor": anchor, "clips": edgeclips}

    clips["edgePeek"] = variants["bottom"]["clips"]["edgePeek"]
    clips["edgeHide"] = variants["bottom"]["clips"]["edgeHide"]

    # Authored Ring of Mirrors bubble skins, distinct +N overflow portal shells, and Acolyte CLI badges
    aging_spec = {"enabled": True, "maxScale": 1.38, "duration": 240, "curve": "easeOut"}
    bubble = {}
    theme_bubble_specs = [
        (
            "day",
            (78, 162, 242),
            (244, 198, 92),
            False,
            False,
            {
                "pending": "#8A99C9",
                "running": "#499EE6",
                "interaction": "#E6B44C",
                "issue": "#DE6B79",
                "ended": "#5DBE9B",
            },
        ),
        (
            "night",
            (158, 142, 232),
            (204, 214, 255),
            True,
            False,
            {
                "pending": "#8892C4",
                "running": "#6E98E8",
                "interaction": "#D9B468",
                "issue": "#DC7888",
                "ended": "#6CB8A6",
            },
        ),
        (
            "chupi",
            (66, 168, 255),
            (252, 196, 84),
            False,
            True,
            {
                "pending": "#97A3D6",
                "running": "#4EA6F5",
                "interaction": "#F2B64D",
                "issue": "#EA738A",
                "ended": "#63C7A2",
            },
        ),
    ]
    for key, accent, gold, is_night, is_chupi, status_colors in theme_bubble_specs:
        shell_path = save(
            build_ring_of_mirrors_shell(accent, gold, night=is_night, chupi=is_chupi, overflow=False),
            "bubbles",
            f"{key}-shell",
        )
        overflow_path = save(
            build_ring_of_mirrors_shell(accent, gold, night=is_night, chupi=is_chupi, overflow=True),
            "bubbles",
            f"{key}-overflow",
        )
        badge_path = save(
            build_acolyte_cli_badge(accent, gold, night=is_night, chupi=is_chupi),
            "bubbles",
            f"{key}-terminal",
        )
        bubble[key] = {
            "shell": shell_path,
            "overflowShell": overflow_path,
            "cliBadge": badge_path,
            "statusColors": status_colors,
            "fontName": "HelveticaNeue-Medium",
            "fontSize": 10,
            "aging": aging_spec,
        }

    # Custom RGBA particle textures (64x64)
    p_star = save(build_particle_spectro_star((255, 226, 134)), "particles", "spectro-star")
    p_prism = save(build_particle_prism_shard((118, 202, 255), (255, 232, 152)), "particles", "prism-shard")
    p_chupi = save(build_particle_chupi_mote((70, 172, 255), (255, 220, 122)), "particles", "chupi-mote")

    # Non-intrusive daily-driver 8-trigger particle choreography
    fx_day = {
        "hoverColor": "#D6B265",
        "hoverGlow": 0.11,
        "hoverAmplitude": 0.105,
        "hoverDuration": 1.7,
        "shatterDivisions": 3,
        "shatterDuration": 0.44,
        "shatterTravel": 18,
        "orbitDuration": 0.28,
        "orbitCurve": "spring",
        "hostIdleMotion": True,
        "edgeBoundary": {
            "color": "#FFF6DC",
            "width": 1.35,
            "thickness": 1.4,
            "opacity": 0.60,
            "glowOpacity": 0.14,
            "glowRadius": 4.5,
        },
        "particles": {
            "petClick": {
                "image": p_star,
                "mode": "burst",
                "count": 9,
                "lifetime": 0.78,
                "speed": 42,
                "accelerationY": -18,
                "scale": 0.34,
                "scaleRange": 0.12,
                "spin": 45,
                "color": "#FFE8A3",
            },
            "petHover": {
                "image": p_star,
                "mode": "continuous",
                "birthRate": 1.8,
                "lifetime": 0.68,
                "speed": 14,
                "accelerationY": -10,
                "scale": 0.20,
                "scaleRange": 0.06,
                "color": "#FFF0BE",
            },
            "bubbleHover": {
                "image": p_prism,
                "mode": "continuous",
                "birthRate": 2.0,
                "lifetime": 0.55,
                "speed": 12,
                "scale": 0.19,
                "spin": 35,
                "color": "#E6F4FF",
            },
            "bubbleShatter": {
                "image": p_prism,
                "mode": "burst",
                "count": 11,
                "lifetime": 0.54,
                "speed": 62,
                "scale": 0.30,
                "scaleRange": 0.10,
                "spin": 140,
                "color": "#FFF4CC",
            },
            "attentionNotified": {
                "image": p_star,
                "mode": "burst",
                "count": 8,
                "lifetime": 0.72,
                "speed": 36,
                "accelerationY": -12,
                "scale": 0.30,
                "color": "#FFE494",
            },
            "attentionEscalated": {
                "image": p_star,
                "mode": "burst",
                "count": 11,
                "lifetime": 0.85,
                "speed": 48,
                "accelerationY": -16,
                "scale": 0.34,
                "color": "#FFD46B",
            },
            "returnHome": {
                "image": p_chupi,
                "mode": "burst",
                "count": 12,
                "lifetime": 0.84,
                "speed": 52,
                "accelerationY": -22,
                "scale": 0.32,
                "spin": 60,
                "color": "#E8F6FF",
            },
            "edgeAmbient": {
                "image": p_star,
                "mode": "continuous",
                "birthRate": 1.1,
                "lifetime": 1.45,
                "speed": 8,
                "accelerationY": -5,
                "scale": 0.17,
                "scaleRange": 0.05,
                "color": "#FFF3C8",
            },
        },
    }

    fx_night = {
        "hoverColor": "#A59BE6",
        "edgeBoundary": {
            "color": "#C9D4FF",
            "width": 1.35,
            "thickness": 1.4,
            "opacity": 0.58,
            "glowOpacity": 0.15,
            "glowRadius": 4.8,
        },
        "particles": {
            **fx_day["particles"],
            "petClick": {**fx_day["particles"]["petClick"], "color": "#D6C8FF"},
            "petHover": {**fx_day["particles"]["petHover"], "color": "#CCD6FF"},
            "attentionNotified": {**fx_day["particles"]["attentionNotified"], "color": "#C3B6FF"},
            "attentionEscalated": {**fx_day["particles"]["attentionEscalated"], "color": "#B8A6FF"},
            "edgeAmbient": {**fx_day["particles"]["edgeAmbient"], "color": "#C8D4FF"},
        },
    }

    fx_chupi = {
        "hoverColor": "#F2B658",
        "hoverAmplitude": 0.13,
        "hoverDuration": 1.45,
        "edgeBoundary": {
            "color": "#FFEAB8",
            "width": 1.40,
            "thickness": 1.5,
            "opacity": 0.62,
            "glowOpacity": 0.16,
            "glowRadius": 5.0,
        },
        "particles": {
            **fx_day["particles"],
            "petClick": {
                **fx_day["particles"]["petClick"],
                "image": p_chupi,
                "count": 12,
                "scale": 0.36,
                "color": "#FFF2CC",
            },
            "returnHome": {
                **fx_day["particles"]["returnHome"],
                "image": p_chupi,
                "count": 14,
                "color": "#FFE8B8",
            },
        },
    }

    # Audio: copy untouched CC BY-NC-SA 4.0 Phoebe Chubby MP3s + synthesize 2 original crystal prism WAV chimes
    (P / "audio").mkdir()
    all_mp3s = sorted((ROOT / "audio").glob("*.mp3"))
    for audio in all_mp3s:
        shutil.copyfile(audio, P / "audio" / audio.name)

    # 1) prism_open.wav: whisper-gentle Spectro glass harmonic chime for opening Magic Bubble / Command Ring
    write_crystal_chime_wav(
        P / "audio/prism_open.wav",
        notes_hz=[(880.0, 0.0, 0.65), (1318.5, 0.025, 0.45), (1760.0, 0.050, 0.25)],
        duration_s=0.18,
    )
    # 2) mirror_return.wav: rising twin-note Ring of Mirrors teleport shimmer for Ctrl+B returnHome
    write_crystal_chime_wav(
        P / "audio/mirror_return.wav",
        notes_hz=[(659.25, 0.0, 0.55), (987.77, 0.045, 0.65), (1318.51, 0.090, 0.42)],
        duration_s=0.25,
    )

    shutil.copyfile(ROOT / "generator/behavior.js", P / "behavior.js")
    # Bundle root license & asset notice files inside the package so .charpet.zip is self-contained
    shutil.copyfile(ROOT / "ASSET-NOTICES.md", P / "ASSET-NOTICES.md")
    shutil.copyfile(ROOT / "audio/LICENSE-CC-BY-NC-SA-4.0.txt", P / "LICENSE-CC-BY-NC-SA-4.0.txt")

    sounds_dict = {
        "needsAttention": {
            "files": ["audio/phoebe_0.mp3", "audio/phoebe_1.mp3", "audio/phoebe_2.mp3"],
            "volume": 0.52,
            "cooldown": 0,
        },
        "problem": {
            "files": ["audio/phoeba_chubby_1.mp3", "audio/phoeba_chubby_2.mp3"],
            "volume": 0.52,
            "cooldown": 0,
        },
        "turnEnded": {
            "files": ["audio/phoebe_chubby_4.mp3", "audio/chubby_0.mp3", "audio/chubby_1.mp3"],
            "volume": 0.50,
            "cooldown": 0,
        },
        "petInteraction": {
            "files": ["audio/" + f.name for f in all_mp3s],
            "volume": 0.52,
            "cooldown": 0,
        },
        "chupiCheer": {
            "files": ["audio/chubby_0.mp3", "audio/chubby_1.mp3", "audio/chubby_2.mp3"],
            "volume": 0.45,
            "cooldown": 0.6,
        },
        "prismOpen": {
            "file": "audio/prism_open.wav",
            "volume": 0.22,
            "cooldown": 0.35,
        },
        "mirrorReturn": {
            "file": "audio/mirror_return.wav",
            "volume": 0.25,
            "cooldown": 0.40,
        },
    }

    manifest = {
        "schemaVersion": 3,
        "id": "feibi.pet",
        "name": "菲比 · Phoebe",
        "version": "3.0.0",
        "author": "Char Showcase (Art & Voice credits in ASSET-NOTICES.md)",
        "description": "隐海修会教士菲比与「菲比啾比」双风格模块化桌宠：含圣祈凝辉/星海晚祷/菲比啾比三套主题、夏弥尔星眸分层眼神跟随、镜之环气泡皮肤、8触发器衍射粒子、水晶棱晶微音与18条啾比语音池。",
        "license": "MIT (generator/chimes) · CC BY-NC-SA 4.0 (Phoebe Chubby voice)",
        "preview": preview_rel,
        "modules": {
            "pet": {
                "canvasSize": {"width": SIZE, "height": SIZE},
                "anchor": {"x": 0.5, "y": 0.5},
                "clips": clips,
                "loopingClips": ["focus", "drag"],
                "variants": variants,
                "tracking": tracks["day"],
                "hitRegions": [
                    {"x": 0.16, "y": 0.07, "width": 0.68, "height": 0.62, "shape": "ellipse"},
                    {"x": 0.22, "y": 0.68, "width": 0.57, "height": 0.27, "shape": "ellipse"},
                ],
            },
            "bubbles": bubble["day"],
            "effects": fx_day,
            "sounds": {
                "sounds": sounds_dict,
                "soundBindings": {
                    "interaction": "needsAttention",
                    "issue": "problem",
                    "ended": "turnEnded",
                    "petClick": "petInteraction",
                    "panelOpen": "prismOpen",
                    "returnHome": "mirrorReturn",
                },
            },
            "behavior": {
                "behavior": {
                    "click": "default",
                    "bubbleClick": "visit",
                    "returnPolicy": "user",
                    "followFocus": True,
                    "bubbleDistance": 16,
                    "bubbleCapacity": 6,
                    "bubbleArcDegrees": 130,
                    "collision": "free",
                    "edgeInset": 0.09,
                },
                "bindings": {
                    "dragStart": [{"type": "playClip", "value": "drag"}],
                    "dragEnd": [{"type": "playClip", "value": "press"}],
                    "return": [{"type": "playClip", "value": "return"}],
                },
                "script": "behavior.js",
            },
            "icon": {"appIcon": icons["day"]},
        },
        "themes": {
            "day": {
                "name": "圣祈凝辉 · 日光",
                "bubbles": bubble["day"],
                "effects": fx_day,
                "icon": {"appIcon": icons["day"]},
            },
            "night": {
                "name": "星海晚祷 · 月夜",
                "pet": {"tracking": tracks["night"]},
                "bubbles": bubble["night"],
                "effects": fx_night,
                "icon": {"appIcon": icons["night"]},
            },
            "chupi": {
                "name": "菲比啾比 · 团子",
                "pet": {"tracking": tracks["chupi"]},
                "bubbles": bubble["chupi"],
                "effects": fx_chupi,
                "sounds": {
                    "soundBindings": {
                        "interaction": "needsAttention",
                        "issue": "problem",
                        "ended": "turnEnded",
                        "petClick": "petInteraction",
                        "panelOpen": "prismOpen",
                        "returnHome": "chupiCheer",
                    }
                },
                "icon": {"appIcon": icons["chupi"]},
            },
        },
        "defaultTheme": "day",
    }

    (P / "manifest.json").write_text(json.dumps(manifest, ensure_ascii=False, separators=(",", ":")) + "\n")

    # Optional ready-to-share feibi.charpet.zip when `--zip` is passed
    zip_mib = None
    if "--zip" in __import__("sys").argv:
        if ZIP_P.exists():
            ZIP_P.unlink()
        with zipfile.ZipFile(ZIP_P, "w", compression=zipfile.ZIP_DEFLATED) as zf:
            for file_path in sorted(P.rglob("*")):
                if file_path.is_file():
                    arcname = f"feibi.charpet/{file_path.relative_to(P).as_posix()}"
                    zf.write(file_path, arcname)
        zip_mib = round(ZIP_P.stat().st_size / 1048576, 3)

    images = list(P.rglob("*.png"))
    pixels = sum(Image.open(f).width * Image.open(f).height for f in images)
    report = {
        "version": manifest["version"],
        "unique_pngs": len(images),
        "unique_pixels": pixels,
        "rgba_mib": round(pixels * 4 / 1048576, 3),
        "manifest_bytes": (P / "manifest.json").stat().st_size,
        **({"zip_mib": zip_mib} if zip_mib is not None else {}),
        "fps": FPS,
        "canvas": SIZE,
        "themes": list(manifest["themes"].keys()),
        "clips": list(clips.keys()),
        "particles": list(fx_day["particles"].keys()),
        "frame_references": sum(len(c["frames"]) for c in clips.values())
        + sum(sum(len(c["frames"]) for c in v["clips"].values()) for v in variants.values()),
    }
    assert pixels <= 16_777_216 and pixels * 4 <= 32 * 1048576, report
    (ROOT / "reports").mkdir(exist_ok=True)
    (ROOT / "reports/package-audit.json").write_text(json.dumps(report, indent=2, ensure_ascii=False) + "\n")
    print(json.dumps(report, indent=2, ensure_ascii=False))


if __name__ == "__main__":
    main()
