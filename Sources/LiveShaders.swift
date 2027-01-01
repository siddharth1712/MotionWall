// The Metal shaders of the interactive wallpapers. They are drawn live from the time, where the
// pointer is and where you clicked, so there is no video: nothing to download and no loop point.
// Compiled when first needed with MTLDevice.makeLibrary(source:), which needs no Xcode.

enum LiveShaders {
    /// Bumped when a shader's look changes, so the desktop pictures made from it are made again.
    static let version = 3

    static let source = #"""
#include <metal_stdlib>
using namespace metal;

// Everything a wallpaper knows. Screen positions are 0...1 with the origin at the bottom left.
struct Uniforms {
    float4 a;            // resolution.xy, time, dim
    float4 b;            // pointer.xy, velocity.xy
    float4 c;            // hover 0...1, hue shift (radians), 0, 0
    float4 clicks[8];    // xy position, z age in seconds, w 1 if used
    float4 trail[24];    // xy position, z age in seconds, w 1 if used
};

struct VOut { float4 position [[position]]; float2 uv; };

vertex VOut live_vertex(uint vid [[vertex_id]]) {
    float2 p = float2(float((vid << 1) & 2), float(vid & 2));
    VOut o;
    o.position = float4(p * 2.0 - 1.0, 0.0, 1.0);
    o.uv = p;
    return o;
}

// MARK: helpers

static float hash21(float2 p) {
    p = fract(p * float2(123.34, 456.21));
    p += dot(p, p + 45.32);
    return fract(p.x * p.y);
}
static float2 hash22(float2 p) {
    float n = hash21(p);
    return float2(n, hash21(p + n + 17.7));
}
static float vnoise(float2 p) {
    float2 i = floor(p), f = fract(p);
    f = f * f * (3.0 - 2.0 * f);
    return mix(mix(hash21(i), hash21(i + float2(1, 0)), f.x),
               mix(hash21(i + float2(0, 1)), hash21(i + float2(1, 1)), f.x), f.y);
}
static float fbm(float2 p) {
    float v = 0.0, a = 0.5;
    const float2x2 m = float2x2(0.8, -0.6, 0.6, 0.8);
    for (int i = 0; i < 5; i++) { v += a * vnoise(p); p = m * p * 2.03 + 11.7; a *= 0.5; }
    return v;
}
static float3 hueRotate(float3 c, float a) {
    const float3 k = float3(0.57735);
    return c * cos(a) + cross(k, c) * sin(a) + k * dot(k, c) * (1.0 - cos(a));
}
// Soft darkening at the edges, a little grain so gradients don't band, and the Darken setting.
static float4 finish(float3 col, float2 uv, float2 res, float dim) {
    float2 q = uv - 0.5;
    col *= 1.0 - 0.35 * dot(q, q);
    col += (hash21(uv * res) - 0.5) / 255.0;
    col *= 1.0 - dim;
    return float4(clamp(col, 0.0, 1.0), 1.0);
}
static float2 centered(float2 uv, float aspect) { return (uv - 0.5) * float2(aspect, 1.0); }

// MARK: Mesh: one continuous gradient of a few deep colours that bends toward your pointer

fragment float4 mesh_frag(VOut in [[stage_in]], constant Uniforms& U [[buffer(0)]]) {
    float2 res = U.a.xy; float t = U.a.z; float aspect = res.x / res.y;
    float2 p = centered(in.uv, aspect);
    float2 m = centered(U.b.xy, aspect);
    float hover = U.c.x;
    // A slow, smooth warp of the whole canvas so the colours flow instead of sliding.
    float2 q = p;
    q += 0.22 * float2(sin(p.y * 1.9 + t * 0.07), cos(p.x * 1.6 - t * 0.06));
    q += 0.10 * float2(sin(q.y * 3.1 - t * 0.09 + 1.3), cos(q.x * 2.7 + t * 0.08));
    const float3 pal[5] = {
        float3(0.07, 0.05, 0.30),   // deep indigo
        float3(0.42, 0.12, 0.62),   // violet
        float3(0.04, 0.34, 0.55),   // ocean
        float3(0.80, 0.22, 0.50),   // rose
        float3(0.02, 0.03, 0.12)    // night
    };
    float3 sum = float3(0.0); float wsum = 0.0;
    for (int i = 0; i < 5; i++) {
        float fi = float(i);
        float2 a = float2(sin(t * (0.045 + 0.011 * fi) + fi * 2.3) * 0.75 * aspect,
                          cos(t * (0.037 + 0.013 * fi) + fi * 1.7) * 0.5);
        a += (m - a) * 0.16 * hover;                           // every colour leans a little toward you
        float d = length(q - a);
        float w = exp(-d * d / 0.20);
        sum += pal[i] * w; wsum += w;
    }
    // Your pointer is a light in the gradient: it brightens and warms whatever colour is under it.
    float2 dm = p - m;
    float glow = exp(-dot(dm, dm) / 0.09) * hover;
    float3 col = sum / max(wsum, 1e-3);
    col += float3(0.75, 0.55, 1.0) * glow * 0.22 + col * glow * 0.6;
    for (int i = 0; i < 8; i++) {
        float4 k = U.clicks[i];
        if (k.w < 0.5) continue;
        float r = length(p - centered(k.xy, aspect));
        float ring = exp(-pow((r - k.z * 0.65) / 0.22, 2.0)) * exp(-k.z * 1.2);
        col += col * ring * 0.9 + float3(0.25, 0.2, 0.4) * ring * 0.15;
    }
    col = hueRotate(col, U.c.y);
    return finish(col, in.uv, res, U.a.w);
}

// MARK: Nebula: dense flowing gas that swirls around the pointer

fragment float4 nebula_frag(VOut in [[stage_in]], constant Uniforms& U [[buffer(0)]]) {
    float2 res = U.a.xy; float t = U.a.z; float aspect = res.x / res.y;
    float2 p = centered(in.uv, aspect);
    float2 m = centered(U.b.xy, aspect);
    float hover = U.c.x;
    float2 dm = p - m;
    float r2 = dot(dm, dm);
    float swirl = hover * 1.5 * exp(-r2 / 0.14);           // the gas turns around the pointer
    float cs = cos(swirl), sn = sin(swirl);
    float2 s = m + float2(dm.x * cs - dm.y * sn, dm.x * sn + dm.y * cs);
    for (int i = 0; i < 8; i++) {
        float4 k = U.clicks[i];
        if (k.w < 0.5) continue;
        float2 away = s - centered(k.xy, aspect);
        float r = length(away);
        s += away / (r + 1e-3) * exp(-pow((r - k.z * 0.6) / 0.16, 2.0)) * exp(-k.z * 1.2) * 0.05;
    }
    float2 f = s * 1.25;
    float a = fbm(f + float2(t * 0.018, -t * 0.011));
    float b = fbm(f + a * 1.9 + float2(5.2 - t * 0.014, 1.3));
    float v = fbm(f * 1.15 + b * 2.1 + float2(t * 0.009, 3.7));
    float body = smoothstep(0.30, 0.78, v);
    float edge = smoothstep(0.55, 0.95, v) * smoothstep(0.35, 0.8, b);
    float3 deep = float3(0.012, 0.014, 0.05);
    float3 mid = float3(0.16, 0.08, 0.45);
    float3 hot = float3(0.88, 0.34, 0.66);
    float3 cold = float3(0.22, 0.62, 0.95);
    float3 col = deep + mid * body * 0.9;
    col += mix(cold, hot, smoothstep(0.3, 0.7, a)) * (edge * 0.8 + body * smoothstep(0.4, 0.9, b) * 0.22);
    col += float3(0.5, 0.6, 1.0) * exp(-r2 / 0.05) * hover * 0.10 * (0.4 + body);
    col = hueRotate(col, U.c.y);
    return finish(col, in.uv, res, U.a.w);
}

// MARK: Silk: slow satin folds lit by a light that follows your pointer

static float silkHeight(float2 p, float t, float2 m, float hover, float aspect, constant Uniforms& U) {
    float2 q = p;
    float along = q.x * 0.82 + q.y * 0.57;
    float h = sin(along * 5.0 + 0.9 * sin(q.y * 1.6 - q.x * 0.8 + t * 0.06) + t * 0.07) * 0.5;
    h += sin(along * 9.5 - t * 0.05 + 1.6 * sin(q.x * 1.3 + t * 0.04)) * 0.16;
    h += sin(along * 2.2 + 2.0) * 0.3;
    for (int i = 0; i < 8; i++) {
        float4 k = U.clicks[i];
        if (k.w < 0.5) continue;
        float r = length(p - centered(k.xy, aspect));
        h += sin((r - k.z * 0.7) * 16.0) * exp(-pow((r - k.z * 0.7) / 0.22, 2.0)) * exp(-k.z * 1.1) * 0.10;
    }
    return h * 0.45;
}

fragment float4 silk_frag(VOut in [[stage_in]], constant Uniforms& U [[buffer(0)]]) {
    float2 res = U.a.xy; float t = U.a.z; float aspect = res.x / res.y;
    float2 p = centered(in.uv, aspect);
    float2 m = centered(U.b.xy, aspect);
    float hover = U.c.x;
    float e = 0.004;
    float h = silkHeight(p, t, m, hover, aspect, U);
    float dx = silkHeight(p + float2(e, 0), t, m, hover, aspect, U) - h;
    float dy = silkHeight(p + float2(0, e), t, m, hover, aspect, U) - h;
    float3 n = normalize(float3(-dx / e, -dy / e, 1.0));
    // With no pointer the light rests up and to the left, and it eases toward you when you arrive.
    float2 lp = mix(float2(-0.5 * aspect, 0.45), m, hover);
    float3 L = normalize(float3(lp - p, 0.55));
    float diff = max(dot(n, L), 0.0);
    float3 H = normalize(L + float3(0.0, 0.0, 1.0));
    float spec = pow(max(dot(n, H), 0.0), 35.0);
    float3 base = mix(float3(0.05, 0.05, 0.22), float3(0.28, 0.12, 0.52), smoothstep(-0.6, 0.6, p.x + p.y * 0.5));
    float3 col = base * (0.05 + 1.1 * pow(diff, 1.6)) + float3(0.6, 0.66, 1.0) * spec * 0.45;
    col += float3(0.10, 0.22, 0.45) * pow(1.0 - n.z, 2.0) * 0.8;     // a soft sheen on the steep folds
    col = hueRotate(col, U.c.y);
    return finish(col, in.uv, res, U.a.w);
}

// MARK: Spotlight: a dark surface that a soft light follows, revealing a faint grid as it passes

fragment float4 spotlight_frag(VOut in [[stage_in]], constant Uniforms& U [[buffer(0)]]) {
    float2 res = U.a.xy; float t = U.a.z; float aspect = res.x / res.y; float px = 1.0 / res.y;
    float2 p = centered(in.uv, aspect);
    float2 m = centered(U.b.xy, aspect);
    float hover = U.c.x;
    float2 dm = p - m;
    float r2 = dot(dm, dm);
    // At rest a slow light drifts on its own, so the wallpaper is never empty.
    float2 rest = float2(sin(t * 0.05) * 0.5 * aspect, cos(t * 0.037) * 0.25);
    float2 dr = p - rest;
    float ambient = exp(-dot(dr, dr) / 0.22) * (1.0 - hover) * 0.55;
    float wide = exp(-r2 / 0.22) * hover;
    float tight = exp(-r2 / 0.012) * hover;
    float beams = pow(max(0.0, 1.0 - abs(atan2(p.x, 0.9 - p.y) - (U.b.x - 0.5) * 0.4) * 2.2), 3.0) * 0.10;
    float3 col = mix(float3(0.012, 0.014, 0.030), float3(0.02, 0.018, 0.05), smoothstep(-0.5, 0.5, p.y));
    col += float3(0.25, 0.18, 0.70) * (wide * 0.42 + ambient * 0.5);
    col += float3(0.70, 0.60, 1.0) * tight * 0.30;
    col += float3(0.25, 0.20, 0.60) * beams * (0.4 + hover);
    // The grid only exists where the light falls.
    const float cell = 0.08;
    float2 g = abs(fract(p / cell + 0.5) - 0.5) * cell;
    float grid = 1.0 - smoothstep(px * 0.5, px * 1.4, min(g.x, g.y));
    col += float3(0.45, 0.42, 0.95) * grid * (pow(wide, 1.6) * 0.38 + ambient * 0.18);
    for (int i = 0; i < 8; i++) {
        float4 k = U.clicks[i];
        if (k.w < 0.5) continue;
        float r = length(p - centered(k.xy, aspect));
        float ring = exp(-pow((r - k.z * 0.7) / 0.05, 2.0)) * exp(-k.z * 1.1);
        col += float3(0.5, 0.45, 1.0) * ring * 0.28 * (1.0 + grid * 2.0);
    }
    col = hueRotate(col, U.c.y);
    return finish(col, in.uv, res, U.a.w);
}

// Shared by the line and dot wallpapers: the bright ring a click sends out, at a point.
static float clickWave(float2 p, float aspect, constant Uniforms& U, float speed, float width) {
    float w = 0.0;
    for (int i = 0; i < 8; i++) {
        float4 k = U.clicks[i];
        if (k.w < 0.5) continue;
        float r = length(p - centered(k.xy, aspect));
        w += exp(-pow((r - k.z * speed) / width, 2.0)) * exp(-k.z * 1.1);
    }
    return w;
}
static float3 accent(float glow, float hue) {
    float3 base = mix(float3(0.16, 0.42, 0.62), float3(0.55, 0.92, 1.0), clamp(glow, 0.0, 1.0));
    return hueRotate(base, hue);
}

// MARK: Lattice: a fine grid of points that bends around the pointer and ripples where you click

fragment float4 lattice_frag(VOut in [[stage_in]], constant Uniforms& U [[buffer(0)]]) {
    float2 res = U.a.xy; float t = U.a.z; float aspect = res.x / res.y; float px = 1.0 / res.y;
    float2 p = centered(in.uv, aspect);
    float2 m = centered(U.b.xy, aspect);
    float hover = U.c.x;
    const float cell = 0.034;

    float2 dm = p - m;
    float lens = exp(-dot(dm, dm) / 0.045) * hover;
    float2 q = p - dm * lens * 0.42;                       // the grid swells around the pointer
    for (int i = 0; i < 8; i++) {
        float4 k = U.clicks[i];
        if (k.w < 0.5) continue;
        float2 away = p - centered(k.xy, aspect);
        float r = length(away);
        float wave = exp(-pow((r - k.z * 0.8) / 0.09, 2.0)) * exp(-k.z * 1.1);
        q -= away / (r + 1e-3) * wave * 0.022;
    }
    q.y += sin(p.x * 3.0 + t * 0.35) * 0.003;

    float2 g = q / cell;
    float2 id = floor(g + 0.5);
    float2 f = (g - id) * cell;
    float2 cpos = id * cell;
    float wave = clickWave(cpos, aspect, U, 0.8, 0.09);
    float near = exp(-dot(cpos - m, cpos - m) / 0.05) * hover;
    float scan = exp(-pow((cpos.y - (fract(t * 0.035) * 2.4 - 1.2)) / 0.10, 2.0)) * 0.35;
    float twinkle = 0.5 + 0.5 * sin(t * 0.6 + hash21(id) * 40.0);
    float energy = 0.16 + 0.10 * twinkle + scan + near * 0.9 + wave * 0.9;

    float radius = px * (0.9 + energy * 1.6);
    float dotMask = 1.0 - smoothstep(radius - px * 0.7, radius + px * 0.7, length(f));
    // A faint plus sign on every fourth point gives the grid a measured, technical feel.
    bool major = (int(id.x) % 4 == 0) && (int(id.y) % 4 == 0);
    float cross = 0.0;
    if (major) {
        float arm = cell * 0.22;
        float2 a = abs(f);
        cross = (1.0 - smoothstep(px * 0.4, px * 1.2, min(a.x, a.y))) * step(max(a.x, a.y), arm) * 0.35;
    }
    float3 col = float3(0.008, 0.012, 0.022) + float3(0.0, 0.01, 0.02) * (1.0 - length(p));
    col += accent(energy * 1.4, U.c.y) * (dotMask * min(energy * 1.5, 1.0) + cross);
    col += accent(1.0, U.c.y) * 0.05 * exp(-dot(dm, dm) / 0.03) * hover;
    return finish(col, in.uv, res, U.a.w);
}

// MARK: Contours: thin map-like lines of a slowly shifting landscape that rises under your pointer

fragment float4 contours_frag(VOut in [[stage_in]], constant Uniforms& U [[buffer(0)]]) {
    float2 res = U.a.xy; float t = U.a.z; float aspect = res.x / res.y;
    float2 p = centered(in.uv, aspect);
    float2 m = centered(U.b.xy, aspect);
    float hover = U.c.x;
    float h = fbm(p * 1.25 + float2(t * 0.012, -t * 0.008));
    float2 dm = p - m;
    h += hover * 0.30 * exp(-dot(dm, dm) / 0.07);
    for (int i = 0; i < 8; i++) {
        float4 k = U.clicks[i];
        if (k.w < 0.5) continue;
        float r = length(p - centered(k.xy, aspect));
        h += exp(-pow((r - k.z * 0.7) / 0.10, 2.0)) * exp(-k.z * 1.0) * 0.10;
    }
    float v = h * 16.0;
    float fw = max(fwidth(v), 1e-4);
    float d = abs(fract(v - 0.5) - 0.5) / fw;              // distance to the nearest line, in pixels
    float line = 1.0 - smoothstep(0.35, 1.25, d);
    float major = (int(floor(v + 0.5)) % 4 == 0) ? 1.0 : 0.0;
    float near = exp(-dot(dm, dm) / 0.09) * hover;
    float strength = line * (0.16 + 0.28 * major + near * 0.7);
    float3 col = float3(0.006, 0.010, 0.020) + float3(0.0, 0.008, 0.016) * smoothstep(-0.5, 0.5, p.y);
    col += accent(strength * 2.2, U.c.y) * strength;
    return finish(col, in.uv, res, U.a.w);
}

// MARK: Threads: fine horizontal lines that swell toward your pointer and roll with a shock wave on a click

fragment float4 threads_frag(VOut in [[stage_in]], constant Uniforms& U [[buffer(0)]]) {
    float2 res = U.a.xy; float t = U.a.z; float aspect = res.x / res.y; float px = 1.0 / res.y;
    float2 p = centered(in.uv, aspect);
    float2 m = centered(U.b.xy, aspect);
    float hover = U.c.x;
    const float spacing = 0.026;

    float2 dm = p - m;
    float pull = exp(-dot(dm * float2(0.7, 1.0), dm * float2(0.7, 1.0)) / 0.05) * hover;
    float y = p.y;
    y -= sin(p.x * 4.0 + p.y * 2.0 + t * 0.30) * 0.006;
    y -= sin(p.x * 1.7 - t * 0.17) * 0.012;
    y += (m.y - p.y) * pull * 0.5;                          // lines lean toward the pointer
    for (int i = 0; i < 8; i++) {
        float4 k = U.clicks[i];
        if (k.w < 0.5) continue;
        float2 away = p - centered(k.xy, aspect);
        float r = length(away);
        float wave = exp(-pow((r - k.z * 0.85) / 0.10, 2.0)) * exp(-k.z * 1.0);
        y -= (away.y / (r + 1e-3)) * wave * 0.03;
    }
    float g = y / spacing;
    float id = floor(g + 0.5);
    float d = abs(g - id) * spacing;
    float line = 1.0 - smoothstep(px * 0.5, px * 1.5, d);
    float lineGlow = hash21(float2(id, 3.0));
    float wave = clickWave(p, aspect, U, 0.85, 0.10);
    float energy = 0.20 + 0.10 * lineGlow + pull * 0.85 + wave * 0.7;
    float across = smoothstep(-0.9, 0.9, p.x);
    float3 tint = mix(float3(0.55, 0.40, 1.0), float3(0.35, 0.90, 1.0), across);
    float3 col = float3(0.008, 0.008, 0.02);
    col += hueRotate(tint, U.c.y) * line * energy * (0.55 + 0.45 * across) * (1.0 - smoothstep(0.35, 0.62, abs(p.y)));
    return finish(col, in.uv, res, U.a.w);
}

// MARK: Orbit: thin rotating rings and tick marks that turn toward your pointer and pulse on a click

fragment float4 orbit_frag(VOut in [[stage_in]], constant Uniforms& U [[buffer(0)]]) {
    float2 res = U.a.xy; float t = U.a.z; float aspect = res.x / res.y; float px = 1.0 / res.y;
    float2 p = centered(in.uv, aspect);
    float2 m = centered(U.b.xy, aspect);
    float hover = U.c.x;
    float2 c = (m / max(aspect, 1.0)) * 0.05;               // the whole thing drifts a little with the pointer
    float2 q = p - c;
    float r = length(q);
    float ang = atan2(q.y, q.x);
    float pointerAng = atan2(m.y - c.y, m.x - c.x);
    float3 col = float3(0.006, 0.009, 0.018);
    for (int i = 0; i < 9; i++) {
        float fi = float(i);
        float radius = 0.10 + 0.085 * fi + 0.004 * sin(t * 0.3 + fi);
        float dir = (i % 2 == 0) ? 1.0 : -1.0;
        float a = ang + dir * (t * (0.03 + 0.012 * fi)) + fi * 1.3;
        float d = abs(r - radius);
        float ring = 1.0 - smoothstep(px * 0.5, px * 1.5, d);
        // Some rings are whole, some are broken into arcs or dashes.
        float segments = 4.0 + 5.0 * fi;
        float dash = (i % 3 == 0) ? 1.0 : step(fract(a / 6.28318 * segments), (i % 3 == 1) ? 0.62 : 0.30);
        // The arc nearest the pointer lights up.
        float da = abs(atan2(sin(ang - pointerAng), cos(ang - pointerAng)));
        float reach = exp(-da * da / 0.35) * hover * exp(-pow((r - length(m - c)) / 0.55, 2.0));
        float rippleFromClicks = 0.0;
        for (int k = 0; k < 8; k++) {
            float4 ck = U.clicks[k];
            if (ck.w < 0.5) continue;
            rippleFromClicks += exp(-pow((radius - ck.z * 0.75) / 0.07, 2.0)) * exp(-ck.z * 0.9);
        }
        float e = 0.16 + 0.05 * fi / 8.0 + reach * 0.9 + rippleFromClicks * 0.9;
        col += accent(e * 1.6, U.c.y) * ring * dash * min(e, 1.0);
    }
    // Fine tick marks just outside the outer ring, like a dial.
    float outer = 0.10 + 0.085 * 8.0 + 0.045;
    float cellAng = fract((ang + t * 0.01) / 6.28318 * 180.0);
    float tickPx = min(cellAng, 1.0 - cellAng) * (6.28318 * outer / 180.0);
    float tick = (1.0 - smoothstep(px * 0.5, px * 1.5, tickPx)) * step(abs(r - outer), 0.008);
    col += accent(0.2, U.c.y) * tick * 0.22;
    // A faint cross and a point at the centre.
    float cross = (1.0 - smoothstep(px * 0.4, px * 1.2, min(abs(q.x), abs(q.y)))) * step(r, 0.05) * 0.25;
    col += accent(0.5, U.c.y) * (cross + (1.0 - smoothstep(px * 1.2, px * 2.4, r)) * 0.6);
    return finish(col, in.uv, res, U.a.w);
}

// MARK: Fireflies: drifting lights that gather near the pointer and scatter when you click

fragment float4 fireflies_frag(VOut in [[stage_in]], constant Uniforms& U [[buffer(0)]]) {
    float2 res = U.a.xy; float t = U.a.z; float aspect = res.x / res.y;
    float2 p = centered(in.uv, aspect);
    float2 m = centered(U.b.xy, aspect);
    float hover = U.c.x;
    float3 bg = mix(float3(0.006, 0.01, 0.02), float3(0.012, 0.03, 0.04), smoothstep(-0.5, 0.6, p.y));
    float3 col = bg;
    for (int layer = 0; layer < 3; layer++) {
        float scale = 4.0 + 4.5 * float(layer);             // cells across the screen height
        float size = 0.0055 - 0.0015 * float(layer);
        float2 drift = float2(0.0, t * 0.012 * (1.0 + float(layer)));
        float2 sp = (p + drift) * scale;
        float2 cell = floor(sp);
        for (int j = -1; j <= 1; j++) {
            for (int i = -1; i <= 1; i++) {
                float2 c = cell + float2(float(i), float(j));
                float2 h = hash22(c + float(layer) * 31.7);
                float2 pos = c + 0.5 + 0.34 * float2(sin(t * (0.3 + h.x * 0.5) + h.y * 6.28),
                                                      cos(t * (0.26 + h.y * 0.5) + h.x * 6.28));
                float2 wp = pos / scale - drift;
                float2 to = m - wp;
                float dist = length(to);
                float pull = hover * smoothstep(0.7, 0.0, dist);
                float2 move = to * pull * 0.6;
                float cap = 0.5 / scale;
                float ml = length(move);
                if (ml > cap) move *= cap / ml;
                wp += move;
                float burst = 0.0;
                for (int k = 0; k < 8; k++) {
                    float4 ck = U.clicks[k];
                    if (ck.w < 0.5) continue;
                    float2 away = wp - centered(ck.xy, aspect);
                    float r = length(away);
                    float wave = exp(-pow((r - ck.z * 0.7) / 0.16, 2.0)) * exp(-ck.z * 1.3);
                    wp += normalize(away + 1e-4) * min(wave * 0.12, cap);
                    burst += wave;
                }
                float dd = length(p - wp);
                float tw = 0.55 + 0.45 * sin(t * (0.9 + h.x * 2.6) + h.y * 20.0);
                float glow = exp(-dd * dd / (size * size)) + 0.05 * exp(-dd / (size * 4.0));
                float3 warm = mix(float3(0.45, 0.85, 1.0), float3(0.85, 0.95, 1.0), h.x);
                col += warm * glow * tw * (0.7 + pull * 1.6 + burst * 1.5) * (1.0 - 0.18 * float(layer));
            }
        }
    }
    col = hueRotate(col, U.c.y);
    return finish(col, in.uv, res, U.a.w);
}
"""#
}
