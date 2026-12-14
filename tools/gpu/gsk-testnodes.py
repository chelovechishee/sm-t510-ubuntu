#!/usr/bin/python3
# gsk-testnodes.py OUT.node [2]: writes a GSK render node scene that exercises
# what GTK's GL renderer computes with shader derivatives (fwidth): text
# (rect_coverage of the glyph quads), rounded clips and rectangles, borders,
# shadows, gradients, rotated and scaled content, a texture. Render it with
#   gtk4-rendernode-tool render --renderer=gl|cairo OUT.node OUT.png
# Needs a GDK display connection only (no window is created).
import sys
import gi
gi.require_version("Gtk", "4.0")
gi.require_version("Gsk", "4.0")
gi.require_version("Graphene", "1.0")
gi.require_version("Pango", "1.0")
gi.require_version("PangoCairo", "1.0")
from gi.repository import Gtk, Gsk, Gdk, Graphene, Pango, PangoCairo, GLib

W, H = 480, 720


def rgba(s):
    c = Gdk.RGBA()
    c.parse(s)
    return c


def rect(x, y, w, h):
    return Graphene.Rect().init(x, y, w, h)


def rrect(x, y, w, h, r):
    rr = Gsk.RoundedRect()
    rr.init_from_rect(rect(x, y, w, h), r)
    return rr


fontmap = PangoCairo.FontMap.get_default()
pctx = fontmap.create_context()


def text(s, x, y, desc, color="#202020"):
    layout = Pango.Layout.new(pctx)
    layout.set_font_description(Pango.FontDescription.from_string(desc))
    layout.set_text(s, -1)
    snap.save()
    snap.translate(Graphene.Point().init(x, y))
    snap.append_layout(layout, rgba(color))
    snap.restore()


def scene():
    snap.append_color(rgba("#fafafa"), rect(0, 0, W, H))
    # text at several sizes
    text("Hello, GTK on the G71! 0123456789", 10, 8, "Cantarell 9")
    text("Съешь же ещё этих булок — Ёё Жж Щщ", 10, 26, "Cantarell 11")
    text("The quick brown fox jumps over", 10, 48, "Cantarell Bold 15")
    text("Aa Gg 字", 10, 76, "Cantarell 28")
    # rounded rectangles and clips
    for i, r in enumerate((2, 6, 12, 24)):
        x = 10 + i * 116
        snap.push_rounded_clip(rrect(x, 130, 104, 60, r))
        snap.append_color(rgba("#3584e4"), rect(x, 130, 104, 60))
        snap.pop()
        text("r=%d" % r, x + 30, 150, "Cantarell 11", "#ffffff")
    # borders (1 px and 2 px, rounded)
    for i, (r, w) in enumerate(((0, 1), (6, 1), (12, 2), (30, 3))):
        x = 10 + i * 116
        snap.append_border(rrect(x, 206, 104, 50, r), [w] * 4,
                           [rgba("#1c1c1c")] * 4)
    # box shadows
    for i, blur in enumerate((0, 4, 12)):
        x = 30 + i * 150
        snap.append_outset_shadow(rrect(x, 280, 110, 60, 10), rgba("rgba(0,0,0,0.45)"),
                                  0, 4, 0, blur)
        snap.push_rounded_clip(rrect(x, 280, 110, 60, 10))
        snap.append_color(rgba("#ffffff"), rect(x, 280, 110, 60))
        snap.pop()
        text("blur %d" % blur, x + 28, 300, "Cantarell 11")
    # gradient
    stops = []
    for off, c in ((0.0, "#e01b24"), (0.5, "#f6d32d"), (1.0, "#33d17a")):
        st = Gsk.ColorStop()
        st.offset = off
        st.color = rgba(c)
        stops.append(st)
    snap.append_linear_gradient(rect(10, 370, 460, 30), Graphene.Point().init(10, 0),
                                Graphene.Point().init(470, 0), stops)
    # rotated content: AA along slanted edges
    snap.save()
    snap.translate(Graphene.Point().init(120, 470))
    snap.rotate(12)
    snap.push_rounded_clip(rrect(-90, -30, 180, 60, 14))
    snap.append_color(rgba("#9141ac"), rect(-90, -30, 180, 60))
    snap.pop()
    text("rotated 12°", -50, -10, "Cantarell 13", "#ffffff")
    snap.restore()
    # scaled (as with a 1.5 / 2 display scale)
    snap.save()
    snap.translate(Graphene.Point().init(250, 430))
    snap.scale(1.5, 1.5)
    snap.push_rounded_clip(rrect(0, 0, 140, 50, 10))
    snap.append_color(rgba("#26a269"), rect(0, 0, 140, 50))
    snap.pop()
    text("scale 1.5", 20, 14, "Cantarell 11", "#ffffff")
    snap.restore()
    # texture (an icon-like checker) drawn scaled
    data = bytearray()
    for y in range(16):
        for x in range(16):
            on = (x // 4 + y // 4) % 2
            data += bytes((40, 40, 200, 255) if on else (240, 240, 240, 255))
    tex = Gdk.MemoryTexture.new(16, 16, Gdk.MemoryFormat.R8G8B8A8, GLib.Bytes.new(bytes(data)), 64)
    snap.append_texture(tex, rect(20, 560, 64, 64))
    snap.push_rounded_clip(rrect(110, 560, 64, 64, 32))
    snap.append_texture(tex, rect(110, 560, 64, 64))
    snap.pop()
    # opacity group with text
    snap.push_opacity(0.6)
    text("opacity 0.6 text", 200, 580, "Cantarell 15")
    snap.pop()
    text("end", 10, 690, "Cantarell 11")


def scene2():
    """Every other kind of node GSK has a shader for"""
    snap.append_color(rgba("#ffffff"), rect(0, 0, W, H))
    stops = []
    for off, c in ((0.0, "#1c71d8"), (0.4, "#c061cb"), (1.0, "#ffa348")):
        st = Gsk.ColorStop()
        st.offset = off
        st.color = rgba(c)
        stops.append(st)
    snap.append_radial_gradient(rect(10, 10, 140, 100), Graphene.Point().init(80, 60),
                                70, 50, 0, 1, stops)
    snap.append_conic_gradient(rect(160, 10, 140, 100), Graphene.Point().init(230, 60), 30, stops)
    snap.append_repeating_linear_gradient(rect(310, 10, 160, 100), Graphene.Point().init(310, 10),
                                          Graphene.Point().init(340, 40), stops)
    # inset shadow
    snap.append_inset_shadow(rrect(10, 130, 140, 80, 16), rgba("rgba(0,0,0,0.6)"), 2, 3, 1, 8)
    # blur
    snap.push_blur(4)
    text("blurred text", 170, 150, "Cantarell Bold 15")
    snap.pop()
    # color matrix (desaturate)
    m = Graphene.Matrix().init_from_float([0.3, 0.3, 0.3, 0, 0.59, 0.59, 0.59, 0, 0.11, 0.11, 0.11, 0, 0, 0, 0, 1])
    snap.push_color_matrix(m, Graphene.Vec4().init(0, 0, 0, 0))
    snap.append_color(rgba("#e01b24"), rect(320, 130, 60, 60))
    text("gray", 330, 150, "Cantarell 11", "#ffffff")
    snap.pop()
    # cross fade
    snap.push_cross_fade(0.5)
    snap.append_color(rgba("#2ec27e"), rect(10, 230, 100, 60))
    snap.pop()
    snap.append_color(rgba("#3584e4"), rect(40, 250, 100, 60))
    snap.pop()
    # blend modes
    snap.push_blend(Gsk.BlendMode.MULTIPLY)
    snap.append_color(rgba("#f6d32d"), rect(170, 230, 100, 60))
    snap.pop()
    snap.append_color(rgba("#62a0ea"), rect(200, 250, 100, 60))
    snap.pop()
    # mask: text as a mask over a gradient
    snap.push_mask(Gsk.MaskMode.ALPHA)
    snap.append_linear_gradient(rect(10, 330, 460, 60), Graphene.Point().init(10, 0),
                                Graphene.Point().init(470, 0), stops)
    snap.pop()
    text("MASKED GRADIENT TEXT", 20, 340, "Cantarell Heavy 26")
    snap.pop()
    # repeat
    snap.push_repeat(rect(10, 410, 220, 80), rect(10, 410, 20, 20))
    snap.append_color(rgba("#c64600"), rect(10, 410, 10, 10))
    snap.append_color(rgba("#813d9c"), rect(20, 420, 10, 10))
    snap.pop()
    # paths: fill and stroke (GSK masks them)
    b = Gsk.PathBuilder.new()
    b.add_circle(Graphene.Point().init(320, 450), 40)
    b.move_to(380, 420)
    b.cubic_to(420, 380, 460, 500, 470, 430)
    path = b.to_path()
    snap.append_fill(path, Gsk.FillRule.WINDING, rgba("#26a269"))
    stroke = Gsk.Stroke.new(3)
    snap.append_stroke(path, stroke, rgba("#000000"))
    # outlined text with a rounded clip and a border around it
    snap.push_rounded_clip(rrect(10, 520, 300, 60, 20))
    snap.append_color(rgba("#deddda"), rect(10, 520, 300, 60))
    text("in a rounded clip", 30, 535, "Cantarell 17")
    snap.pop()
    snap.append_border(rrect(10, 520, 300, 60, 20), [1] * 4, [rgba("#77767b")] * 4)
    # a texture downscaled (mipmaps) and upscaled
    data = bytearray()
    for y in range(64):
        for x in range(64):
            data += bytes(((x * 4) % 256, (y * 4) % 256, 128 if (x ^ y) & 8 else 32, 255))
    tex = Gdk.MemoryTexture.new(64, 64, Gdk.MemoryFormat.R8G8B8A8, GLib.Bytes.new(bytes(data)), 256)
    snap.append_scaled_texture(tex, Gsk.ScalingFilter.TRILINEAR, rect(330, 520, 24, 24))
    snap.append_scaled_texture(tex, Gsk.ScalingFilter.LINEAR, rect(360, 520, 110, 110))
    snap.push_opacity(0.5)
    snap.append_color(rgba("#000000"), rect(10, 600, 300, 4))
    snap.pop()


snap = Gtk.Snapshot()
(scene2 if len(sys.argv) > 2 and sys.argv[2] == "2" else scene)()
node = snap.to_node()
node.write_to_file(sys.argv[1])
print("wrote", sys.argv[1])
