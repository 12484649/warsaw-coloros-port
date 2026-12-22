#!/usr/bin/env python3
"""Generate sleek MuneotOS V1.0.0.0 About Device card animation (MP4 + WebP frames)."""
import math, os, subprocess, sys
from PIL import Image, ImageDraw, ImageFilter, ImageFont

OUT_DIR = sys.argv[1] if len(sys.argv) > 1 else "/tmp/muneot_res"
W, H = 984, 840
FPS = 60
DUR_SEC = 3.0
N_FRAMES = int(FPS * DUR_SEC)

RAW_DIR = os.path.join(OUT_DIR, "raw")
DRAW_DIR = os.path.join(OUT_DIR, "drawable")
os.makedirs(RAW_DIR, exist_ok=True)
os.makedirs(DRAW_DIR, exist_ok=True)

FONT_BOLD = "/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf"
FONT_REG = "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf"
font_title = ImageFont.truetype(FONT_BOLD, 114)
font_ver = ImageFont.truetype(FONT_BOLD, 42)
font_sub = ImageFont.truetype(FONT_REG, 26)

def ease_out_cubic(x):
    x = max(0.0, min(1.0, x))
    return 1.0 - (1.0 - x) ** 3

def ease_in_out(x):
    x = max(0.0, min(1.0, x))
    return 3 * x * x - 2 * x * x * x

def render_frame(idx):
    t = idx / float(N_FRAMES - 1)  # 0..1
    # Deep obsidian-to-indigo background with subtle animated aurora blobs
    img = Image.new("RGBA", (W, H), (9, 13, 24, 255))

    # Draw smooth glowing aurora orbs on a smaller canvas then upscale+blur for ultra-smooth gradients
    glow = Image.new("RGBA", (270, 270), (0, 0, 0, 0))
    gd = ImageDraw.Draw(glow)
    ang = t * math.pi * 1.4
    cx1 = 135 + int(48 * math.cos(ang))
    cy1 = 120 + int(36 * math.sin(ang))
    cx2 = 135 + int(56 * math.cos(ang + 2.2))
    cy2 = 150 + int(42 * math.sin(ang + 2.2))
    cx3 = 135 + int(35 * math.sin(ang * 1.5))
    cy3 = 135 + int(30 * math.cos(ang * 1.5))

    a_in = ease_out_cubic(min(1.0, t * 2.2))
    gd.ellipse((cx1 - 95, cy1 - 95, cx1 + 95, cy1 + 95), fill=(28, 126, 255, int(115 * a_in)))
    gd.ellipse((cx2 - 90, cy2 - 90, cx2 + 90, cy2 + 90), fill=(124, 58, 237, int(105 * a_in)))
    gd.ellipse((cx3 - 75, cy3 - 75, cx3 + 75, cy3 + 75), fill=(6, 182, 212, int(80 * a_in)))
    glow = glow.filter(ImageFilter.GaussianBlur(radius=34)).resize((W, H), Image.BILINEAR)
    img = Image.alpha_composite(img, glow)

    # Luminous orbital rings around center
    ring_layer = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    rd = ImageDraw.Draw(ring_layer)
    ring_p = ease_out_cubic(min(1.0, t * 1.8))
    r1 = int(310 + 40 * (1.0 - ring_p))
    r2 = int(370 + 55 * (1.0 - ring_p))
    alpha_r1 = int(125 * ring_p)
    alpha_r2 = int(75 * ring_p)
    start_deg = -90 + t * 120
    rd.arc((W // 2 - r1, H // 2 - r1, W // 2 + r1, H // 2 + r1),
           start=start_deg, end=start_deg + 275 * ring_p,
           fill=(56, 189, 248, alpha_r1), width=5)
    rd.arc((W // 2 - r2, H // 2 - r2, W // 2 + r2, H // 2 + r2),
           start=start_deg + 180, end=start_deg + 180 + 220 * ring_p,
           fill=(167, 139, 250, alpha_r2), width=3)

    # Subtle bloom on rings
    ring_glow = ring_layer.filter(ImageFilter.GaussianBlur(radius=10))
    img = Image.alpha_composite(img, ring_glow)
    img = Image.alpha_composite(img, ring_layer)

    # Center text: "MuneotOS"
    txt_p = ease_out_cubic((t - 0.10) / 0.45)
    if txt_p > 0.01:
        txt_layer = Image.new("RGBA", (W, H), (0, 0, 0, 0))
        td = ImageDraw.Draw(txt_layer)
        title = "MuneotOS"
        bbox = td.textbbox((0, 0), title, font=font_title)
        tw = bbox[2] - bbox[0]
        th = bbox[3] - bbox[1]
        tx = (W - tw) // 2
        ty = int(H * 0.41 - th // 2 + (1.0 - txt_p) * 38)
        a_txt = int(255 * txt_p)

        # Soft cyan/white halo behind title
        halo = Image.new("RGBA", (W, H), (0, 0, 0, 0))
        hd = ImageDraw.Draw(halo)
        hd.text((tx, ty), title, font=font_title, fill=(56, 189, 248, int(110 * txt_p)))
        halo = halo.filter(ImageFilter.GaussianBlur(radius=18))
        img = Image.alpha_composite(img, halo)

        # Render "Muneot" in crisp white and "OS" in luminous sky-blue
        part1 = "Muneot"
        part2 = "OS"
        b1 = td.textbbox((0, 0), part1, font=font_title)
        w1 = b1[2] - b1[0]
        td.text((tx, ty), part1, font=font_title, fill=(248, 250, 252, a_txt))
        td.text((tx + w1 + 4, ty), part2, font=font_title, fill=(56, 189, 248, a_txt))

        # Subtle sheen sweep across title between t=0.45..0.85
        if 0.42 < t < 0.88:
            sp = ease_in_out((t - 0.42) / 0.46)
            sx = int(tx - 120 + sp * (tw + 240))
            sheen = Image.new("RGBA", (W, H), (0, 0, 0, 0))
            sd = ImageDraw.Draw(sheen)
            sd.line([(sx, ty - 20), (sx + 40, ty + th + 20)], fill=(255, 255, 255, 95), width=28)
            sheen = sheen.filter(ImageFilter.GaussianBlur(radius=14))
            img = Image.alpha_composite(img, sheen)

        img = Image.alpha_composite(img, txt_layer)

    # Version pill: "V1.0.0.0"
    ver_p = ease_out_cubic((t - 0.30) / 0.40)
    if ver_p > 0.01:
        vl = Image.new("RGBA", (W, H), (0, 0, 0, 0))
        vd = ImageDraw.Draw(vl)
        ver_txt = "V1.0.0.0"
        vb = vd.textbbox((0, 0), ver_txt, font=font_ver)
        vw, vh = vb[2] - vb[0], vb[3] - vb[1]
        px, py = 46, 18
        rx1 = (W - vw) // 2 - px
        ry1 = int(H * 0.56 + (1.0 - ver_p) * 26)
        rx2 = (W + vw) // 2 + px
        ry2 = ry1 + vh + py * 2
        a_v = int(255 * ver_p)
        vd.rounded_rectangle((rx1, ry1, rx2, ry2), radius=36,
                             fill=(30, 41, 59, int(190 * ver_p)),
                             outline=(56, 189, 248, int(180 * ver_p)), width=3)
        vd.text(((W - vw) // 2, ry1 + py - 4), ver_txt, font=font_ver, fill=(224, 242, 254, a_v))

        sub_txt = "Powered for Redmi K90 Ultra"
        sb = vd.textbbox((0, 0), sub_txt, font=font_sub)
        sw = sb[2] - sb[0]
        vd.text(((W - sw) // 2, ry2 + 28), sub_txt, font=font_sub, fill=(148, 163, 184, int(190 * ver_p)))
        img = Image.alpha_composite(img, vl)

    return img.convert("RGB")

mp4_path = os.path.join(RAW_DIR, "about_device_easter_egg_video.mp4")
cmd = [
    "ffmpeg", "-y", "-f", "rawvideo", "-vcodec", "rawvideo",
    "-s", f"{W}x{H}", "-pix_fmt", "rgb24", "-r", str(FPS),
    "-i", "-", "-c:v", "libx264", "-pix_fmt", "yuv420p",
    "-profile:v", "main", "-crf", "18", "-movflags", "+faststart",
    mp4_path
]
proc = subprocess.Popen(cmd, stdin=subprocess.PIPE, stderr=subprocess.DEVNULL)
last_img = None
for i in range(N_FRAMES):
    im = render_frame(i)
    proc.stdin.write(im.tobytes())
    if i == N_FRAMES - 1:
        last_img = im
proc.stdin.close()
ret = proc.wait()
if ret != 0:
    raise SystemExit(f"ffmpeg failed: {ret}")

# Save matching static last-frame (1080x1080) & placeholder (328x328) WebP images
sq = Image.new("RGB", (1080, 1080), (9, 13, 24))
sq.paste(last_img.resize((1080, int(1080 * H / W)), Image.LANCZOS), (0, (1080 - int(1080 * H / W)) // 2))
for name in ("about_device_top_video_last_frame_17.webp",
             "about_device_top_video_last_frame.webp",
             "about_device_top_video_last_frame_land_17.webp",
             "about_device_top_video_last_frame_land.webp"):
    sq.save(os.path.join(DRAW_DIR, name), "WEBP", quality=92)

ph = sq.resize((328, 328), Image.LANCZOS)
for name in ("about_device_top_video_placeholder_17.webp",
             "about_device_top_video_placeholder.webp",
             "about_device_top_video_placeholder_land_17.webp",
             "about_device_top_video_placeholder_land.webp"):
    ph.save(os.path.join(DRAW_DIR, name), "WEBP", quality=90)

# Also copy MP4 for land/foldable variants so all orientations match
import shutil
for extra in ("about_device_easter_egg_video_land.mp4",
              "about_device_easter_egg_video_foldable.mp4"):
    shutil.copyfile(mp4_path, os.path.join(RAW_DIR, extra))

print("MUNEOT_ANIM_OK:", mp4_path, os.path.getsize(mp4_path), "bytes")
