// Core Image kernels for the denoiser (built with -fcikernel, loaded from default.metallib).
#include <metal_stdlib>
#include <CoreImage/CoreImage.h>
using namespace metal;

extern "C" {
namespace coreimage {

constant float3 kLuma = float3(0.2126, 0.7152, 0.0722);

/// Non-local means (Buades, Coll and Morel). Each pixel becomes a weighted average of the
/// pixels in a 7x7 window around it; the weight depends on how much the 3x3 patch around that
/// pixel looks like the patch around this one (on brightness). Texture and edges only match
/// themselves, so they are kept; flat noisy areas match many patches and get averaged.
/// h2: filtering parameter squared. sigma2: noise variance (patch distances below 2*sigma2
/// count as identical, the IPOL variant).
float4 nlmDenoise(sampler src, float h2, float sigma2, destination dest) {
    float2 p = dest.coord();
    float cp[9];
    int i = 0;
    for (int y = -1; y <= 1; y++) {
        for (int x = -1; x <= 1; x++) {
            cp[i++] = dot(src.sample(src.transform(p + float2(x, y))).rgb, kLuma);
        }
    }
    float4 center = src.sample(src.transform(p));
    float3 acc = float3(0.0);
    float wsum = 0.0;
    float wmax = 0.0;
    for (int dy = -3; dy <= 3; dy++) {
        for (int dx = -3; dx <= 3; dx++) {
            if (dx == 0 && dy == 0) { continue; }
            float2 q = p + float2(dx, dy);
            float d2 = 0.0;
            int j = 0;
            for (int y = -1; y <= 1; y++) {
                for (int x = -1; x <= 1; x++) {
                    float v = dot(src.sample(src.transform(q + float2(x, y))).rgb, kLuma) - cp[j++];
                    d2 += v * v;
                }
            }
            d2 *= (1.0 / 9.0);
            float w = exp(-max(d2 - 2.0 * sigma2, 0.0) / h2);
            wmax = max(wmax, w);
            acc += w * src.sample(src.transform(q)).rgb;
            wsum += w;
        }
    }
    float wc = wmax > 0.0 ? wmax : 1.0;
    acc += wc * center.rgb;
    wsum += wc;
    return float4(acc / wsum, center.a);
}

/// Second step, as in BM3D: the first result serves as a clean guide for finding similar
/// patches (noise no longer hides texture), and the original pixels are averaged with those
/// weights over a wider 11x11 window. Removes much more noise than one pass while keeping texture.
float4 nlmGuided(sampler noisy, sampler guide, float h2, float sigma2, destination dest) {
    float2 p = dest.coord();
    float cp[9];
    int i = 0;
    for (int y = -1; y <= 1; y++) {
        for (int x = -1; x <= 1; x++) {
            cp[i++] = dot(guide.sample(guide.transform(p + float2(x, y))).rgb, kLuma);
        }
    }
    float4 center = noisy.sample(noisy.transform(p));
    float3 acc = float3(0.0);
    float wsum = 0.0;
    float wmax = 0.0;
    for (int dy = -5; dy <= 5; dy++) {
        for (int dx = -5; dx <= 5; dx++) {
            if (dx == 0 && dy == 0) { continue; }
            float2 q = p + float2(dx, dy);
            float d2 = 0.0;
            int j = 0;
            for (int y = -1; y <= 1; y++) {
                for (int x = -1; x <= 1; x++) {
                    float v = dot(guide.sample(guide.transform(q + float2(x, y))).rgb, kLuma) - cp[j++];
                    d2 += v * v;
                }
            }
            d2 *= (1.0 / 9.0);
            float w = exp(-max(d2 - 2.0 * sigma2, 0.0) / h2);
            wmax = max(wmax, w);
            acc += w * noisy.sample(noisy.transform(q)).rgb;
            wsum += w;
        }
    }
    float wc = wmax > 0.0 ? wmax : 1.0;
    acc += wc * center.rgb;
    wsum += wc;
    return float4(acc / wsum, center.a);
}

/// Colour noise: averages the colour (not the brightness) over a wide area, but only across
/// pixels of similar brightness, so colours don't bleed over edges.
float4 chromaSmooth(sampler src, float radius, float lumaSigma2, destination dest) {
    float2 p = dest.coord();
    float4 c = src.sample(src.transform(p));
    float lc = dot(c.rgb, kLuma);
    float stepSize = max(radius / 4.0, 1.0);
    float3 acc = float3(0.0);
    float wsum = 0.0;
    for (int y = -4; y <= 4; y++) {
        for (int x = -4; x <= 4; x++) {
            float3 s = src.sample(src.transform(p + float2(x, y) * stepSize)).rgb;
            float ls = dot(s, kLuma);
            float dl = ls - lc;
            float w = exp(-(dl * dl) / lumaSigma2 - float(x * x + y * y) * (1.0 / 16.0));
            acc += w * (s - float3(ls));
            wsum += w;
        }
    }
    return float4(acc / wsum + float3(lc), c.a);
}

/// Puts back part of the brightness detail the denoiser removed (k = 0...1), keeping the
/// cleaned colour. A little natural grain reads as detail; none reads as plastic.
float4 lumaMix(sample_t den, sample_t orig, float k) {
    float ld = dot(den.rgb, kLuma);
    float lo = dot(orig.rgb, kLuma);
    return float4(den.rgb + float3((lo - ld) * k), den.a);
}

/// Swaps the coarse part of a picture for a cleaned one: a - coarse(a) + cleaned coarse(a).
float4 bandReplace(sample_t full, sample_t low, sample_t lowClean) {
    return float4(full.rgb - low.rgb + lowClean.rgb, full.a);
}

}
}
