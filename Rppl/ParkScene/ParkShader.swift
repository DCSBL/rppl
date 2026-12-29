/// Draws the ground of a park from its aerial photo: relief for the trees, water with ripples, sun glitter, cloud
/// shadow, snow and fog. `parkLens` then looks at it as through a tilt-shift lens: the park between the text is sharp,
/// everything above and below runs out of focus. Text zones are held dark enough for white text (4.5:1).
///
/// A string on purpose: compiled on the phone, so no build needs the separate Metal toolchain. `ParkUniforms`
/// fills `u.v`; keep the two in the same order. In pictures y goes down, in the park it goes north.
nonisolated enum ParkShader {
    static let source = """
    #include <metal_stdlib>
    using namespace metal;

    struct Uniforms { float4 v[14]; };

    vertex float4 parkVertex(uint id [[vertex_id]]) {
        return float4(id == 1 ? 3.0 : -1.0, id == 2 ? 3.0 : -1.0, 0.0, 1.0);
    }

    constexpr sampler smooth(filter::linear, mip_filter::linear, address::clamp_to_edge, max_anisotropy(8));
    // At the largest text sizes the header looks past the edge of the wide photo.
    constexpr sampler folded(filter::linear, mip_filter::linear, address::mirrored_repeat, max_anisotropy(8));

    static float hash(float2 p) { p = fract(p * float2(123.34, 456.21)); p += dot(p, p + 45.32); return fract(p.x * p.y); }
    static float noise(float2 p) {
        float2 i = floor(p), f = fract(p);
        f = f * f * (3.0 - 2.0 * f);
        return mix(mix(hash(i), hash(i + float2(1.0, 0.0)), f.x), mix(hash(i + float2(0.0, 1.0)), hash(i + float2(1.0, 1.0)), f.x), f.y);
    }
    static float fbm(float2 p) {
        float sum = 0.0, part = 0.5;
        for (int i = 0; i < 4; i++) { sum += part * noise(p); p = p * 2.03 + 17.1; part *= 0.5; }
        return sum / 0.94;
    }
    static float wave(float2 q, float time) {
        return noise(q * float2(0.30, 0.13) - float2(time * 0.9, 0.0)) * 0.55
            + noise(q * float2(0.12, 0.055) + float2(-time * 0.45, 7.0)) * 0.9
            + noise(q * float2(0.62, 0.33) - float2(time * 1.4, 3.0)) * 0.28;
    }
    static float luminance(float3 color) { return dot(color, float3(0.2126, 0.7152, 0.0722)); }

    fragment float4 parkFragment(float4 position [[position]],
                                 constant Uniforms &u [[buffer(0)]],
                                 texture2d<float> photo [[texture(0)]],
                                 texture2d<float> ground [[texture(1)]],
                                 texture2d<float> wide [[texture(2)]]) {
        float width = u.v[0].x, ratio = u.v[0].z, time = u.v[0].w;
        float focal = u.v[1].z, side = u.v[1].w;
        float3 eye = u.v[2].xyz, sun = u.v[6].xyz, glint = u.v[7].xyz, sunColor = u.v[8].xyz, zenith = u.v[9].xyz, low = u.v[10].xyz;
        float cloud = u.v[2].w, rain = u.v[3].w, snow = u.v[4].w, fog = u.v[5].w, seed = u.v[6].w, sunX = u.v[7].w, exposure = u.v[8].w;
        float flash = u.v[9].w, clear = u.v[12].z, headerBottom = u.v[12].x, footerTop = u.v[12].y;
        float2 wind = u.v[11].xy;
        float2 screen = position.xy / ratio, s = screen - u.v[1].xy;
        float3 d = normalize(u.v[3].xyz + u.v[4].xyz * (s.x / focal) - u.v[5].xyz * (s.y / focal));
        float t = -eye.z / d.z;
        float2 g = eye.xy + t * d.xy;
        // Behind the header the ground keeps the scale it has below it, so it never runs off to a horizon.
        float bend = headerBottom * 0.9;
        if (screen.y < bend) {
            float3 ahead = u.v[3].xyz + u.v[4].xyz * (s.x / focal);
            float3 d1 = ahead - u.v[5].xyz * ((bend - u.v[1].y) / focal), d2 = ahead - u.v[5].xyz * ((bend + 1.0 - u.v[1].y) / focal);
            float2 last = eye.xy - eye.z / d1.z * d1.xy;
            g = last + (last - (eye.xy - eye.z / d2.z * d2.xy)) * (bend - screen.y);
            d = normalize(d1);
            t = -eye.z / d.z;
        }

        // Walk down through trees and buildings, so they stand up and cover what is behind them.
        float2 flip = float2(1.0, -1.0);
        const float top = 30.0;
        float z = top, stride = 1.25;
        float2 p = g;
        // Open water further from the shore than anything that tall can stand in the way has nothing to walk through.
        float3 under = ground.sample(smooth, g * flip / side + 0.5, level(0.0)).rgb;
        if (under.r > 0.99 && under.b * 60.0 > top * length(d.xy) / max(-d.z, 0.01) + 3.0) {
            p = g + d.xy / d.z * stride;
            z = 0.0;
        } else {
            for (int i = 0; i < 24; i++) {
                p = g + d.xy / d.z * z;
                if (ground.sample(smooth, p * flip / side + 0.5, level(0.0)).g * top >= z) break;
                z -= stride;
            }
        }
        // Then find the edge of what was hit.
        for (int i = 0; i < 4 && z > 0.0; i++) {
            stride *= 0.5;
            float2 q = g + d.xy / d.z * (z + stride);
            if (ground.sample(smooth, q * flip / side + 0.5, level(0.0)).g * top >= z + stride) { z += stride; p = q; }
        }
        float2 uv = clamp(p * flip / side + 0.5, 0.001, 0.999);
        float3 albedo = pow(photo.sample(smooth, uv).rgb, float3(2.2));
        float3 m = ground.sample(smooth, uv).rgb;
        // The photo of the park lies in a coarse one of everything around it.
        float beyond = smoothstep(-40.0, -4.0, max(abs(p.x), abs(p.y)) - side / 2.0);
        if (beyond > 0.0) {
            float4 far = wide.sample(folded, p * flip / u.v[10].w + 0.5);
            albedo = mix(albedo, pow(far.rgb, float3(2.2)), beyond);
            m = mix(m, float3(far.a, 0.0, far.a), beyond);
        }
        float e = 1.6 / side;
        float hx = ground.sample(smooth, uv + float2(e, 0.0)).g - ground.sample(smooth, uv - float2(e, 0.0)).g;
        float hy = ground.sample(smooth, uv - float2(0.0, e)).g - ground.sample(smooth, uv + float2(0.0, e)).g;
        float3 n = normalize(float3(-hx * top / 3.2, -hy * top / 3.2, 1.0));
        float over = smoothstep(0.55, 1.0, cloud), grey = dot(albedo, float3(0.3, 0.59, 0.11));
        float shade = 1.0 - smoothstep(0.05, 0.3, cloud) * (1.0 - over) * 0.5 * smoothstep(0.50, 0.62, fbm(p / 150.0 + seed - wind * time * 0.012));

        // Land
        float lambert = clamp(dot(n, sun), 0.0, 1.0) / max(sun.z, 0.35);
        float3 light = sunColor * (1.0 - over * 0.85) * lambert * shade + mix(zenith, low, 0.5) * (0.55 + over * 0.9);
        // Most of the picture is all land or all water: the other half is not worked out there.
        float3 land = float3(0.0), water = float3(0.0);
        if (m.r < 0.999) {
            land = mix(albedo, float3(grey), 0.10 + 0.25 * over + 0.2 * rain) * light * 1.22 * (1.0 - 0.38 * rain);
            if (snow > 0.0) {
                float bare = smoothstep(0.35, 0.9, m.g) * (0.35 + 0.4 * noise(p * 0.9));
                float3 white = float3(0.86, 0.92, 1.0) * (0.46 + 0.75 * smoothstep(0.0, 0.35, grey))
                    * (0.62 + 0.5 * clamp(dot(n, normalize(float3(sun.xy, 0.55))) * 1.35, 0.0, 1.0)) * (0.9 + 0.2 * fbm(p / 14.0));
                land = mix(land * 0.55, white * light * 1.55, snow * (1.0 - clamp(bare * 1.1, 0.0, 0.85)));
            }
        }

        // Water
        if (m.r > 0.001) {
            float2 w = normalize(wind + float2(0.0001, 0.0001)), across = float2(-w.y, w.x);
            float2 q = float2(dot(p, w), dot(p, across));
            float force = length(wind);
            float gust = smoothstep(0.44, 0.72, fbm(float2(q.x / 70.0 - time * force * 0.012, q.y / 26.0) + seed));
            float height = (0.085 + 0.037 * min(force, 14.0)) * (0.75 + gust * (0.35 + 0.09 * min(force, 10.0)));
            float crest = wave(q, time);
            float2 slope = float2(wave(q + float2(1.0, 0.0), time) - crest, wave(q + float2(0.0, 1.0), time) - crest) * height * 5.2 / (1.0 + t / focal * 0.25);
            float3 wn = normalize(float3(-(slope.x * w + slope.y * across), 1.0));
            float3 deep = mix(float3(0.010, 0.062, 0.092), float3(0.022, 0.060, 0.082), over);
            float3 shallow = mix(float3(0.045, 0.190, 0.175), float3(0.05, 0.12, 0.12), over);
            float3 body = mix(deep, shallow, exp(-m.b * 60.0 / 11.0) * 0.75)
                * (sunColor * 0.5 * (1.0 - over * 0.7) * shade + mix(zenith, low, 0.5) * 1.3 + 0.12 * exposure) * 1.25 + albedo * light * 0.35;
            float3 view = -d;
            float mirror = 0.02 + 0.98 * pow(1.0 - clamp(dot(view, wn), 0.0, 1.0), 5.0);
            float3 bounce = reflect(d, wn);
            float3 sky = mix(low, zenith, smoothstep(0.1, 0.85, bounce.z));
            if (over > 0.0) sky *= 1.0 + over * (fbm(p / 90.0 + bounce.xy * 3.0 + seed) - 0.5) * 0.9;
            water = body * (0.86 + crest * 0.20) + sky * (mirror * 2.4 + 0.055 + 0.05 * (1.0 - over) * (1.0 - smoothstep(0.1, 0.5, sun.z)));
            float3 h = normalize(view + glint);
            float down = clamp((screen.y - headerBottom) / max(footerTop - headerBottom, 1.0), 0.0, 1.6);
            // The sun stays in the water of the park, not in what lies behind the header.
            float near = smoothstep(0.0, 0.22, down);
            float lobe = near * exp(-dot(h.xy / h.z, h.xy / h.z) / 0.12);
            // The glitter stands under the sun and widens toward the viewer.
            if (sunX > -9e4) lobe *= exp(-pow((screen.x - sunX) / (width * (0.05 + 0.12 * down)), 2.0)) * (1.15 - 0.45 * down);
            float sparkle = smoothstep(0.55, 0.80, noise(q * float2(0.85, 0.36) - float2(time * 0.8, 0.0)) * 0.55
                + noise(q * float2(1.7, 0.8) + float2(time * 0.5, 4.0)) * 0.45 + lobe * 0.10);
            water += sunColor * (lobe * lobe * 0.22 + sparkle * lobe * 0.62) * (1.0 - over) * shade * (1.0 - rain) * (1.0 - snow * 0.6);
            if (sunX > -9e4) {
                // Its reflection, broken up by the waves.
                float mirrored = near * exp(-pow((screen.x - sunX) / (width * (0.03 + 0.05 * down)), 2.0) - pow((down - 0.42) / 0.30, 2.0));
                water += sunColor * mirrored * (0.18 + 1.5 * smoothstep(0.42, 0.72, noise(q * float2(1.1, 0.4) - float2(time * 0.9, 0.0)))) * clear * shade;
            }
            water *= 1.0 - gust * 0.16 * min(1.0, force / 6.0);
            if (force > 3.0) {
                // White caps run with the wind, most of them in the gusts.
                float cap = noise(q * float2(1.1, 0.8) - float2(time * force * 0.09, 0.0)) * 0.6
                    + noise(q * float2(2.6, 1.9) - float2(time * force * 0.15, -3.0)) * 0.4 + gust * 0.25;
                cap = smoothstep(0.70, 0.92, cap) * smoothstep(3.0, 9.0, force) * (1.0 - over * 0.5);
                water = mix(water, float3(0.80, 0.89, 0.93) * min(light, float3(1.0)), cap * 0.4);
            }
            if (rain > 0.0) {
                for (int k = 0; k < 2; k++) {
                    float cell = k == 0 ? 8.0 : 13.0;
                    float2 at = p / cell + float(k) * 5.3, id = floor(at);
                    float age = fract(time * 0.9 + hash(id));
                    float r = length(fract(at) - (float2(hash(id + 3.0), hash(id + 8.0)) * 0.4 + 0.3)) * cell;
                    float ring = (1.0 - smoothstep(0.0, 0.9, abs(r - age * 3.4))) * (1.0 - age);
                    water += ring * step(hash(id + floor(time * 0.9 + hash(id))), 0.10 + rain * 0.22) * low * 0.40;
                }
            }
        }
        float3 color = mix(land, water, m.r);

        // Wet air takes the colour out of what is far away.
        float3 mist = mix(mix(zenith, low, 0.25), low, over * 0.6) * 0.5 + sunColor * 0.05 * (1.0 - over);
        color = mix(color, mist, smoothstep(eye.z * 1.15, eye.z * 3.0, t) * 0.3 * rain + 0.05 * over);
        if (fog > 0.0) {
            // As from a smoke machine: wisps creep low over the ground with the wind, looked through from the top down.
            float3 lit = low * 0.55 + sunColor * 0.45;
            float3 smoke = mix(lit, dot(lit, float3(0.333)) * float3(0.93, 1.0, 1.08), 0.75);
            float2 w = normalize(wind + float2(0.8, 0.4)), across = float2(-w.y, w.x);
            float creep = (1.2 + length(wind) * 0.35) * time;
            float2 slow = g / 80.0 + seed - w * creep / 160.0;
            float2 curl = float2(fbm(slow), fbm(slow + 31.0)) - 0.5;
            // Thinner behind text, where it would only be blotches.
            float open = smoothstep(headerBottom * 0.55, headerBottom * 1.1, screen.y) * (1.0 - 0.65 * smoothstep(footerTop - 20.0, footerTop + 60.0, screen.y));
            float strength = (0.05 + 0.16 * fog) * mix(0.3, 1.0, open);
            for (int i = 0; i < 4; i++) {
                float height = 14.0 - 3.6 * float(i);
                float2 at = g + d.xy / d.z * height;
                float2 q = float2(dot(at, w) - creep * (1.0 + 0.1 * float(i)), dot(at, across)) / float2(64.0, 30.0);
                float roll = fbm(q + curl * 2.4 + float2(seed, time * 0.012 + float(i) * 0.3));
                float edge = 0.56 - 0.34 * fog;
                // Trees come up out of it.
                float part = smoothstep(edge, edge + 0.55, roll) * strength * smoothstep(-5.0, 3.0, height - z);
                // Full wisps catch the light, their folds stay dark.
                color = mix(color, smoke * (0.5 + 1.1 * smoothstep(edge + 0.05, edge + 0.55, roll)), part);
            }
        }
        color += flash * float3(0.55, 0.55, 0.8) * (color * 2.2 + 0.05);
        color *= exposure * 1.2;
        color = color * (1.0 + color / 9.0) / (1.0 + color * 0.42);
        color = max(mix(float3(dot(color, float3(0.3, 0.59, 0.11))), color, 1.18), float3(0.0));
        color = mix(color, color * color * (3.0 - 2.0 * min(color, float3(1.0))), 0.18);
        return float4(min(color, float3(1.0)), 1.0);
    }

    // Out of focus the further from the park, in points: a disc of light for every point.
    static float lensRadius(float2 screen, constant Uniforms &u) {
        float tall = u.v[0].y, headerBottom = u.v[12].x, footerTop = u.v[12].y, band = footerTop - headerBottom;
        float above = smoothstep(0.0, 1.0, (headerBottom + band * 0.22 - screen.y) / (headerBottom * 0.75));
        float below = smoothstep(0.0, 1.0, (screen.y - footerTop + band * 0.08) / max((tall - footerTop) * 0.8, 40.0));
        return max(11.0 * max(above, below * 0.75), 6.0 * smoothstep(-20.0, 20.0, screen.y - u.v[12].w));
    }

    static float3 lensLight(texture2d<float> scene, float2 screen, float radius, constant Uniforms &u) {
        float2 size = u.v[0].xy;
        float ratio = u.v[0].z;
        // Most of the park is sharp: one look is enough there.
        int looks = radius < 0.3 ? 1 : radius < 4.0 ? 16 : 40;
        float3 color = float3(0.0);
        float total = 0.0;
        for (int i = 0; i < looks; i++) {
            float2 at = screen + radius * sqrt((float(i) + 0.5) / float(looks)) * float2(cos(float(i) * 2.39996), sin(float(i) * 2.39996));
            float3 light = scene.sample(smooth, at / size, level(log2(1.0 + radius * ratio * (looks == 40 ? 0.16 : 0.25)))).rgb;
            // Bright points win, as in a real lens.
            float weight = 1.0 + 3.0 * smoothstep(0.5, 1.0, luminance(light));
            color += light * weight;
            total += weight;
        }
        return color / total;
    }

    // What is well out of focus, at one pixel a point: it has no detail that needs more, and `parkLens` only has to
    // look it up. Sharper parts stay empty.
    fragment float4 parkBlur(float4 position [[position]],
                             constant Uniforms &u [[buffer(0)]],
                             texture2d<float> scene [[texture(0)]]) {
        float radius = lensRadius(position.xy, u);
        if (radius < 1.0) return float4(0.0);
        return float4(lensLight(scene, position.xy, radius, u), 1.0);
    }

    // The tilt-shift lens, and what white text needs. Tiles start at `u.v[12].w`; `u.v[11].w` dims all of it.
    fragment float4 parkLens(float4 position [[position]],
                             constant Uniforms &u [[buffer(0)]],
                             texture2d<float> scene [[texture(0)]],
                             texture2d<float> soft [[texture(1)]]) {
        float width = u.v[0].x, tall = u.v[0].y, headerBottom = u.v[12].x, footerTop = u.v[12].y;
        float2 screen = position.xy / u.v[11].z, size = float2(width, tall);
        float band = footerTop - headerBottom;

        float radius = lensRadius(screen, u);
        float3 color;
        if (radius < 2.0) {
            color = lensLight(scene, screen, radius, u);
        } else {
            color = soft.sample(smooth, screen / size, level(0.0)).rgb;
            if (radius < 3.0) color = mix(lensLight(scene, screen, radius, u), color, radius - 2.0);
        }
        color = max(mix(float3(luminance(color)), color, 1.22), float3(0.0));

        // White text needs 4.5:1 above and below the park: there luminance bends toward 0.17 and never reaches it.
        // From there the limit rises over half the park, so the open part has no edges. At the
        // largest text sizes the open part is a mere strip, which would glow.
        float middle = band * 0.5;
        float open = smoothstep(0.0, middle, screen.y - headerBottom) * smoothstep(0.0, middle, footerTop - screen.y)
            * smoothstep(20.0, 70.0, middle);
        // Turned down first, which keeps the contrast that bending would take out.
        float light = smoothstep(0.0, middle, screen.y - headerBottom) * smoothstep(-40.0, middle * 0.6, footerTop - screen.y);
        color = min(color * mix(0.42, 1.0, max(open, light)), float3(1.0));
        color /= 1.0 + luminance(color) / (0.17 * pow(14.0, open));
        // Behind the header the park fades into the colour of the sky, dark enough for white text, with the sun in it.
        float haze = u.v[13].w;
        if (haze > 0.0) {
            float2 sun = u.v[13].xy;
            float up = 1.0 - smoothstep(headerBottom * 0.25, headerBottom * 1.02, screen.y + (fbm(screen / 90.0 + u.v[6].w) - 0.5) * 70.0);
            float3 air = mix(u.v[10].xyz, u.v[9].xyz, 0.45 + 0.55 * up);
            color = mix(color, air * min(1.0, 0.14 / max(luminance(air), 0.001)), up * 0.92 * haze);
            float away = length(screen - sun);
            float3 warm = u.v[8].xyz / max(max(u.v[8].x, u.v[8].y), 0.001);
            color += warm * (0.12 * exp(-away / 30.0) + 0.03 * exp(-away / 110.0)) * haze;
            color *= min(1.0, 0.172 * pow(14.0, open) / max(luminance(color), 0.001));
            // Only the disc and its rim, where no text comes, are brighter than that.
            color += warm * 0.3 * exp(-max(away - 16.0, 0.0) / 4.0) * u.v[13].z;
            color = mix(color, mix(warm, float3(1.0), 0.6), u.v[13].z * (1.0 - smoothstep(15.0, 17.0, away)));
        }
        // sRGB, with a little noise against banding.
        float3 coded = mix(1.055 * pow(color, float3(1.0 / 2.4)) - 0.055, color * 12.92, step(color, float3(0.0031308)));
        return float4(coded * (1.0 - u.v[11].w) + (hash(position.xy) - 0.5) / 200.0, 1.0);
    }

    // `ParkDrawing`: lines and dots, softened by what `parkLens` does to the ground.
    struct Stroke { float4 position [[position]]; float2 from; float4 color; float2 shape; };

    vertex Stroke parkStroke(uint id [[vertex_id]], constant float4 *corners [[buffer(0)]], constant Uniforms &u [[buffer(1)]]) {
        float4 place = corners[id * 3];
        Stroke out;
        out.position = float4(place.x / u.v[0].x * 2.0 - 1.0, 1.0 - place.y / u.v[0].y * 2.0, 0.0, 1.0);
        out.from = place.zw;
        out.color = corners[id * 3 + 1];
        out.shape = corners[id * 3 + 2].xy;
        return out;
    }

    fragment float4 parkStrokeColor(Stroke in [[stage_in]], constant Uniforms &u [[buffer(0)]]) {
        float soft = max(in.shape.y, 0.5 / u.v[11].z);
        float cover = clamp((in.shape.x + soft - length(in.from)) / (2.0 * soft), 0.0, 1.0);
        // A thin line does not get wider by being out of focus, but fainter.
        cover = mix(cover, cover * cover * (3.0 - 2.0 * cover), step(1.0, in.shape.y)) * min(1.0, (in.shape.x + 0.5) / soft + 0.15);
        float alpha = in.color.a * cover;
        return float4(in.color.rgb * alpha * (1.0 - u.v[11].w), alpha);
    }
    """
}
