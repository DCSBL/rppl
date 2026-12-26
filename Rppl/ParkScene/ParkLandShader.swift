/// Draws a lake with grass, trees and fields for a park without an aerial photo: the same three pictures
/// `scripts/park-photos.py` makes of a real one, so `ParkShader` needs no second way of working. Made up, except that
/// the water lies around the real cable or lap. The same place always gets the same land.
///
/// Compiled after `ParkShader`, whose `hash`, `noise` and `fbm` it uses. `ParkRenderer.land` fills `v`.
nonisolated enum ParkLandShader {
    static let source = """

    // Metres to the waterline; negative in the water.
    static float landShore(float2 p, constant float4 *v) {
        int count = int(v[0].w);
        float best = 1.0e6;
        bool inside = false;
        for (int i = 0; i < count; i++) {
            float2 a = v[2 + i].xy, b = v[2 + (i + 1) % count].xy, e = b - a, w = p - a;
            best = min(best, length(w - e * clamp(dot(w, e) / max(dot(e, e), 0.01), 0.0, 1.0)));
            if ((a.y > p.y) != (b.y > p.y) && p.x < a.x + e.x * (p.y - a.y) / e.y) inside = !inside;
        }
        return (inside ? 0.0 : best) - 26.0 - 80.0 * fbm(p / 150.0 + v[1].xy);
    }

    // Height in metres and a tint of its own for the tree over this spot; 0 without one.
    static float2 landTree(float2 p, constant float4 *v) {
        const float cell = 6.5;
        float2 home = floor(p / cell), found = float2(0.0);
        for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++) {
            float2 id = home + float2(float(x), float(y)), key = id * 0.37 + v[1].xy;
            float2 c = (id + 0.15 + 0.7 * float2(hash(key), hash(key + 5.3))) * cell;
            float radius = 2.6 + 3.0 * hash(key + 9.1), d = length(p - c) / radius;
            if (d >= 1.0) continue;
            float wood = smoothstep(0.5, 0.64, fbm(c / 120.0 + v[1].xy + 9.0)) * 0.9 + 0.03;
            if (hash(key + 2.7) > wood || max(abs(c.x), abs(c.y)) > 435.0) continue;
            float height = radius * (1.1 + sqrt(1.0 - d * d));
            if (height > found.x && landShore(c, v) > 11.0 + 12.0 * hash(key + 7.9)) found = float2(height, hash(key + 4.4));
        }
        return found;
    }

    static float3 landColor(float2 p, float shore, float2 tree, constant float4 *v) {
        float2 seed = v[1].xy;
        float fine = noise(p * 0.9 + seed);
        float3 color = mix(float3(0.33, 0.40, 0.23), float3(0.47, 0.50, 0.33), smoothstep(0.3, 0.75, fbm(p / 95.0 + seed + 3.0)));
        color = mix(color, float3(0.26, 0.34, 0.20), 0.5 * smoothstep(0.5, 0.8, fbm(p / 14.0 + seed)));
        color *= 0.94 + 0.12 * fine;
        // A beach here and there, and a path around the water.
        float beach = smoothstep(0.45, 0.65, noise(p / 150.0 + seed + 6.0));
        color = mix(color, float3(0.70, 0.65, 0.53), 0.85 * (1.0 - smoothstep(1.0, 3.0 + 9.0 * beach, shore)));
        float path = abs(shore - 8.0 - 4.0 * noise(p / 60.0 + seed));
        color = mix(color, float3(0.63, 0.60, 0.53), 0.8 * (1.0 - smoothstep(1.0, 2.0, path)));
        if (tree.x > 0.0) {
            color = mix(float3(0.17, 0.26, 0.14), float3(0.31, 0.38, 0.20), tree.y) * (0.55 + 0.07 * tree.x) * (0.85 + 0.3 * fine);
        }
        float3 water = mix(float3(0.28, 0.41, 0.39), float3(0.10, 0.23, 0.30), smoothstep(0.0, 26.0, -shore));
        return mix(water, color, smoothstep(-0.4, 0.4, shore));
    }

    // The land far away, which is only seen out of focus: fields, woods and other lakes. Water in the alpha.
    static float4 landAround(float2 p, constant float4 *v) {
        const float cell = 260.0;
        float2 seed = v[1].xy, q = p / cell + 0.35 * float2(fbm(p / 300.0 + seed), fbm(p / 300.0 + seed + 8.0)), home = floor(q);
        float nearest = 9.0, second = 9.0, field = 0.0;
        for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++) {
            float2 id = home + float2(float(x), float(y)), key = id * 0.37 + seed;
            float d = length(q - id - float2(hash(key), hash(key + 5.3)));
            if (d < nearest) { second = nearest; nearest = d; field = hash(key + 3.1); } else { second = min(second, d); }
        }
        float3 color = mix(float3(0.29, 0.36, 0.21), float3(0.46, 0.47, 0.32), fract(field * 7.0));
        color = mix(color, float3(0.52, 0.49, 0.38), smoothstep(0.7, 0.75, field)) * (0.94 + 0.12 * noise(p / 12.0));
        color = mix(color, float3(0.20, 0.28, 0.16), 0.8 * (1.0 - smoothstep(0.02, 0.07, second - nearest)));
        color = mix(color, float3(0.17, 0.25, 0.14), smoothstep(0.56, 0.6, fbm(p / 420.0 + seed + 20.0)));
        float away = max(abs(p.x), abs(p.y));
        float lake = smoothstep(0.69, 0.71, fbm(p / 560.0 + seed + 40.0)) * smoothstep(450.0, 620.0, away);
        return float4(mix(color, float3(0.12, 0.27, 0.33), lake), lake);
    }

    fragment float4 parkLand(float4 position [[position]], constant float4 *v [[buffer(0)]]) {
        float2 p = (position.xy / v[0].x - 0.5) * float2(1.0, -1.0) * v[0].y;
        int kind = int(v[0].z);
        float4 far = kind == 2 ? landAround(p, v) : float4(0.0);
        float home = kind == 2 ? 1.0 - smoothstep(385.0, 450.0, max(abs(p.x), abs(p.y))) : 1.0;
        if (home <= 0.0) return far;
        float shore = landShore(p, v), wet = 1.0 - smoothstep(-0.4, 0.4, shore);
        float2 tree = landTree(p, v);
        if (kind == 1) return float4(wet, tree.x / 30.0, clamp(-shore / 60.0, 0.0, 1.0), 1.0);
        float3 color = landColor(p, shore, tree, v);
        // Shade on the ground beside a tree, away from the south east.
        if (tree.x <= 0.0 && shore > 0.0 && landTree(p + float2(3.0, -3.0), v).x > 0.0) color *= 0.65;
        return mix(far, float4(color, kind == 2 ? wet : 1.0), home);
    }
    """
}
