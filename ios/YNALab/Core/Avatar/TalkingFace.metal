#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>
using namespace metal;

// A still picture of a face that opens its mouth and blinks. For every point of the screen the shader finds
// where to read the picture; only the inside of the mouth is painted. All lengths are in points.

/// Slides the skin above an eye down over it. eye: centre x and y, half width, height above the centre.
/// Returns where to read, and in z how much the lashes and the lid darken the point.
static float3 lidWarp(float2 p, float4 eye, float below, float2 ex, float2 ey, float blink) {
    float2 d = p - eye.xy;
    float u = dot(d, ex), v = dot(d, ey);
    float s = u / max(eye.z * 1.12, 0.001);
    float k = 1.0 - s * s;
    if (k <= 0.0 || blink <= 0.0) return float3(p, 0.0);
    float top = -eye.w * k, bottom = below * k;
    float lid = mix(top, bottom, blink);
    float skin = max(0.8 * (eye.w + below) * k, 0.001);      // the strip that stretches
    float from = top - skin;
    if (v <= from) return float3(p, 0.0);
    float lash = 0.0;
    if (v <= lid + 0.1 * eye.w) {
        lash = exp(-abs(v - lid) / max(0.16 * eye.w, 0.4)) * smoothstep(0.25, 0.8, blink) * sqrt(k);
    }
    if (v >= lid) return float3(p, 0.62 * lash);
    float source = from + (v - from) * skin / (skin + lid - top);
    float shade = 0.12 * smoothstep(top - 0.2 * skin, lid, v) * blink;
    return float3(p + ey * (source - v), shade + 0.62 * lash);
}

/// mouth: centre x and y, half width, how much the line of the lips dips in the middle
/// jaw: from the mouth to the chin, half width of the jaw, from the mouth to the nose, largest opening
/// pose: opening 0…1, eyelids 0…1, inclination of the head, shape of the mouth from wide (-1) to round (1)
/// light: colour of the light on the face, so that teeth never glow in a dark photo
[[ stitchable ]] half4 talkingFace(float2 position, SwiftUI::Layer layer, float4 mouth, float4 jaw,
                                   float4 eyeA, float4 eyeB, float2 eyesBelow, float4 pose, float3 light) {
    float2 ex = float2(cos(pose.z), sin(pose.z));
    float2 ey = float2(-ex.y, ex.x);
    float3 lids = lidWarp(position, eyeA, eyesBelow.x, ex, ey, pose.y);
    float shade = lids.z;
    lids = lidWarp(lids.xy, eyeB, eyesBelow.y, ex, ey, pose.y);
    shade = clamp(shade + lids.z, 0.0, 1.0);

    float2 d = lids.xy - mouth.xy;
    float u = dot(d, ex), v = dot(d, ey);
    float open = pose.x, half_ = mouth.z, chin = jaw.x, largest = jaw.w;
    // Rounder or wider: the corners of the lips move a little.
    float2 away = float2(u / (1.7 * half_), v / (0.8 * chin));
    float near = exp(-dot(away, away));
    u *= 1.0 - 0.10 * pose.w * open * near;

    float q = u / half_;
    float line = mouth.w * max(0.0, 1.0 - q * q);            // closed lips are a curve, not a straight cut
    v -= line;
    float w = u / (half_ * 0.93);                            // the corners stay shut
    float arch = pow(max(0.0, 1.0 - w * w), 0.62) * (1.0 - 0.12 * pose.w);
    float A = open * largest;
    float up = 0.16 * A * arch, down = 0.84 * A * arch;
    float gap = up + down;

    float source;
    bool upper = v <= -up || (v < 0.0 && gap <= 0.0);
    if (upper) {                                             // the upper lip rises a little, less towards the nose
        source = v + up * (1.0 - smoothstep(0.0, jaw.z * 0.75, -v - up));
    } else {                                                 // lower lip, chin and a little of the neck go down
        float side = 1.0 - smoothstep(0.70 * jaw.y, 1.30 * jaw.y, abs(u));
        float drop = 0.84 * A * side;
        source = max(0.0, v - down);
        for (int i = 0; i < 6; i++) {                        // inverts "destination = source + shift(source)"
            float t = source / chin;
            float shift = mix(down, drop, smoothstep(0.0, 0.55, t)) * (1.0 - smoothstep(0.95, 1.6, t));
            source = max(0.0, v - shift);
        }
    }
    float2 from = mouth.xy + ex * u + ey * (source + line);
    half4 skin = layer.sample(from);
    skin.rgb *= half(1.0 - shade);
    if (gap <= 0.0) return skin;

    float soft = max(0.8, half_ * 0.045);                    // width of the soft border of the lips
    bool inside = v > -up && v < down;
    if (!inside) {                                           // the lips turn dark where they fold inwards
        float fold = max(upper ? -v - up : v - down, 0.0);
        skin.rgb *= half(1.0 - 0.28 * exp(-fold / soft) * smoothstep(0.0, 0.12 * largest, gap));
        return skin;
    }

    float below = v + up;                                    // points under the upper lip
    float depth = below / gap;
    float k = abs(q);
    float side = clamp(k / 0.8, 0.0, 1.0);
    float3 c = mix(float3(0.17, 0.045, 0.05), float3(0.055, 0.012, 0.016), smoothstep(0.0, 0.55, depth));
    float edge = 0.34 * largest * (1.0 - 0.45 * side * side);
    float fine = max(0.6, half_ * 0.03);
    float teeth = (1.0 - smoothstep(edge - fine, edge + fine, below)) * (1.0 - smoothstep(0.52, 0.80, k))
        * smoothstep(0.12 * largest, 0.34 * largest, gap);
    float3 enamel = float3(0.93, 0.89, 0.84) * (1.0 - 0.45 * side * side) * (0.55 + 0.45 * smoothstep(0.0, 0.16 * largest, below));
    c = mix(c, enamel, 0.92 * teeth);
    float tongue = smoothstep(0.58, 0.98, depth) * (1.0 - smoothstep(0.35, 0.75, k)) * smoothstep(0.35, 0.75, open);
    c = mix(c, float3(0.50, 0.19, 0.19), 0.75 * tongue);
    c *= 1.0 - 0.55 * (1.0 - smoothstep(0.0, 0.10 * largest, below));   // shadow of the upper lip
    c *= light;
    half cover = half(smoothstep(0.0, soft, min(v + up, down - v)));
    return half4(mix(skin.rgb, half3(c) * skin.a, cover), skin.a);
}
