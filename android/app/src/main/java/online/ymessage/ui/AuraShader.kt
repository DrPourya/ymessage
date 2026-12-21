package online.ymessage.ui

import android.graphics.RuntimeShader
import android.os.Build
import android.annotation.TargetApi
import kotlin.math.min
import kotlin.math.sin

/** The plsV light in AGSL (Android 13+), fed from an [AuraEngine]. [light] = the day palette: colour tints a pale page. */
@TargetApi(Build.VERSION_CODES.TIRAMISU)
internal class AuraShader(private val bg: FloatArray, private val light: Boolean) {
    val shader = RuntimeShader(AGSL)

    fun update(engine: AuraEngine, w: Float, h: Float, cx: Float, cy: Float, scale: Float, rim: VoiceRim?) = shader.apply {
        val c = engine.cur
        val fx = engine.fx
        setFloatUniform("uRes", w, h)
        setFloatUniform("uScale", scale)
        setFloatUniform("uCenter", cx, h - cy)
        setFloatUniform("uT", engine.t)
        setFloatUniform("uBp", engine.bp)
        setFloatUniform("uA", c.a[0], c.a[1], c.a[2])
        setFloatUniform("uB", c.b[0], c.b[1], c.b[2])
        setFloatUniform("uC", c.c[0], c.c[1], c.c[2])
        setFloatUniform("uBg", bg[0], bg[1], bg[2])
        setFloatUniform("uLight", if (light) 1f else 0f)
        setFloatUniform("uEnergy", c.energy * fx.energy)
        setFloatUniform("uRadius", c.radius)
        setFloatUniform("uTurb", c.turb)
        setFloatUniform("uBreath", c.breath)
        setFloatUniform("uRing", c.ring)
        setFloatUniform("uMerge", min(1f, c.merge))
        setFloatUniform("uWave", fx.wave)
        setFloatUniform("uWaveA", fx.waveA)
        setFloatUniform("uLift", fx.lift)
        setFloatUniform("uFlick", c.flick)
        setFloatUniform("uDim", c.dim)
        rim(rim, engine.t)
    }

    private fun RuntimeShader.rim(rim: VoiceRim?, t: Float) {
        setFloatUniform("uStyle", rim?.style?.ordinal?.toFloat() ?: -1f)
        if (rim == null) return
        setFloatUniform("uFar", rim.far)
        setFloatUniform("uNear", rim.near)
        // Each voice in its own blue, drifting slowly: the other party sky to cyan, the client blue to violet.
        val a = .5f + .5f * sin(t * .21f)
        val b = .5f + .5f * sin(t * .17f + 2f)
        setFloatUniform("uFarCol", .2f - .05f * a, .6f + .25f * a, 1f)
        setFloatUniform("uNearCol", .3f + .3f * b, .45f - .1f * b, 1f)
        // Plain float4s, not uniform arrays: arrays do not compile on every GPU's AGSL.
        for (i in 0 until 8) {
            val k = i * 4
            setFloatUniform("uBand$i", rim.bands[k], rim.bands[k + 1], rim.bands[k + 2], rim.bands[k + 3])
            setFloatUniform("uRip$i", rim.ripples[k], rim.ripples[k + 1], rim.ripples[k + 2], rim.ripples[k + 3])
        }
    }
}

// The plsV prototype's shader: y flipped (Android draws top-down), pow(x, 2) written as x * x because pow is undefined
// for a negative base, the light centred on the anchor view. The day palette multiplies the colour into the page
// instead of adding light to black.
private const val AGSL = """
uniform float2 uRes;
uniform float uScale;
uniform float2 uCenter;
uniform float uT;
uniform float uBp;
uniform float3 uA;
uniform float3 uB;
uniform float3 uC;
uniform float3 uBg;
uniform float uLight;
uniform float uEnergy;
uniform float uRadius;
uniform float uTurb;
uniform float uBreath;
uniform float uRing;
uniform float uMerge;
uniform float uWave;
uniform float uWaveA;
uniform float uLift;
uniform float uFlick;
uniform float uDim;
uniform float uStyle;
uniform float uFar;
uniform float uNear;
uniform float3 uFarCol;
uniform float3 uNearCol;
uniform float4 uBand0;
uniform float4 uBand1;
uniform float4 uBand2;
uniform float4 uBand3;
uniform float4 uBand4;
uniform float4 uBand5;
uniform float4 uBand6;
uniform float4 uBand7;
uniform float4 uRip0;
uniform float4 uRip1;
uniform float4 uRip2;
uniform float4 uRip3;
uniform float4 uRip4;
uniform float4 uRip5;
uniform float4 uRip6;
uniform float4 uRip7;

float h(float2 p) { return fract(sin(dot(p, float2(127.1, 311.7))) * 43758.5453); }
float n(float2 p) {
    float2 i = floor(p);
    float2 f = fract(p);
    f = f * f * (3.0 - 2.0 * f);
    return mix(mix(h(i), h(i + float2(1.0, 0.0)), f.x), mix(h(i + float2(0.0, 1.0)), h(i + float2(1.0, 1.0)), f.x), f.y);
}
float waveRing(float2 p, float radius, float alpha, float lift, float t) {
    float2 v = p - float2(0.0, lift);
    float a = atan(v.y, v.x);
    float dw = length(v) - radius * (1.0 + 0.018 * sin(a * 5.0 + t * 2.0));
    float open = smoothstep(-0.95, 0.35, sin(a));
    return exp(-dw * dw / 0.0011) * alpha * (0.25 + 0.75 * open);
}
float fbm(float2 p) {
    float v = 0.0;
    float a = 0.5;
    for (int i = 0; i < 3; i++) { v += a * n(p); p = p * 2.03 + 17.0; a *= 0.5; }
    return v;
}

// The voices on Willy's rim (the owner's three designs): R the rim's radius, L the distance from the centre, a the angle
// from the top (far side) or the bottom (near side).
float arc(float L, float a, float lvl, float R) {
    float mask = 1.0 - smoothstep(0.0, 0.45 + 1.1 * lvl, a);
    float d = L - (R + 0.02 * lvl);
    float w = 0.01 + 0.028 * lvl;
    return (exp(-d * d / (w * w)) * 1.3 + exp(-d * d / (w * w * 16.0)) * 0.35) * mask * lvl;
}
float tent(float x, float c) { return max(0.0, 1.0 - abs(x - c)); }
float quad(float4 b, float x, float c) { return tent(x, c) * b.x + tent(x, c + 1.0) * b.y + tent(x, c + 2.0) * b.z + tent(x, c + 3.0) * b.w; }
float band(float x, float off) {
    return quad(uBand0, x, -off) + quad(uBand1, x, 4.0 - off) + quad(uBand2, x, 8.0 - off) + quad(uBand3, x, 12.0 - off)
        + quad(uBand4, x, 16.0 - off) + quad(uBand5, x, 20.0 - off) + quad(uBand6, x, 24.0 - off) + quad(uBand7, x, 28.0 - off);
}
float3 ripple(float4 s, float L, float aT, float aB, float R) {
    if (s.y < 0.003) return float3(0.0);
    float bottom = step(0.5, s.w);
    float a = mix(aT, aB, bottom);
    float mask = 1.0 - smoothstep(0.0, 0.8 + 0.5 * s.z, a);
    float dd = L - (R + s.x);
    return mix(uFarCol, uNearCol, bottom) * exp(-dd * dd / (0.0002 + 0.0018 * s.z)) * s.y * mask;
}
float3 voices(float2 p, float R) {
    float L = length(p);
    float aT = acos(clamp(p.y / max(L, 0.0001), -1.0, 1.0));
    float aB = 3.14159 - aT;
    if (uStyle < 0.5) return uFarCol * arc(L, aT, uFar, R) + uNearCol * arc(L, aB, uNear, R);
    if (uStyle < 1.5) {
        float th = atan(p.y, p.x);
        float cell = 6.28318 / 72.0;
        float local = fract((th + 3.14159) / cell) - 0.5;
        float bar = 1.0 - smoothstep(0.16, 0.34, abs(local));
        float thc = (floor((th + 3.14159) / cell) + 0.5) * cell - 3.14159;
        float at = acos(clamp(sin(thc), -1.0, 1.0));
        float top = step(at, 1.5708);
        float a = mix(3.14159 - at, at, top);
        float mask = 1.0 - smoothstep(1.05, 1.45, a);
        float b = mix(band(a / 1.45 * 15.0, 16.0), band(a / 1.45 * 15.0, 0.0), top);
        float lb = 0.01 + 0.16 * b;
        float s = smoothstep(R - 0.006, R + 0.002, L) * (1.0 - smoothstep(R + lb - 0.006, R + lb + 0.004, L));
        float g = (s * bar * min(1.0, b * 2.2) * 1.2 + exp(-(L - R) * (L - R) / 0.0018) * b * 0.45) * mask;
        return mix(uNearCol, uFarCol, top) * g;
    }
    float3 v = 0.45 * (uFarCol * arc(L, aT, uFar, R) + uNearCol * arc(L, aB, uNear, R));
    v += ripple(uRip0, L, aT, aB, R) + ripple(uRip1, L, aT, aB, R) + ripple(uRip2, L, aT, aB, R) + ripple(uRip3, L, aT, aB, R);
    v += ripple(uRip4, L, aT, aB, R) + ripple(uRip5, L, aT, aB, R) + ripple(uRip6, L, aT, aB, R) + ripple(uRip7, L, aT, aB, R);
    return v;
}

half4 main(float2 xy) {
    float2 fc = float2(xy.x, uRes.y - xy.y);
    float2 uv = fc / uRes;
    float m = min(uRes.x, uRes.y) * uScale;
    float2 p = (fc - uCenter) / m;
    float t = uT;
    float2 w = float2(fbm(p * 1.7 + t * 0.07), fbm(p * 1.7 - t * 0.06 + 4.3)) - 0.5;
    float2 q = p + w * uTurb * 0.55;
    float br = 1.0 + uBreath * sin(uBp);
    float r = max(uRadius * br, 0.001);
    float2 c1 = float2(-uMerge * 0.34, 0.0) + 0.05 * float2(sin(t * 0.5), cos(t * 0.4));
    float2 c2 = float2(uMerge * 0.34, 0.0) + 0.05 * float2(cos(t * 0.45), sin(t * 0.55));
    float2 c3 = 0.13 * float2(sin(t * 0.31 + 1.0), cos(t * 0.27)) * (1.0 - uMerge * 0.5);
    float g1 = exp(-dot(q - c1, q - c1) / (r * r));
    float g2 = exp(-dot(q - c2, q - c2) / (r * r * 0.8));
    float g3 = exp(-dot(q - c3, q - c3) / (r * r * 0.45));
    float3 col = uA * g1 + uB * g2 * 0.9 + uC * g3 * 0.75;
    float d = length(q);
    float ang = atan(q.y, q.x);
    float rr = (d - r * 1.3) / (0.022 + 0.025 * uTurb);
    float ring = exp(-rr * rr) * (0.5 + 0.5 * sin(ang * 3.0 + t * 1.3 + n(q * 3.0 + t) * 3.0));
    col += mix(uA, uB, 0.5 + 0.5 * sin(ang + t)) * ring * uRing;
    if (uWaveA > 0.005) {
        float wr = waveRing(p, uWave, uWaveA, uLift, t);
        float glow = clamp(g1 + g2 * 0.9 + g3 * 0.75 + ring * uRing, 0.0, 1.0);
        col += mix(uA, uC, 0.5) * wr * (1.0 - smoothstep(0.04, 0.55, glow));
    }
    float fl = 1.0 - uFlick * smoothstep(0.3, 0.8, n(float2(t * 1.1, 3.0))) * 0.7;
    col *= uEnergy * fl;
    if (uStyle > -0.5) col += voices(p, r * 1.3);
    float3 lum = float3(dot(col, float3(0.299, 0.587, 0.114)));
    col = mix(col, lum, uDim);
    float gr = (h(fc + fract(t)) - 0.5) / 200.0;
    if (uLight > 0.5) {
        float peak = max(max(col.r, col.g), max(col.b, 0.001));
        float3 hue = clamp(col / peak, 0.0, 1.0);
        float amount = (1.0 - exp(-peak * 1.5)) * 0.72;
        return half4(half3(uBg * mix(float3(1.0), hue, amount) + gr), 1.0);
    }
    return half4(half3(uBg + (1.0 - exp(-col * 1.5)) + gr), 1.0);
}
"""
