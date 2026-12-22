#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>
using namespace metal;

// Slides the skin above the eye down over it. eye = centre x, centre y, half width, height above centre.
static float2 lidWarp(float2 p, float4 eye, float below, float2 ex, float2 ey, float blink) {
    float2 d = p - eye.xy;
    float u = dot(d, ex), v = dot(d, ey);
    float s = u / max(eye.z * 1.12, 0.001);
    float k = 1.0 - s * s;
    if (k <= 0.0 || blink <= 0.0) return p;
    float top = -eye.w * k, bottom = below * k;
    float lid = mix(top, bottom, blink);
    float skin = max(0.8 * (eye.w + below) * k, 0.001);      // strip of lid that stretches
    float from = top - skin;
    if (v <= from || v >= lid) return p;
    float source = from + (v - from) * skin / (skin + lid - top);
    return p + ey * (source - v);
}

[[ stitchable ]] half4 talkingFace(float2 position, SwiftUI::Layer layer,
                                   float4 mouth,       // centre x, centre y, half width, lip sag
                                   float4 jaw,         // mouth to chin, jaw half width, mouth to nose, largest opening
                                   float4 eyeA, float4 eyeB,
                                   float2 eyeBelow,
                                   float3 pose) {      // opening 0…1, blink 0…1, roll
    float2 ex = float2(cos(pose.z), sin(pose.z));
    float2 ey = float2(-ex.y, ex.x);
    float2 p = lidWarp(position, eyeA, eyeBelow.x, ex, ey, pose.y);
    p = lidWarp(p, eyeB, eyeBelow.y, ex, ey, pose.y);

    float2 d = p - mouth.xy;
    float u = dot(d, ex), v = dot(d, ey);
    float s = u / mouth.z;
    float round = max(0.0, 1.0 - s * s);
    float line = mouth.w * round;                            // the closed-lip line is a curve
    v -= line;

    float A = pose.x * jaw.w;
    float e = sqrt(round);                                   // 0 at the corners, 1 in the middle
    float up = 0.18 * A * e, down = 0.82 * A * e;
    float gap = up + down;
    float source;

    if (v <= -up || (v < 0.0 && gap <= 0.0)) {               // upper lip, fades towards the nose
        source = v + up * (1.0 - smoothstep(0.0, jaw.z * 0.7, -v - up));
    } else {                                                 // lower lip, chin, neck
        float side = 1.0 - smoothstep(0.45 * jaw.y, jaw.y, abs(u));
        float drop = 0.82 * A * side;
        source = max(0.0, v - down);
        for (int i = 0; i < 5; i++) {                        // invert "destination = source + shift(source)"
            float t = source / jaw.x;
            float shift = mix(down, drop, smoothstep(0.0, 0.55, t)) * (1.0 - smoothstep(1.0, 1.9, t));
            source = max(0.0, v - shift);
        }
    }
    half4 skin = layer.sample(mouth.xy + ex * u + ey * (source + line));
    if (gap <= 0.0 || v <= -up || v >= down) return skin;

    // Between the lips: dark, upper teeth, tongue, shadow under the lip.
    float depth = (v + up) / gap;
    float o = pose.x;
    float3 c = mix(float3(0.20, 0.05, 0.06), float3(0.07, 0.015, 0.02), 0.8 * smoothstep(0.0, 0.5, depth));
    float teeth = (1.0 - smoothstep(0.24, 0.34, depth * gap / jaw.w)) * (1.0 - smoothstep(0.62, 0.85, abs(s))) * smoothstep(0.15, 0.4, o);
    c = mix(c, float3(0.86, 0.82, 0.77), 0.9 * teeth);
    float tongue = smoothstep(0.55, 0.95, depth) * (1.0 - smoothstep(0.4, 0.8, abs(s))) * smoothstep(0.25, 0.6, o);
    c = mix(c, float3(0.62, 0.25, 0.26), 0.8 * tongue);
    c = mix(c, float3(0.05, 0.01, 0.01), 0.6 * (1.0 - smoothstep(0.0, 0.12, depth)));

    float edge = min(v + up, down - v);                      // soft 1.5 pt border into the lip
    half4 lip = layer.sample(mouth.xy + ex * u + ey * (line + (depth > 0.5 ? 1.0 : -1.0)));
    return mix(lip, half4(half3(c), 1.0h), half(smoothstep(0.0, 1.5, edge)));
}
