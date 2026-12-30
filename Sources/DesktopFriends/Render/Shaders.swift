/// Metal shaders, compiled at launch with `makeLibrary(source:)` (the Command Line Tools have
/// no offline Metal compiler). Struct layouts must match `FrameUniforms` and `ShadowUniforms`
/// in StripRenderer.swift, and the vertex layout written by tools/convert_pet.py.
enum Shaders {
    static let source = """
    #include <metal_stdlib>
    using namespace metal;

    struct FrameUniforms {
        float4x4 viewProjection;
        float4 lightDirection;   // toward the key light
        float4 keyColor;
        float4 skyColor;
        float4 groundColor;
        float4 rim;              // rgb, w = falloff power
        float4 cameraForward;
        float4 specular;         // x = strength, y = power
    };

    struct VertexIn {
        float3 position [[attribute(0)]];
        float3 normal   [[attribute(1)]];
        float4 weights  [[attribute(2)]];
        ushort4 joints  [[attribute(3)]];
        ushort material [[attribute(4)]];
        float4 paint    [[attribute(5)]];   // painted color (sRGB, white = none), a = gloss
    };

    struct VertexOut {
        float4 position [[position]];
        float3 normal;
        float3 color;
        float gloss;     // 0 fur, 1 wet and shiny (eyes, nose)
        float dull;      // 1 inside the mouth: no edge light there
        float hair;      // 0 smooth, 1 long hair (only for the "Hair" material)
        float3 rest;     // position and normal in the standing pose, so hair sticks to the skin
        float3 restNormal;
        float face;      // 1 on a face whose hair fans out from the nose (the "Face" material)
        float3 fromNose; // rest position seen from the point the hair fans out from
    };

    float hash31(float3 p) {
        p = fract(p * 0.1031);
        p += dot(p, p.zyx + 31.32);
        return fract((p.x + p.y) * p.z);
    }

    float noise3(float3 p) {
        float3 i = floor(p), f = fract(p);
        f = f * f * (3.0 - 2.0 * f);
        return mix(mix(mix(hash31(i), hash31(i + float3(1, 0, 0)), f.x), mix(hash31(i + float3(0, 1, 0)), hash31(i + float3(1, 1, 0)), f.x), f.y),
                   mix(mix(hash31(i + float3(0, 0, 1)), hash31(i + float3(1, 0, 1)), f.x), mix(hash31(i + float3(0, 1, 1)), hash31(i + float3(1, 1, 1)), f.x), f.y), f.z);
    }

    // Long combed hair: noise stretched along the way the hair lies (`along`), 0...1. A slow
    // wave bends the strands.
    float hairStrands(float3 p, float3 along) {
        float3 side = normalize(cross(along, float3(0.13, 0.21, 0.97)));
        float3 other = cross(along, side);
        float wave = (noise3(p * 5.0) - 0.5) * 0.09;
        float3 q = float3(dot(p, along), dot(p, side) + wave, dot(p, other) + wave);
        return noise3(q * float3(7.0, 52.0, 52.0)) * 0.6 + noise3(q * float3(12.0, 118.0, 118.0) + 7.7) * 0.4;
    }

    // Short hair on a face: fans out from the nose, strands get wider further away, 0...1.
    float faceStrands(float3 d) {
        float r = length(d) + 1e-5;
        float3 way = d / r + (noise3(d * 22.0) - 0.5) * 0.10;
        float far = smoothstep(0.05, 0.14, r);
        return noise3(way * 17.0 + float3(0.0, r * 9.0, 0.0)) * (0.75 - 0.30 * far) + noise3(way * 41.0 + float3(r * 15.0, 0.0, 3.3)) * (0.25 + 0.30 * far);
    }

    // GPU skinning: blend up to four joint matrices per vertex.
    vertex VertexOut pet_vertex(VertexIn in [[stage_in]],
                                constant FrameUniforms &frame [[buffer(1)]],
                                constant float4x4 &model [[buffer(2)]],
                                constant float4x4 *palette [[buffer(3)]],
                                constant float4 *colors [[buffer(4)]],
                                constant float2 &depthSlice [[buffer(5)]],
                                constant float4 &faceCenter [[buffer(6)]]) {
        float4x4 skin = palette[in.joints.x] * in.weights.x
                      + palette[in.joints.y] * in.weights.y
                      + palette[in.joints.z] * in.weights.z
                      + palette[in.joints.w] * in.weights.w;
        float4 world = model * (skin * float4(in.position, 1.0));
        VertexOut out;
        out.position = frame.viewProjection * world;
        // Each pet gets its own slice of the depth range (orthographic, so w is 1). Pets never
        // cut through each other: one is always fully in front.
        out.position.z = out.position.z * depthSlice.x + depthSlice.y;
        out.normal = (model * (skin * float4(in.normal, 0.0))).xyz;
        float3 paint = in.paint.rgb * (in.paint.rgb * (in.paint.rgb * 0.305306011 + 0.682171111) + 0.012522878);
        out.color = colors[min(uint(in.material), 15u)].rgb * paint;
        bool hairy = in.material == 1 || in.material == 3;     // "Hair" and "Face": the paint's alpha is the hair length
        out.gloss = hairy ? 0.0 : in.paint.a;
        out.hair = hairy ? in.paint.a : 0.0;
        out.dull = in.material == 2 ? 1.0 : (hairy ? 0.6 : 0.0);     // fur shines less than smooth skin
        out.rest = in.position;
        out.restNormal = in.normal;
        out.face = in.material == 3 ? 1.0 : 0.0;
        out.fromNose = in.position - faceCenter.xyz;
        return out;
    }

    // Soft toy look: wrapped key light, sky and ground fill, a little rim and sheen.
    fragment float4 pet_fragment(VertexOut in [[stage_in]],
                                 constant FrameUniforms &frame [[buffer(1)]]) {
        float3 n = normalize(in.normal);
        float3 base = in.color;
        if (in.hair > 0.01) {
            float s = 0.0;
            if (in.face < 0.99) {
                // Down and back on the sides, straight back on top and under the belly.
                float top = smoothstep(0.45, 0.85, abs(normalize(in.restNormal).y));
                s = mix(hairStrands(in.rest, normalize(float3(-0.42, -0.90, 0.0))), hairStrands(in.rest, normalize(float3(-1.0, -0.12, 0.0))), top);
            }
            if (in.face > 0.01) { s = mix(s, faceStrands(in.fromNose), in.face); }
            float k = (s - 0.5) * in.hair;
            base *= 1.0 + k * 0.95;
            n = normalize(n + float3(0.0, 1.0, 0.0) * k * 0.55);   // tips catch the light
        }
        float3 l = normalize(frame.lightDirection.xyz);
        float3 v = -normalize(frame.cameraForward.xyz);
        float wrap = saturate(dot(n, l) * 0.5 + 0.5);
        float diffuse = wrap * wrap;
        float3 ambient = mix(frame.groundColor.rgb, frame.skyColor.rgb, saturate(n.y * 0.5 + 0.5));
        // Rim light on edges only, not on surfaces that face away (the inside of the mouth).
        float facing = dot(n, v);
        float rim = pow(1.0 - saturate(facing), frame.rim.w) * saturate((facing + 0.25) * 4.0) * (1.0 - in.dull);
        float3 h = normalize(l + v);
        float sheen = pow(saturate(dot(n, h)), frame.specular.y) * frame.specular.x;
        float3 color = base * (ambient + frame.keyColor.rgb * diffuse) + frame.rim.rgb * rim * (1.0 - 0.6 * in.gloss) + sheen * (1.0 - in.dull);
        color += pow(saturate(dot(n, h)), 90.0) * 0.5 * in.gloss;
        return float4(color, 1.0);
    }

    struct ShadowUniforms {
        float4x4 viewProjection;
        float4 center;   // xyz on the ground
        float4 size;     // x = half length, y = half depth, z = opacity
        float4 axis;     // x = cos(yaw), y = sin(yaw)
    };

    struct ShadowOut {
        float4 position [[position]];
        float2 uv;
    };

    // Soft oval under the pet, drawn as a 4 vertex strip on the ground plane.
    vertex ShadowOut shadow_vertex(uint vid [[vertex_id]],
                                   constant ShadowUniforms &s [[buffer(0)]]) {
        float2 corners[4] = { float2(-1, -1), float2(1, -1), float2(-1, 1), float2(1, 1) };
        float2 c = corners[vid];
        float2 local = float2(c.x * s.size.x, c.y * s.size.y);
        float3 offset = float3(local.x * s.axis.x + local.y * s.axis.y, 0.0, -local.x * s.axis.y + local.y * s.axis.x);
        ShadowOut out;
        out.position = s.viewProjection * float4(s.center.xyz + offset, 1.0);
        out.uv = c;
        return out;
    }

    fragment float4 shadow_fragment(ShadowOut in [[stage_in]],
                                    constant ShadowUniforms &s [[buffer(0)]]) {
        float a = s.size.z * (1.0 - smoothstep(0.15, 1.0, length(in.uv)));
        return float4(0.0, 0.0, 0.0, a);   // premultiplied
    }

    struct HeartUniforms {
        float4x4 viewProjection;
        float4 right;
        float4 up;
    };

    struct HeartInstance {
        float4 center;   // xyz, w = size in meters
        float4 color;    // linear rgb, a = opacity
    };

    struct HeartOut {
        float4 position [[position]];
        float2 uv;
        float4 color;
        float round;
    };

    // Little hearts that float up after petting: camera-facing quads, heart drawn by math.
    vertex HeartOut heart_vertex(uint vid [[vertex_id]], uint iid [[instance_id]],
                                 constant HeartUniforms &u [[buffer(0)]],
                                 constant HeartInstance *hearts [[buffer(1)]]) {
        float2 corners[4] = { float2(-1, -1), float2(1, -1), float2(-1, 1), float2(1, 1) };
        float2 c = corners[vid];
        HeartInstance h = hearts[iid];
        float3 p = h.center.xyz + (u.right.xyz * c.x + u.up.xyz * c.y) * h.center.w;
        HeartOut out;
        out.position = u.viewProjection * float4(p, 1.0);
        out.uv = c;
        out.color = h.color;
        out.round = h.color.a > 1.5 ? 1.0 : 0.0;   // alpha above 1 marks a ball or treat
        return out;
    }

    float dot2(float2 v) { return dot(v, v); }

    // Signed distance to a heart shape (Inigo Quilez), tip at (0, 0), top near y = 1.
    float heartDistance(float2 p) {
        p.x = abs(p.x);
        if (p.y + p.x > 1.0) { return sqrt(dot2(p - float2(0.25, 0.75))) - sqrt(2.0) / 4.0; }
        return sqrt(min(dot2(p - float2(0.0, 1.0)), dot2(p - 0.5 * max(p.x + p.y, 0.0)))) * sign(p.x - p.y);
    }

    fragment float4 heart_fragment(HeartOut in [[stage_in]]) {
        if (in.round > 0.5) {
            // A small shaded ball (also used for treats).
            float r = length(in.uv);
            float a = 1.0 - smoothstep(0.92, 1.0, r);
            float light = 0.65 + 0.45 * saturate(dot(normalize(float3(in.uv, sqrt(saturate(1.0 - r * r)))), normalize(float3(-0.4, 0.7, 0.6))));
            return float4(in.color.rgb * light * a, a);
        }
        float2 p = float2(in.uv.x * 0.72, in.uv.y * 0.62 + 0.45);
        float d = heartDistance(p);
        float shape = 1.0 - smoothstep(-0.02, 0.02, d);
        float shine = (1.0 - smoothstep(0.0, 0.14, length(p - float2(-0.22, 0.72)))) * 0.45;
        float a = shape * in.color.a;
        float3 rgb = mix(in.color.rgb, float3(1.0), shine);
        return float4(rgb * a, a);   // premultiplied
    }
    """
}
