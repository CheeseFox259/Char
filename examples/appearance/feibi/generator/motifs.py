"""Sacred geometry, Ring of Mirrors bubbles, custom particles, and crystal chimes for Phoebe (菲比 / 菲比啾比)."""
import math
import struct
import wave
import numpy as np
from PIL import Image, ImageDraw, ImageFilter


def four_point_star_polygon(cx, cy, outer_r, inner_r=None, rotation_deg=0.0):
    """Return polygon points for Phoebe's signature 4-pointed Spectro star (✦)."""
    if inner_r is None:
        inner_r = outer_r * 0.28
    pts = []
    base = math.radians(rotation_deg)
    for i in range(8):
        angle = base + i * (math.pi / 4.0)
        r = outer_r if i % 2 == 0 else inner_r
        pts.append((cx + math.cos(angle) * r, cy + math.sin(angle) * r))
    return pts


def draw_spectro_star(draw, cx, cy, outer_r, fill, inner_r=None, rotation_deg=0.0, outline=None, width=1):
    pts = four_point_star_polygon(cx, cy, outer_r, inner_r=inner_r, rotation_deg=rotation_deg)
    draw.polygon(pts, fill=fill, outline=outline, width=width)


def build_ring_of_mirrors_shell(accent_rgb, gold_rgb, night=False, chupi=False, overflow=False):
    """Render a 192x192 (3x supersampled from 576x576) Ring of Mirrors bubble shell.

    Center 78% remains crystal-clear so Agent icons and Magic Bubble controls
    stay completely unobstructed on both light and dark desktop backgrounds.
    """
    S = 576
    img = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    glow = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    gd = ImageDraw.Draw(glow)
    d = ImageDraw.Draw(img)
    cx = cy = S / 2.0

    # Subtle translucent glass interior wash (very low alpha so icons pop)
    glass_fill = (24, 30, 52, 26) if night else ((255, 248, 250, 22) if chupi else (248, 252, 255, 20))
    d.ellipse((18, 18, S - 18, S - 18), fill=glass_fill)

    # Soft outer Spectro aura ring
    gd.ellipse((15, 15, S - 15, S - 15), outline=(*accent_rgb, 95), width=12)
    glow = glow.filter(ImageFilter.GaussianBlur(8))
    img.alpha_composite(glow)
    d = ImageDraw.Draw(img)

    # Primary stained-glass metallic bezel
    rim_base = (182, 194, 224, 195) if night else ((238, 196, 132, 205) if chupi else (172, 186, 212, 192))
    d.ellipse((18, 18, S - 18, S - 18), outline=rim_base, width=8)

    # Inner fine Ring of Mirrors filigree circle
    inner_margin = 34 if not overflow else 40
    d.ellipse(
        (inner_margin, inner_margin, S - inner_margin, S - inner_margin),
        outline=(*gold_rgb, 135 if not overflow else 175),
        width=4 if not overflow else 5,
    )

    # Refracted prism arcs (top-left & bottom-right sacred mirror segments)
    d.arc((24, 24, S - 24, S - 24), 196, 264, fill=(*accent_rgb, 195), width=10)
    d.arc((24, 24, S - 24, S - 24), 16, 84, fill=(*gold_rgb, 175), width=8)
    d.arc((36, 36, S - 36, S - 36), 208, 256, fill=(255, 255, 255, 165), width=5)

    if overflow:
        # Dedicated +N folded portal design: 8 compass prism ticks + crown Spectro crest
        ring_r = (S / 2.0) - 27
        for idx in range(8):
            ang = math.radians(idx * 45.0 - 90.0)
            px = cx + math.cos(ang) * ring_r
            py = cy + math.sin(ang) * ring_r
            if idx == 0:
                draw_spectro_star(d, px, py, 22, fill=(*gold_rgb, 240), inner_r=7)
                draw_spectro_star(d, px, py, 12, fill=(255, 255, 255, 240), inner_r=4)
            elif idx % 2 == 0:
                draw_spectro_star(d, px, py, 14, fill=(*accent_rgb, 215), inner_r=4.5)
            else:
                draw_spectro_star(d, px, py, 10, fill=(*gold_rgb, 190), inner_r=3.5, rotation_deg=45)
    else:
        # Main bubble: two delicate diagonal Shamir 4-point stars (top-left & bottom-right)
        ring_r = (S / 2.0) - 24
        for deg, col, rad in [(-135.0, gold_rgb, 17), (45.0, accent_rgb, 14)]:
            ang = math.radians(deg)
            px = cx + math.cos(ang) * ring_r
            py = cy + math.sin(ang) * ring_r
            draw_spectro_star(d, px, py, rad, fill=(*col, 230), inner_r=rad * 0.30)
            draw_spectro_star(d, px, py, rad * 0.52, fill=(255, 255, 255, 235), inner_r=rad * 0.16)

        if chupi:
            # Tiny signature azure '÷' hairclip micro-motif at top-right rim
            ang = math.radians(-42.0)
            hx = cx + math.cos(ang) * (ring_r - 2)
            hy = cy + math.sin(ang) * (ring_r - 2)
            d.rounded_rectangle((hx - 11, hy - 3, hx + 11, hy + 3), radius=3, fill=(56, 165, 255, 230))
            d.ellipse((hx - 3.5, hy - 11, hx + 3.5, hy - 4.5), fill=(56, 165, 255, 230))
            d.ellipse((hx - 3.5, hy + 4.5, hx + 3.5, hy + 11), fill=(255, 214, 112, 230))

    return img.resize((192, 192), Image.Resampling.LANCZOS)


def build_acolyte_cli_badge(accent_rgb, gold_rgb, night=False, chupi=False):
    """Render a 96x96 (3x supersampled) Order of the Deep / Phoebe hairclip CLI terminal badge."""
    S = 288
    img = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)

    bg = (25, 30, 52, 246) if not chupi else (34, 38, 64, 246)
    border = (*gold_rgb, 255) if not night else (*accent_rgb, 255)
    d.rounded_rectangle((20, 34, S - 20, S - 42), radius=48, fill=bg, outline=border, width=12)
    # Subtle inner hairline
    d.rounded_rectangle((32, 46, S - 32, S - 54), radius=38, outline=(*accent_rgb, 110), width=4)

    # High-contrast '>_' prompt for 14pt legibility
    prompt_col = (250, 252, 255, 255)
    d.line((74, 98, 114, 136, 74, 174), fill=prompt_col, width=18, joint="curve")
    for px, py in [(74, 98), (74, 174)]:
        d.ellipse((px - 9, py - 9, px + 9, py + 9), fill=prompt_col)
    d.rounded_rectangle((134, 164, 202, 182), radius=9, fill=(*gold_rgb, 255))

    # Tiny 4-point Spectro star sparkle in top-right corner of badge
    draw_spectro_star(d, 214, 88, 20, fill=(*accent_rgb, 245), inner_r=6.5)
    return img.resize((96, 96), Image.Resampling.LANCZOS)


def build_particle_spectro_star(gold_rgb=(255, 228, 142)):
    """64x64 RGBA 4-pointed Shamir Spectro star particle sprite."""
    S = 192
    glow = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    gd = ImageDraw.Draw(glow)
    gd.ellipse((44, 44, S - 44, S - 44), fill=(*gold_rgb, 115))
    draw_spectro_star(gd, S / 2, S / 2, 78, fill=(*gold_rgb, 180), inner_r=24)
    glow = glow.filter(ImageFilter.GaussianBlur(12))

    fg = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    fd = ImageDraw.Draw(fg)
    draw_spectro_star(fd, S / 2, S / 2, 74, fill=(*gold_rgb, 245), inner_r=20)
    draw_spectro_star(fd, S / 2, S / 2, 42, fill=(255, 252, 240, 255), inner_r=11)
    glow.alpha_composite(fg)
    return glow.resize((64, 64), Image.Resampling.LANCZOS)


def build_particle_prism_shard(cyan_rgb=(126, 204, 255), gold_rgb=(255, 232, 158)):
    """64x64 RGBA faceted Spectro prism crystal shard for bubble shatter & refraction."""
    S = 192
    img = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    cx = cy = S / 2
    outer = [(cx, 20), (S - 34, cy), (cx, S - 20), (34, cy)]
    left_facet = [(cx, 20), (cx, S - 20), (34, cy)]
    right_facet = [(cx, 20), (S - 34, cy), (cx, S - 20)]
    d.polygon(left_facet, fill=(*cyan_rgb, 205))
    d.polygon(right_facet, fill=(*gold_rgb, 225))
    d.polygon(outer, outline=(255, 255, 255, 245), width=6)
    d.line([(cx, 24), (cx, S - 24)], fill=(255, 255, 255, 220), width=4)

    glow = img.filter(ImageFilter.GaussianBlur(8))
    glow.alpha_composite(img)
    return glow.resize((64, 64), Image.Resampling.LANCZOS)


def build_particle_chupi_mote(blue_rgb=(74, 174, 255), gold_rgb=(255, 224, 130)):
    """64x64 RGBA luminous Phoebe '÷' hairclip & wing-mote emblem for Chupi / returnHome."""
    S = 192
    base = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    d = ImageDraw.Draw(base)
    cx = cy = S / 2
    # Tilted glowing division-hairclip motif + tiny star halo
    bar = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    bd = ImageDraw.Draw(bar)
    bd.rounded_rectangle((44, cy - 13, S - 44, cy + 13), radius=13, fill=(*blue_rgb, 240), outline=(255, 255, 255, 235), width=4)
    bd.ellipse((cx - 17, cy - 52, cx + 17, cy - 20), fill=(*blue_rgb, 245), outline=(255, 255, 255, 235), width=4)
    bd.ellipse((cx - 17, cy + 20, cx + 17, cy + 52), fill=(*gold_rgb, 245), outline=(255, 255, 255, 235), width=4)
    bar = bar.rotate(-26, resample=Image.Resampling.BICUBIC)
    glow = bar.filter(ImageFilter.GaussianBlur(10))
    base.alpha_composite(glow)
    base.alpha_composite(bar)
    draw_spectro_star(ImageDraw.Draw(base), S - 42, 46, 20, fill=(255, 246, 205, 245), inner_r=6)
    return base.resize((64, 64), Image.Resampling.LANCZOS)


def paint_starry_pupils(pupils_img, eye_boxes):
    """Overlay crisp Shamir 4-point diamond stars & warm lower glow onto open pupils."""
    out = pupils_img.copy()
    d = ImageDraw.Draw(out)
    for (l, t, r, b) in eye_boxes:
        w = r - l
        h = b - t
        cx = (l + r) / 2.0
        cy = (t + b) / 2.0
        # Warm golden lower-iris crescent reflection
        crescent = Image.new("RGBA", out.size, (0, 0, 0, 0))
        cd = ImageDraw.Draw(crescent)
        cd.ellipse(
            (l + w * 0.20, t + h * 0.52, r - w * 0.20, b - h * 0.10),
            fill=(255, 226, 142, 130),
        )
        crescent = crescent.filter(ImageFilter.GaussianBlur(max(2, w * 0.06)))
        out.alpha_composite(crescent)
        d = ImageDraw.Draw(out)
        # Signature 4-pointed Spectro star catchlight in center-right of iris
        draw_spectro_star(
            d,
            cx + w * 0.10,
            cy + h * 0.06,
            outer_r=w * 0.24,
            inner_r=w * 0.075,
            fill=(255, 248, 214, 250),
        )
        draw_spectro_star(
            d,
            cx - w * 0.18,
            cy - h * 0.16,
            outer_r=w * 0.13,
            inner_r=w * 0.045,
            fill=(255, 255, 255, 255),
        )
    return out


def paint_chupi_blush_head(cleaned_head, eye_boxes, stroke_lid_fn):
    """Paint the playful '菲比啾比' rosy-cheeked smiling closed-eye expression."""
    out = cleaned_head.copy()
    blush = Image.new("RGBA", out.size, (0, 0, 0, 0))
    bd = ImageDraw.Draw(blush)
    for idx, (l, t, r, b) in enumerate(eye_boxes):
        w = r - l
        h = b - t
        cx = (l + r) / 2.0 + (-w * 0.16 if idx == 0 else w * 0.16)
        cy = b + h * 0.12
        bd.ellipse((cx - w * 0.42, cy - h * 0.18, cx + w * 0.42, cy + h * 0.22), fill=(255, 146, 172, 108))
    blush = blush.filter(ImageFilter.GaussianBlur(10))
    # Clip blush strictly to existing opaque face alpha
    alpha = out.getchannel("A")
    blush.putalpha(Image.fromarray(np.minimum(np.asarray(blush.getchannel("A")), np.asarray(alpha))))
    out.alpha_composite(blush)

    draw = ImageDraw.Draw(out)
    for idx, box in enumerate(eye_boxes):
        # Cheerful high-arch Chupi happy eyes (^ ^) + tiny rosy cheek slash ticks
        stroke_lid_fn(draw, box, (43, 18, 25, 255), max(4, round((box[3] - box[1]) * 0.10)), -0.34)
        l, t, r, b = box
        w = r - l
        h = b - t
        sx = (l + r) / 2.0 + (-w * 0.14 if idx == 0 else w * 0.14)
        sy = b + h * 0.12
        for dx in (-7, 3):
            draw.line((sx + dx - 3, sy + 5, sx + dx + 3, sy - 5), fill=(238, 122, 152, 165), width=3)
    return out


def apply_chupi_warmth(image):
    """Subtle sunny golden-cream & rosy tint for the '菲比啾比' theme."""
    arr = np.asarray(image).astype(np.float32)
    rgb = arr[..., :3]
    rgb[..., 0] = np.clip(rgb[..., 0] * 1.025 + 3.0, 0, 255)
    rgb[..., 1] = np.clip(rgb[..., 1] * 1.010 + 1.5, 0, 255)
    rgb[..., 2] = np.clip(rgb[..., 2] * 0.995, 0, 255)
    return Image.fromarray(arr.astype(np.uint8), "RGBA")


def build_preview_card(source_rgba, size=256):
    """Render a 256x256 package preview card featuring Phoebe inside a Ring of Mirrors halo."""
    S = size * 2
    card = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    d = ImageDraw.Draw(card)
    # Soft Rinascita stained-glass circle backdrop
    d.ellipse((18, 18, S - 18, S - 18), fill=(246, 250, 255, 238), outline=(242, 202, 104, 230), width=8)
    d.ellipse((32, 32, S - 32, S - 32), outline=(88, 166, 245, 145), width=4)
    for deg, r in [(-135, 18), (-45, 14), (135, 14), (45, 18)]:
        ang = math.radians(deg)
        px = S / 2 + math.cos(ang) * (S / 2 - 25)
        py = S / 2 + math.sin(ang) * (S / 2 - 25)
        draw_spectro_star(d, px, py, r, fill=(245, 198, 86, 235), inner_r=r * 0.3)

    char_w = round(S * 0.84)
    char_img = source_rgba.resize((char_w, char_w), Image.Resampling.LANCZOS)
    offset = round((S - char_w) / 2)
    card.alpha_composite(char_img, (offset, offset + 6))
    return card.resize((size, size), Image.Resampling.LANCZOS)


def write_crystal_chime_wav(path, notes_hz, duration_s=0.22, sample_rate=44100):
    """Synthesize an ethereal, ultra-quiet 16-bit PCM crystal prism harmonic chime (.wav).

    Pure mathematical sine/harmonic synthesis — zero external samples, crisp decay,
    designed for non-intrusive daily UI feedback (panelOpen & returnHome).
    """
    n_samples = int(round(duration_s * sample_rate))
    t = np.linspace(0.0, duration_s, n_samples, endpoint=False, dtype=np.float64)
    signal = np.zeros_like(t)

    for idx, (freq, start_s, gain) in enumerate(notes_hz):
        local_t = np.maximum(0.0, t - start_s)
        active = (t >= start_s).astype(np.float64)
        # Fast soft attack (6ms) so there is zero click, smooth exponential crystal bell decay
        attack = 1.0 - np.exp(-local_t / 0.006)
        decay = np.exp(-local_t / (0.065 + 0.015 * idx))
        env = active * attack * decay
        # Fundamental + glassy 2nd & inharmonic bell 2.76x overtone
        tone = (
            0.72 * np.sin(2.0 * np.pi * freq * local_t)
            + 0.20 * np.sin(2.0 * np.pi * (freq * 2.0) * local_t)
            + 0.08 * np.sin(2.0 * np.pi * (freq * 2.756) * local_t)
        )
        signal += gain * env * tone

    # Gentle master fade-out over last 15ms to guarantee zero DC offset at end
    tail = min(int(0.015 * sample_rate), n_samples)
    if tail > 0:
        signal[-tail:] *= np.linspace(1.0, 0.0, tail)

    peak = max(float(np.max(np.abs(signal))), 1e-6)
    pcm = np.clip(signal / peak * 0.55 * 32767.0, -32767, 32767).astype("<i2")
    path.parent.mkdir(parents=True, exist_ok=True)
    with wave.open(str(path), "wb") as wf:
        wf.setnchannels(1)
        wf.setsampwidth(2)
        wf.setframerate(sample_rate)
        wf.writeframes(pcm.tobytes())
