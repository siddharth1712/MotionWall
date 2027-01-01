// The Metal shaders of the interactive wallpapers. They are drawn live from the time, where the
// pointer is and where you clicked, so there is no video: nothing to download and no loop point.
// Compiled when first needed with MTLDevice.makeLibrary(source:), which needs no Xcode.

enum LiveShaders {
    /// Bumped when a shader's look changes, so the desktop pictures made from it are made again.
    static let version = 1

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

// MARK: Aurora: slow glowing colour that leans toward the pointer and pulses where you click

constant float3 AURORA[5] = {
    float3(0.32, 0.18, 0.95), float3(0.05, 0.65, 0.85), float3(0.95, 0.25, 0.60),
    float3(0.15, 0.85, 0.55), float3(0.98, 0.55, 0.25)
};

fragment float4 aurora_frag(VOut in [[stage_in]], constant Uniforms& U [[buffer(0)]]) {
    float2 res = U.a.xy; float t = U.a.z; float aspect = res.x / res.y;
    float2 p = centered(in.uv, aspect);
    float2 m = centered(U.b.xy, aspect);
    float hover = U.c.x;
    float2 w = float2(fbm(p * 1.2 + float2(t * 0.04, 0.0)), fbm(p * 1.2 + float2(5.2, t * 0.04 + 1.3))) - 0.5;
    float2 q = p + w * 0.6;
    float3 col = float3(0.015, 0.02, 0.06);
    for (int i = 0; i < 5; i++) {
        float fi = float(i);
        float2 c = float2(sin(t * (0.07 + 0.013 * fi) + fi * 1.9) * 0.62 * aspect,
                          cos(t * (0.05 + 0.017 * fi) + fi * 2.7) * 0.38);
        c += (m - c) * 0.22 * hover;                      // the colours lean toward the pointer
        float d2 = dot(q - c, q - c);
        col += AURORA[i] * exp(-d2 / (0.16 + 0.03 * fi)) * 0.78;
    }
    col += float3(0.85, 0.55, 1.0) * exp(-dot(q - m, q - m) / 0.03) * 0.28 * hover;
    for (int i = 0; i < 8; i++) {
        float4 k = U.clicks[i];
        if (k.w < 0.5) continue;
        float r = length(p - centered(k.xy, aspect));
        float ring = exp(-pow((r - k.z * 0.75) / 0.10, 2.0)) * exp(-k.z * 1.1);
        col += float3(0.7, 0.85, 1.0) * ring * 0.26;
    }
    col = 1.0 - exp(-col * 1.35);
    col = hueRotate(col, U.c.y);
    return finish(col, in.uv, res, U.a.w);
}

// MARK: Ink: dark smoke that curls around the pointer's path and blooms where you click

static float3 inkRamp(float t) {
    const float3 c1 = float3(0.20, 0.12, 0.62), c2 = float3(0.12, 0.72, 0.95), c3 = float3(1.0, 0.62, 0.88);
    return mix(mix(c1, c2, smoothstep(0.0, 0.6, t)), c3, smoothstep(0.6, 1.0, t));
}

fragment float4 ink_frag(VOut in [[stage_in]], constant Uniforms& U [[buffer(0)]]) {
    float2 res = U.a.xy; float t = U.a.z; float aspect = res.x / res.y;
    float2 p = centered(in.uv, aspect);
    float2 m = centered(U.b.xy, aspect);
    float hover = U.c.x;
    float d = hover * exp(-dot(p - m, p - m) / 0.012) * 0.3;
    for (int i = 0; i < 24; i++) {
        float4 s = U.trail[i];
        if (s.w < 0.5) continue;
        float2 c = centered(s.xy, aspect);
        d += exp(-dot(p - c, p - c) / (0.0025 + 0.010 * s.z)) * exp(-s.z * 0.55) * 0.16;
    }
    for (int i = 0; i < 8; i++) {
        float4 k = U.clicks[i];
        if (k.w < 0.5) continue;
        float r = length(p - centered(k.xy, aspect));
        d += exp(-pow((r - k.z * 0.42) / 0.09, 2.0)) * exp(-k.z * 0.8) * 0.7;
    }
    float2 f = p * 2.0;
    f += float2(fbm(f + t * 0.06), fbm(f + float2(7.3, -t * 0.05))) * (1.4 + d * 0.8);
    float n = fbm(f + d * 1.2);
    float v = n * 0.95 + d * 0.55;
    float body = smoothstep(0.42, 0.95, v);
    float ambient = smoothstep(0.22, 0.70, n) * 0.5;        // faint smoke even when nothing is happening
    float3 bg = mix(float3(0.008, 0.012, 0.035), float3(0.03, 0.02, 0.085), in.uv.y);
    float3 col = bg + inkRamp(clamp(v * 0.9 - 0.15, 0.0, 1.0)) * max(body, ambient) * 0.95;
    col = hueRotate(col, U.c.y);
    return finish(col, in.uv, res, U.a.w);
}

// MARK: Ripples: still water; rings spread from your clicks and the pointer leaves a wake

static float ripplesHeight(float2 p, float aspect, float t, constant Uniforms& U) {
    float h = 0.0;
    for (int i = 0; i < 8; i++) {
        float4 k = U.clicks[i];
        if (k.w < 0.5) continue;
        float r = length(p - centered(k.xy, aspect));
        float x = r - k.z * 0.55;
        h += sin(x * 46.0) * exp(-pow(x / 0.20, 2.0)) * exp(-k.z * 0.8) * 0.0065;
    }
    for (int i = 0; i < 24; i++) {
        float4 s = U.trail[i];
        if (s.w < 0.5) continue;
        float r = length(p - centered(s.xy, aspect));
        float x = r - s.z * 0.30;
        h += sin(x * 70.0) * exp(-pow(x / 0.08, 2.0)) * exp(-s.z * 1.6) * 0.0016;
    }
    h += sin(p.x * 4.0 + t * 0.35) * 0.0012 + sin(p.y * 5.0 - t * 0.28 + p.x * 2.0) * 0.001;
    return h;
}

fragment float4 ripples_frag(VOut in [[stage_in]], constant Uniforms& U [[buffer(0)]]) {
    float2 res = U.a.xy; float t = U.a.z; float aspect = res.x / res.y;
    float2 p = centered(in.uv, aspect);
    const float e = 0.0025;
    float dx = ripplesHeight(p + float2(e, 0), aspect, t, U) - ripplesHeight(p - float2(e, 0), aspect, t, U);
    float dy = ripplesHeight(p + float2(0, e), aspect, t, U) - ripplesHeight(p - float2(0, e), aspect, t, U);
    float3 n = normalize(float3(-dx * 7.0, -dy * 7.0, 2.0 * e));
    float2 rp = p + n.xy * 0.6;                            // the water bends what's under it
    float g = smoothstep(-0.55, 0.6, rp.y * 0.9 + 0.12 * fbm(rp * 2.0 + t * 0.03));
    float3 deep = float3(0.01, 0.06, 0.14), shallow = float3(0.05, 0.42, 0.52);
    float3 col = mix(deep, shallow, g);
    float caustic = pow(fbm(rp * 5.0 + float2(t * 0.12, -t * 0.09)), 3.0);
    col += float3(0.3, 0.8, 0.85) * caustic * 0.35 * g;
    float3 L = normalize(float3(0.35, 0.55, 0.75));
    float spec = pow(max(dot(reflect(-L, n), float3(0, 0, 1)), 0.0), 90.0);
    col += float3(0.85, 0.95, 1.0) * spec * 0.9;
    col = hueRotate(col, U.c.y);
    return finish(col, in.uv, res, U.a.w);
}

// MARK: Fireflies: drifting lights that gather near the pointer and scatter when you click

fragment float4 fireflies_frag(VOut in [[stage_in]], constant Uniforms& U [[buffer(0)]]) {
    float2 res = U.a.xy; float t = U.a.z; float aspect = res.x / res.y;
    float2 p = centered(in.uv, aspect);
    float2 m = centered(U.b.xy, aspect);
    float hover = U.c.x;
    float3 bg = mix(float3(0.01, 0.025, 0.04), float3(0.02, 0.075, 0.075), smoothstep(-0.5, 0.6, p.y));
    bg += float3(0.02, 0.06, 0.04) * fbm(p * 2.5 + t * 0.02) * 0.6;
    float3 col = bg;
    for (int layer = 0; layer < 3; layer++) {
        float scale = 5.0 + 5.5 * float(layer);             // cells across the screen height
        float size = 0.0085 - 0.0025 * float(layer);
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
                float glow = exp(-dd * dd / (size * size)) + 0.16 * exp(-dd / (size * 5.0));
                float3 warm = mix(float3(1.0, 0.82, 0.30), float3(0.55, 1.0, 0.55), h.x);
                col += warm * glow * tw * (0.7 + pull * 1.6 + burst * 1.5) * (1.0 - 0.18 * float(layer));
            }
        }
    }
    col = hueRotate(col, U.c.y);
    return finish(col, in.uv, res, U.a.w);
}

// MARK: Spectrum: a soft colour wheel that turns toward the pointer and changes colour when you click

fragment float4 spectrum_frag(VOut in [[stage_in]], constant Uniforms& U [[buffer(0)]]) {
    float2 res = U.a.xy; float t = U.a.z; float aspect = res.x / res.y;
    float2 p = centered(in.uv, aspect);
    float2 m = centered(U.b.xy, aspect);
    float hover = U.c.x;
    // The bands lean with the pointer: its position turns them and slides their colours.
    float ang = t * 0.025 + (U.b.x - 0.5) * 1.1 - (U.b.y - 0.5) * 0.7;
    float2 dir = float2(cos(ang), sin(ang));
    float2 warp = float2(fbm(p * 1.3 + t * 0.03), fbm(p * 1.3 + 9.1 - t * 0.03)) - 0.5;
    float h = dot(p + warp * 0.55, dir) * 0.55 + t * 0.012 + hover * 0.05;
    float k = 0.5 + 0.5 * sin(h * 3.8);
    const float3 pink = float3(0.95, 0.30, 0.62), violet = float3(0.40, 0.22, 0.95), cyan = float3(0.12, 0.78, 0.95);
    float3 bands = k < 0.5 ? mix(pink, violet, smoothstep(0.0, 0.5, k)) : mix(violet, cyan, smoothstep(0.5, 1.0, k));
    float depth = smoothstep(-0.9, 0.9, dot(p, float2(-dir.y, dir.x)) + warp.x * 0.6);
    float3 col = mix(float3(0.03, 0.03, 0.10), bands, 0.30 + 0.55 * depth);
    col += bands * exp(-dot(p - m, p - m) / 0.06) * 0.22 * hover;
    for (int i = 0; i < 8; i++) {
        float4 k = U.clicks[i];
        if (k.w < 0.5) continue;
        float rr = length(p - centered(k.xy, aspect));
        col += float3(1.0) * exp(-pow((rr - k.z * 0.9) / 0.07, 2.0)) * exp(-k.z * 1.2) * 0.22;
    }
    col = hueRotate(col, U.c.y);
    return finish(col, in.uv, res, U.a.w);
}
"""#
}
